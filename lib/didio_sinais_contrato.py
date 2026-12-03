"""F93-T05: contrato do sinal de portao (HMAC-SHA256, chave fora do workspace, validacao).

Stdlib apenas. Logica pura: unico I/O e ler a chave, o schema e o arquivo de portoes.
A chave nunca aparece em excecao, repr ou log.
"""
from __future__ import annotations

import hashlib
import hmac
import json
import os
import re
from dataclasses import dataclass
from datetime import datetime, timedelta
from functools import lru_cache
from pathlib import Path
from typing import Mapping, Optional

CAMPOS_ASSINADOS = ("id", "portao", "card", "ts", "expira", "nonce")
TOLERANCIA_RELOGIO_S = 120
VALIDADE_PADRAO_S = 28800
MOTIVOS = (
    "json_corrompido", "schema_invalido", "chave_ausente", "chave_no_workspace",
    "assinatura_ausente", "assinatura_invalida", "ts_futuro", "expirado",
    "nonce_repetido", "portao_excluido", "portao_fora_da_lista", "portoes_invalidos",
)

_SCHEMAS = Path(__file__).resolve().parent.parent / "schemas"
_HEX64 = re.compile(r"[0-9a-f]{64}")


class ChaveAusente(Exception):
    """Chave inexistente, vazia ou malformada (mensagem nunca traz o valor)."""


class ChaveNoWorkspace(Exception):
    """Caminho da chave dentro do PROJECT_ROOT ou do DIDIO_HOME."""


# --- chave -----------------------------------------------------------------

def _norm(p: Path) -> Path:
    return Path(os.path.normcase(str(p.resolve())))


def carregar_chave(project_root, didio_home=None, env=os.environ) -> bytes:
    """Le a chave (64 hex = 32 bytes). Falha fechada; nunca expoe o valor."""
    bruto = env.get("DIDIO_SINAIS_CHAVE_ARQUIVO")
    caminho = Path(bruto) if bruto else Path.home() / ".didio-sinais" / "chave"
    alvo = _norm(caminho)
    for raiz in (project_root, didio_home):
        if raiz is not None and alvo.is_relative_to(_norm(Path(raiz))):
            raise ChaveNoWorkspace("chave dentro do workspace")
    try:
        texto = alvo.read_text(encoding="ascii").strip()
    except (OSError, UnicodeDecodeError):
        raise ChaveAusente("chave ausente ou ilegivel") from None
    if not _HEX64.fullmatch(texto):
        raise ChaveAusente("chave vazia ou malformada")
    return bytes.fromhex(texto)


# --- assinatura ------------------------------------------------------------

