"""F93-T11: ciclo de vida do sinal em disco (listar, validar, consumir atomico, marcar executado).

Stdlib apenas. Cada funcao publica devolve `(codigo, dict)`; quem imprime e a CLI (T14).
Contrato: tasks/features/F93-*/_brief/01-contrato-sinal.md (secoes 1, 5 e 7).

Notas de projeto:
- Uso unico = `os.open(O_CREAT|O_EXCL)` em `consumidos/<id>.claim`; o marcador NUNCA e removido.
  Se o processo morrer entre o claim e o `os.replace`, o sinal fica consumido sem JSON: falha
  fechada de proposito (melhor perder um portao que executa-lo duas vezes).
- JSONL (`nonces.jsonl`, `eventos.jsonl`) e anexado sob `didio_filelock.acquire_lock` (lock por
  diretorio `<arquivo>.lock`); falha de lock/IO no log nao desfaz o consumo (os ids em
  `consumidos/` sao a segunda fonte de nonces vistos).
- Nunca escreve chave nem assinatura completa em log (so 8 hex).
"""
from __future__ import annotations

import json
import os
import re
import time
from datetime import datetime, timezone
from pathlib import Path

import didio_filelock as fl
import didio_sinais_contrato as ct

CODIGOS_SAIDA = {"ok": 0, "desligado": 3, "invalido": 4, "ja_consumido": 5, "nao_consumido": 6}
RESULTADOS = ("ok", "falhou", "desistiu")
NOTA_MAX = 200
_ID_RE = re.compile(r"SIG-\d{8}-\d{3,}")
_TERMINAL_RE = re.compile(r"[A-Za-z0-9_.-]{1,40}")
_FALHA_IO = (OSError, fl.LockError)


# --- caminhos e utilidades -------------------------------------------------

def _dirs(root) -> dict:
    base = Path(root) / "logs" / "warroom" / "sinais"
    return {"base": base, "consumidos": base / "consumidos", "recusados": base / "recusados",
            "nonces": base / "nonces.jsonl", "eventos": base / "eventos.jsonl"}


def _agora(agora):
    return agora or datetime.now(timezone.utc)


