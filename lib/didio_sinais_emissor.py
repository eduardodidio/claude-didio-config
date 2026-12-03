"""F93-T12: emissor do sinal de portao (chamado so por /api/alerts/approve).

Grava logs/warroom/sinais/SIG-*.json assinado (HMAC, contrato T05). Nao executa nada.
Stdlib apenas. A chave nunca e logada; eventos so levam codigos, id e portao.
"""
from __future__ import annotations

import importlib.util
import sys
import json
import os
import re
import secrets
from datetime import datetime, timedelta, timezone
from pathlib import Path

_LIB = Path(__file__).resolve().parent
_DIDIO_HOME = _LIB.parent
_CARD_RX = re.compile(r"[A-Z][A-Z0-9]+-\d+")


def _irmao(nome: str):
    """Carrega um módulo irmão de lib/. Registra em sys.modules antes de executar: o @dataclass do
    Python 3.13 resolve o módulo por sys.modules[cls.__module__] e falha sem o registro."""
    if nome in sys.modules:
        return sys.modules[nome]
    spec = importlib.util.spec_from_file_location(nome, _LIB / f"{nome}.py")
    mod = importlib.util.module_from_spec(spec)
    sys.modules[nome] = mod
    try:
        spec.loader.exec_module(mod)
    except Exception:
        sys.modules.pop(nome, None)
        raise
    return mod


def _iso(dt: datetime) -> str:
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def _evento(pasta: Path, fl, evento: str, **campos) -> None:
    linha = {"ts": _iso(datetime.now(timezone.utc)), "evento": evento, "id": None, "portao": None,
             "motivo": None, "terminal": None, "exit": None}
    linha.update(campos)
    _anexar(pasta / "eventos.jsonl", fl, linha)


def _anexar(arquivo: Path, fl, linha: dict) -> None:
    fl.acquire_lock(str(arquivo))
    try:
        with open(arquivo, "a", encoding="utf-8") as f:
            f.write(json.dumps(linha, ensure_ascii=True) + "\n")
    finally:
        fl.release_lock(str(arquivo))


def _id_livre(pasta: Path, fl, prefixo: str):
    """next_seq_id so olha a pasta base; ids ja movidos para consumidos/ ou recusados/ nao podem ser
    reaproveitados (senao o novo sinal nasce 'ja_consumido'). Os reservados descartados seguem
    ocupando a sequencia ate o fim e sao removidos depois."""
    descartados = []
    try:
        while True:
            sinal_id, caminho = fl.next_seq_id(str(pasta), prefixo)
            usado = any((pasta / sub / f"{sinal_id}{ext}").exists()
                        for sub in ("consumidos", "recusados") for ext in (".json", ".claim"))
            if not usado:
                return sinal_id, caminho
            descartados.append(caminho)
    finally:
        for c in descartados:
            try:
                os.remove(c)
            except OSError:
                pass


def _negar(pasta: Path, fl, portao, motivo: str) -> dict:
    texto = portao if isinstance(portao, str) and len(portao) <= 120 and "\n" not in portao else None
    _evento(pasta, fl, "emissao_negada", portao=texto, motivo=motivo)
    return {"sinal": None, "motivo": motivo}


def emitir(project_root, portao, card, alert_id, agora=None, env=os.environ) -> dict:
    """Grava um sinal assinado. Devolve {"sinal": <id>, "arquivo": ...} ou {"sinal": None, "motivo": codigo}."""
    contrato, fl = _irmao("didio_sinais_contrato"), _irmao("didio_filelock")
    pasta = Path(project_root) / "logs" / "warroom" / "sinais"
    pasta.mkdir(parents=True, exist_ok=True)

    if not isinstance(portao, str) or not portao.strip():
        return _negar(pasta, fl, None, "sem_portao")
    if len(portao) > 120 or "\n" in portao or "\r" in portao:
        return _negar(pasta, fl, portao, "schema_invalido")
    if card is not None and not (isinstance(card, str) and _CARD_RX.fullmatch(card)):
        return _negar(pasta, fl, portao, "schema_invalido")
    try:
        portoes = contrato.carregar_portoes(project_root=project_root)
    except (ValueError, OSError, KeyError):
        return _negar(pasta, fl, portao, "portoes_invalidos")
    motivo = contrato.classificar_portao(portao, portoes)
    if motivo:
        return _negar(pasta, fl, portao, motivo)
    try:
        chave = contrato.carregar_chave(project_root, _DIDIO_HOME, env)
    except contrato.ChaveNoWorkspace:
        return _negar(pasta, fl, portao, "chave_no_workspace")
    except contrato.ChaveAusente:
        return _negar(pasta, fl, portao, "chave_ausente")

    ts = (agora or datetime.now(timezone.utc)).astimezone(timezone.utc).replace(microsecond=0)
    sinal_id, caminho = _id_livre(pasta, fl, f"SIG-{ts:%Y%m%d}-")
    sinal = {
        "id": sinal_id, "versao": 1, "portao": portao, "card": card,
        "alert_id": alert_id if isinstance(alert_id, str) else None,
        "autor": "board-operador", "ts": _iso(ts),
        "expira": _iso(ts + timedelta(seconds=contrato.VALIDADE_PADRAO_S)),
        "nonce": secrets.token_hex(16), "estado": "novo",
    }
    sinal["assinatura"] = contrato.assinar(sinal, chave)
    try:
        fl.atomic_write_json(caminho, sinal)
        _anexar(pasta / "nonces.jsonl", fl, {"nonce": sinal["nonce"], "id": sinal_id, "ts": sinal["ts"]})
    except Exception:
        try:
            os.remove(caminho)  # nao deixa arquivo vazio reservado por next_seq_id
        except OSError:
            pass
        raise
    _evento(pasta, fl, "emitido", id=sinal_id, portao=portao)
    return {"sinal": sinal_id, "arquivo": str(caminho)}