def canonico(sinal: Mapping) -> bytes:
    recorte = {k: sinal[k] for k in CAMPOS_ASSINADOS}
    return json.dumps(recorte, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("ascii")


def assinar(sinal: Mapping, chave: bytes) -> str:
    return hmac.new(chave, canonico(sinal), hashlib.sha256).hexdigest()


def verificar(sinal: Mapping, chave: bytes) -> bool:
    atual = sinal.get("assinatura")
    if not isinstance(atual, str):
        return False
    return hmac.compare_digest(assinar(sinal, chave), atual)


# --- portoes ---------------------------------------------------------------

@dataclass(frozen=True)
class Portoes:
    versao: int
    lista: tuple
    exclusoes: tuple


def _comp(regex, flags=0):
    try:
        return re.compile(regex, flags)
    except (re.error, TypeError):
        raise ValueError("regex invalida em portoes") from None


def _itens(dados, chave, flags):
    """[(id, regex compilada)] de uma secao; ValueError se malformada ou com id repetido."""
    if not isinstance(dados, list):
        raise ValueError("secao de portoes malformada")
    saida = []
    for i in dados:
        if not isinstance(i, dict) or not isinstance(i.get("id"), str) or "regex" not in i:
            raise ValueError("item de portoes malformado")
        saida.append((i["id"], _comp(i["regex"], flags)))
    return saida


def _extras(project_root) -> dict:
    """Bloco `board_sinais` do didio.config.json do projeto. Ausente/ilegivel = {}; tipo errado = ValueError."""
    if project_root is None:
        return {}
    try:
        cfg = json.loads((Path(project_root) / "didio.config.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    bloco = cfg.get("board_sinais") if isinstance(cfg, dict) else None
    if bloco is None:
        return {}
    if not isinstance(bloco, dict):
        raise ValueError("board_sinais malformado")
    return bloco


@lru_cache(maxsize=8)
def _base(caminho: str):
    dados = json.loads(Path(caminho).read_text(encoding="utf-8"))
    return Portoes(int(dados["versao"]), tuple(_itens(dados["lista"], "lista", 0)),
                   tuple(_itens(dados["exclusoes"], "exclusoes", re.IGNORECASE)))


def carregar_portoes(caminho=None, project_root=None) -> Portoes:
    """Base generica + extras do projeto. Extras so ACRESCENTAM; regex invalida ou id repetido = ValueError."""
    base = _base(str(Path(caminho) if caminho else _SCHEMAS / "sinais-portoes.json"))
    bloco = _extras(project_root)
    if not bloco.get("lista_extra") and not bloco.get("exclusoes_extra"):
        return base
    lista = base.lista + tuple(_itens(bloco.get("lista_extra", []), "lista_extra", 0))
    excl = base.exclusoes + tuple(_itens(bloco.get("exclusoes_extra", []), "exclusoes_extra", re.IGNORECASE))
    for grupo in (lista, excl):
        ids = [i for i, _ in grupo]
        if len(ids) != len(set(ids)):
            raise ValueError("id de portao repetido")
    return Portoes(base.versao, lista, excl)


def classificar_portao(portao: str, portoes: Portoes) -> Optional[str]:
    """None = permitido; senao 'portao_excluido' (vence a lista) ou 'portao_fora_da_lista'."""
    if any(rx.search(portao) for _, rx in portoes.exclusoes):
        return "portao_excluido"
    if any(rx.fullmatch(portao) for _, rx in portoes.lista):
        return None
    return "portao_fora_da_lista"


# --- validacao -------------------------------------------------------------

@lru_cache(maxsize=1)
def _schema() -> dict:
    return json.loads((_SCHEMAS / "sinal.schema.json").read_text(encoding="utf-8"))


def _parse_ts(valor: str) -> datetime:
    dt = datetime.fromisoformat(valor.replace("Z", "+00:00"))
    if dt.tzinfo is None:
        raise ValueError("sem fuso")
    return dt


def _tipo_ok(valor, tipos) -> bool:
    mapa = {"string": str, "integer": int, "null": type(None), "object": dict}
    for t in tipos:
        if isinstance(valor, mapa[t]) and not (t == "integer" and isinstance(valor, bool)):
            return True
    return False


def _campo_ok(valor, regra: Mapping) -> bool:
    tipos = regra["type"] if isinstance(regra["type"], list) else [regra["type"]]
    if not _tipo_ok(valor, tipos):
        return False
    if valor is None:
        return True
    if "enum" in regra and valor not in regra["enum"]:
        return False
    if isinstance(valor, str):
        if len(valor) < regra.get("minLength", 0) or len(valor) > regra.get("maxLength", len(valor)):
            return False
        if "pattern" in regra and not re.fullmatch(regra["pattern"], valor):
            return False
        if regra.get("format") == "date-time":
            try:
                _parse_ts(valor)
            except ValueError:
                return False
    return True


def _schema_invalido(sinal: Mapping) -> Optional[str]:
    """Primeiro campo fora do schema. 'assinatura' ausente e tratada depois (assinatura_ausente)."""
    esq = _schema()
    props = esq["properties"]
    for k in sinal:
        if k not in props:
            return "schema_invalido:extra"
    for k in esq["required"]:
        if k not in sinal and k != "assinatura":
            return f"schema_invalido:{k}"
    for k, v in sinal.items():
        if k != "assinatura" and not _campo_ok(v, props[k]):
            return f"schema_invalido:{k}"
    return None


def _checar_chave(chave) -> Optional[str]:
    if isinstance(chave, ChaveNoWorkspace):
        return "chave_no_workspace"
    if not isinstance(chave, (bytes, bytearray)) or not chave:
        return "chave_ausente"
    return None


def _checar_assinatura(sinal: Mapping, chave: bytes) -> Optional[str]:
    atual = sinal.get("assinatura")
    if atual is None or atual == "":
        return "assinatura_ausente"
    return None if verificar(sinal, chave) else "assinatura_invalida"


def _checar_tempo(sinal: Mapping, agora: datetime) -> Optional[str]:
    ts, expira = _parse_ts(sinal["ts"]), _parse_ts(sinal["expira"])
    if ts > agora + timedelta(seconds=TOLERANCIA_RELOGIO_S):
        return "ts_futuro"
    if expira <= ts or agora > expira:
        return "expirado"
    return None


def validar(sinal, chave, agora: datetime, nonces_vistos: Mapping[str, str],
            portoes: Optional[Portoes] = None) -> Optional[str]:
    """None = valido; senao o primeiro codigo da ordem fixa de _brief/01 secao 4.

    `nonces_vistos` mapeia nonce -> id ja registrado em nonces.jsonl. `chave` pode ser
    bytes, None (-> chave_ausente) ou a excecao devolvida por carregar_chave.
    """
    if not isinstance(sinal, dict):
        return "json_corrompido"
    erro = _schema_invalido(sinal)
    if erro:
        return erro
    erro = _checar_chave(chave) or _checar_assinatura(sinal, chave) or _checar_tempo(sinal, agora)
    if erro:
        return erro
    visto = nonces_vistos.get(sinal["nonce"])
    if visto is not None and visto != sinal["id"]:
        return "nonce_repetido"
    return classificar_portao(sinal["portao"], portoes or carregar_portoes())