def _iso(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _terminal(valor) -> str:
    return valor if isinstance(valor, str) and _TERMINAL_RE.fullmatch(valor) else "sessao"


def _ler_json(path):
    """(objeto, None) | (None, 'nao_encontrado') | (None, 'json_corrompido')."""
    try:
        texto = Path(path).read_text(encoding="utf-8")
    except OSError:
        return None, "nao_encontrado"
    try:
        return json.loads(texto), None
    except ValueError:
        return None, "json_corrompido"


def _escrever_json(destino, dados) -> None:
    """tmp no mesmo diretorio + os.replace (atomico em Windows e POSIX)."""
    destino = Path(destino)
    destino.parent.mkdir(parents=True, exist_ok=True)
    tmp = destino.with_name(f"{destino.name}.{os.getpid()}.tmp")
    tmp.write_text(json.dumps(dados, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, destino)


def _anexar_jsonl(path, registro) -> bool:
    path = Path(path)
    linha = json.dumps(registro, ensure_ascii=False, separators=(",", ":")) + "\n"
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        fl.acquire_lock(str(path))
        try:
            with open(path, "a", encoding="utf-8") as f:
                f.write(linha)
        finally:
            fl.release_lock(str(path))
        return True
    except _FALHA_IO:
        return False


def _remover(path) -> None:
    """os.remove tolerante: no Windows um leitor concorrente pode segurar o arquivo por instantes."""
    for _ in range(50):
        try:
            os.remove(path)
            return
        except FileNotFoundError:
            return
        except PermissionError:
            time.sleep(0.02)


def _evento(root, evento, sinal_id, portao, motivo, terminal, codigo, assinatura=None) -> None:
    reg = {"ts": _iso(datetime.now(timezone.utc)), "evento": evento, "id": sinal_id, "portao": portao,
           "motivo": motivo, "terminal": terminal, "exit": CODIGOS_SAIDA.get(codigo, codigo)}
    if isinstance(assinatura, str) and assinatura:
        reg["sig8"] = assinatura[:8]
    _anexar_jsonl(_dirs(root)["eventos"], reg)


# --- flag e chave ----------------------------------------------------------

def flag_ligada(root) -> bool:
    """`board_sinais.consumo_ligado` de <root>/didio.config.json; qualquer duvida = False."""
    try:
        cfg = json.loads((Path(root) / "didio.config.json").read_text(encoding="utf-8"))
        return cfg["board_sinais"]["consumo_ligado"] is True
    except (OSError, ValueError, KeyError, TypeError):
        return False


def _portoes(root):
    """Portoes (base + extras do projeto) ou o ValueError que `_validar_arquivo` traduz em motivo."""
    try:
        return ct.carregar_portoes(project_root=root)
    except (ValueError, OSError, KeyError) as exc:
        return exc if isinstance(exc, ValueError) else ValueError("portoes ilegiveis")


def _chave(root):
    """bytes, ou a excecao (ChaveAusente/ChaveNoWorkspace) que `validar` traduz em motivo."""
    try:
        return ct.carregar_chave(root, os.environ.get("DIDIO_HOME") or None)
    except (ct.ChaveAusente, ct.ChaveNoWorkspace) as exc:
        return exc


# --- leitura / validacao ---------------------------------------------------

def _nonces_vistos(root, ignorar_id=None) -> dict:
    """nonce -> id. Entradas de `consumidos/` levam o prefixo 'consumido:' (nunca igual a um id)."""
    d = _dirs(root)
    mapa = {}
    try:
        linhas = d["nonces"].read_text(encoding="utf-8").splitlines()
    except OSError:
        linhas = []
    for linha in linhas:
        try:
            reg = json.loads(linha)
            mapa[reg["nonce"]] = reg["id"]
        except (ValueError, KeyError, TypeError):
            continue
    for p in _glob(d["consumidos"], "SIG-*.json"):
        if p.stem == ignorar_id:
            continue
        obj, _ = _ler_json(p)
        if isinstance(obj, dict) and isinstance(obj.get("nonce"), str):
            mapa[obj["nonce"]] = "consumido:" + p.stem
    return mapa


def _glob(pasta: Path, padrao: str) -> list:
    try:
        return sorted(pasta.glob(padrao))
    except OSError:
        return []


def _validar_arquivo(path: Path, chave, agora, nonces, portoes):
    """(sinal|None, motivo|None). Motivo 'nao_encontrado' = arquivo sumiu/ilegivel."""
    obj, erro = _ler_json(path)
    if erro:
        return None, erro
    if isinstance(portoes, ValueError):
        return obj, "portoes_invalidos"  # falha fechada: extras do projeto invalidos
    motivo = ct.validar(obj, chave, agora, nonces, portoes)
    if motivo is None and obj["id"] != path.stem:
        motivo = "schema_invalido:id"
    return obj, motivo


def _resumo(sinal, motivo, valido):
    s = sinal if isinstance(sinal, dict) else {}
    return {"id": s.get("id"), "valido": valido, "motivo": motivo, "portao": s.get("portao"),
            "card": s.get("card"), "exige_conferencia_responsavel": True}


def _ja_consumido(root, sinal_id) -> bool:
    c = _dirs(root)["consumidos"]
    return (c / f"{sinal_id}.claim").exists() or (c / f"{sinal_id}.json").exists()


def validar_id(root, id, agora=None):
    """Somente leitura. `(ok|invalido, resumo)`."""
    if not isinstance(id, str) or not _ID_RE.fullmatch(id):
        return "invalido", {**_resumo(None, "nao_encontrado", False), "id": id}
    path = _dirs(root)["base"] / f"{id}.json"
    sinal, motivo = _validar_arquivo(path, _chave(root), _agora(agora), _nonces_vistos(root, id),
                                     _portoes(root))
    if motivo == "nao_encontrado" and _ja_consumido(root, id):
        motivo = "ja_consumido"
    res = _resumo(sinal, motivo, motivo is None)
    res["id"] = res["id"] or id
    return ("ok" if motivo is None else "invalido"), res


def _item_listagem(path: Path, chave, agora, nonces, portoes, novo: bool) -> dict:
    if novo:
        sinal, motivo = _validar_arquivo(path, chave, agora, nonces, portoes)
        item = _resumo(sinal, motivo, motivo is None)
        item["estado"] = (sinal or {}).get("estado", "novo")
    else:
        sinal, _ = _ler_json(path)
        item = _resumo(sinal, None, None)
        item["estado"] = (sinal or {}).get("estado") or path.parent.name
    item["id"] = item["id"] or path.stem
    item["ts"] = (sinal or {}).get("ts") if isinstance(sinal, dict) else None
    return item


def listar(root, todos=False, agora=None):
    """Novos (validados) e, com `todos`, tambem consumidos/ e recusados/. Somente leitura."""
    d, agora = _dirs(root), _agora(agora)
    chave, nonces, portoes = _chave(root), _nonces_vistos(root), _portoes(root)
    itens = [_item_listagem(p, chave, agora, nonces, portoes, True) for p in _glob(d["base"], "SIG-*.json")]
    if todos:
        for pasta in ("consumidos", "recusados"):
            itens += [_item_listagem(p, chave, agora, nonces, portoes, False)
                      for p in _glob(d[pasta], "SIG-*.json")]
    return "ok", {"sinais": itens}


# --- consumo ---------------------------------------------------------------

def _recusar(root, sinal_id, sinal, motivo, agora, terminal) -> None:
    d = _dirs(root)
    corpo = dict(sinal) if isinstance(sinal, dict) else {"id": sinal_id}
    corpo.update(estado="recusado", recusa={"motivo": motivo, "em": _iso(agora)})
    _escrever_json(d["recusados"] / f"{sinal_id}.json", corpo)
    _remover(d["base"] / f"{sinal_id}.json")
    _evento(root, "recusado", sinal_id, corpo.get("portao"), motivo, terminal, "invalido")


def _tomar_claim(path: Path, info: dict) -> bool:
    path.parent.mkdir(parents=True, exist_ok=True)
    try:
        fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644)
    except FileExistsError:
        return False
    try:
        os.write(fd, json.dumps(info).encode("utf-8"))
    finally:
        os.close(fd)
    return True


def consumir(root, id, terminal, ligado, agora=None):
    """Consome o sinal exatamente uma vez. `ligado=False` nao toca em nada."""
    if not ligado:
        return "desligado", {"id": id, "motivo": "consumo desligado: board_sinais.consumo_ligado"}
    if not isinstance(id, str) or not _ID_RE.fullmatch(id):
        return "invalido", {"id": id, "motivo": "nao_encontrado"}
    if _ja_consumido(root, id):
        return "ja_consumido", {"id": id, "motivo": "ja_consumido"}
    d, agora, term = _dirs(root), _agora(agora), _terminal(terminal)
    origem = d["base"] / f"{id}.json"
    sinal, motivo = _validar_arquivo(origem, _chave(root), agora, _nonces_vistos(root, id),
                                     _portoes(root))
    if motivo == "nao_encontrado":
        if _ja_consumido(root, id):
            return "ja_consumido", {"id": id, "motivo": "ja_consumido"}
        return "invalido", {"id": id, "motivo": "nao_encontrado"}
    if motivo:
        _recusar(root, id, sinal, motivo, agora, term)
        return "invalido", {"id": id, "motivo": motivo}
    info = {"terminal": term, "pid": os.getpid(), "em": _iso(agora)}
    if not _tomar_claim(d["consumidos"] / f"{id}.claim", info):
        return "ja_consumido", {"id": id, "motivo": "ja_consumido"}
    consumido = {**sinal, "estado": "consumido", "consumo": info}
    _escrever_json(d["consumidos"] / f"{id}.json", consumido)
    _remover(origem)
    _anexar_jsonl(d["nonces"], {"nonce": sinal["nonce"], "id": id, "ts": info["em"]})
    _evento(root, "consumido", id, sinal["portao"], None, term, "ok", sinal.get("assinatura"))
    return "ok", consumido


# --- marcar executado ------------------------------------------------------

def _nota_invalida(nota) -> bool:
    return not isinstance(nota, str) or len(nota) > NOTA_MAX or "\n" in nota or "\r" in nota


def marcar_executado(root, id, resultado, nota, agora=None):
    """So em consumidos/ com estado 'consumido'; segunda chamada -> nao_consumido."""
    nota = "" if nota is None else nota
    if resultado not in RESULTADOS:
        return "invalido", {"id": id, "motivo": "resultado_invalido"}
    if _nota_invalida(nota):
        return "invalido", {"id": id, "motivo": "nota_invalida"}
    if not isinstance(id, str) or not _ID_RE.fullmatch(id):
        return "nao_consumido", {"id": id, "motivo": "nao_encontrado"}
    path = _dirs(root)["consumidos"] / f"{id}.json"
    if not path.exists():
        return "nao_consumido", {"id": id, "motivo": "nao_encontrado"}
    fl.acquire_lock(str(path))
    try:
        sinal, _ = _ler_json(path)
        if not isinstance(sinal, dict) or sinal.get("estado") != "consumido":
            return "nao_consumido", {"id": id, "motivo": "ja_executado_ou_invalido"}
        sinal.update(estado="executado",
                     execucao={"resultado": resultado, "nota": nota, "em": _iso(_agora(agora))})
        _escrever_json(path, sinal)
    finally:
        fl.release_lock(str(path))
    _evento(root, "executado", id, sinal.get("portao"), resultado, (sinal.get("consumo") or {}).get("terminal"), "ok")
    return "ok", sinal


# --- estado ----------------------------------------------------------------

def _contar(pasta: Path, estado=None) -> int:
    itens = _glob(pasta, "SIG-*.json")
    if estado is None:
        return len(itens)
    total = 0
    for p in itens:
        obj, _ = _ler_json(p)
        total += isinstance(obj, dict) and obj.get("estado") == estado
    return total


def estado(root):
    """Flag, chave presente (SIM/NAO, sem valor) e contagens por pasta."""
    d = _dirs(root)
    tem_chave = isinstance(_chave(root), (bytes, bytearray))
    return "ok", {
        "consumo_ligado": flag_ligada(root),
        "chave_presente": "SIM" if tem_chave else "NÃO",
        "contagens": {"novos": _contar(d["base"]), "consumidos": _contar(d["consumidos"], "consumido"),
                      "executados": _contar(d["consumidos"], "executado"), "recusados": _contar(d["recusados"])},
    }
