#!/usr/bin/env python3
"""Hook PreToolUse `guarda-sinais` (F93-T07, D-F93-HOOK).

Impede que o agente aperte o botao do board (POST), escreva em
logs/warroom/sinais/ ou leia a chave de assinatura por fora da CLI
`didio sinais`. Bloqueio: exit 2 + motivo em stderr. Falha do hook: bloqueia.
"""
import json
import os
import posixpath
import re
import sys
from dataclasses import dataclass

SINAIS = r"logs/warroom/sinais(?![\w-])"
SUBS = "listar|validar|estado|consumir|marcar-executado"
ESCRITA = {"Write", "Edit", "NotebookEdit"}
SHELL = {"Bash", "PowerShell"}
METACHARS = set(";&|><`$\n\r")

RE_LIBERADO = re.compile(
    r"^(?:didio\s+sinais|python3?(?:\.exe)?(?:\s+-i)?\s+[\"']?\S*didio-sinais\.py[\"']?)"
    rf"\s+(?:{SUBS})(?:\s+[^;&|><`$\n\r]*)?$")
RE_GERAR_CHAVE = re.compile(r"(?:sinais|didio-sinais\S*?)[\"']?\s+gerar-chave")
RE_REDE = re.compile(
    r"\b(?:curl|wget|invoke-webrequest|invoke-restmethod|iwr|irm)\b"
    r"|requests\.|urllib|http\.client")
RE_ENVIO = re.compile(
    r"(?<!\S)-x\s*(?:post|put|patch|delete)\b|--request\s+(?:post|put|patch|delete)\b"
    r"|method\s*[=\s]\s*[\"']?(?:post|put|patch|delete)\b|--data|--form|--json"
    r"|--upload-file|(?<!\S)-d(?=[\s\"'@=]|$)|\.post\(|(?<![\w.])post\(|data\s*=")
RE_ESCRITA = re.compile(
    r">|\b(?:tee|cp|mv|rm|del|touch|ln|echo)\b|remove-item|move-item|copy-item"
    r"|set-content|add-content|out-file|new-item|python3?(?:\.exe)?\s+-c|node\s+-e"
    r"|sed\s+-i")


@dataclass(frozen=True)
class Contexto:
    project_root: str
    dir_chave: str
    porta: str = "8844"


def contexto_do_ambiente() -> Contexto:
    chave = os.environ.get("DIDIO_SINAIS_CHAVE_ARQUIVO")
    dir_chave = os.path.dirname(chave) if chave else os.path.join("~", ".didio-sinais")
    return Contexto(
        project_root=os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd(),
        dir_chave=dir_chave,
        porta=os.environ.get("DIDIO_BOARD_PORT") or "8844",
    )


def _norm(texto: str) -> str:
    return texto.replace("\\", "/").lower()


def _absoluto(caminho: str, ctx: Contexto) -> str:
    p = _norm(os.path.expanduser(caminho))
    if not (p.startswith("/") or re.match(r"^[a-z]:/", p)):
        p = _norm(ctx.project_root).rstrip("/") + "/" + p
    return posixpath.normpath(p)


def _caminho_proibido(caminho: str, ctx: Contexto) -> str:
    p = _absoluto(caminho, ctx)
    if re.search(SINAIS, p):
        return "escrita em sinais"
    base = _absoluto(ctx.dir_chave, ctx)
    if p == base or p.startswith(base + "/"):
        return "diretorio da chave"
    return ""


def _agulhas_chave(ctx: Contexto) -> list:
    agulhas = [_absoluto(ctx.dir_chave, ctx), _norm(ctx.dir_chave.rstrip("/\\")),
               ".didio-sinais", "didio_sinais_chave"]
    return [a for a in agulhas if a]


def _decidir_shell(cmd: str, ctx: Contexto) -> str:
    texto = re.sub(r"/(?:\./)+", "/", _norm(cmd))
    sem_meta = not (METACHARS & set(texto))
    if sem_meta and RE_LIBERADO.match(texto.strip()):
        return ""
    if RE_GERAR_CHAVE.search(texto):
        return "gerar-chave"
    portas = {"8844", ctx.porta}
    if RE_REDE.search(texto) and RE_ENVIO.search(texto) and any(
            re.search(rf"(?<!\d){re.escape(p)}(?!\d)", texto) for p in portas):
        return "POST no board"
    if re.search(SINAIS, texto) and RE_ESCRITA.search(texto):
        return "escrita em sinais"
    if any(a in texto for a in _agulhas_chave(ctx)):
        return "chave"
    return ""


def _decidir_arquivo(tool: str, entrada: dict, ctx: Contexto) -> str:
    campos = ("notebook_path", "file_path") if tool == "NotebookEdit" else ("file_path",)
    caminho = next((entrada[c] for c in campos
                    if isinstance(entrada.get(c), str) and entrada[c]), None)
    if caminho is None:
        return "" if tool == "Read" else "entrada sem caminho"
    motivo = _caminho_proibido(caminho, ctx)
    if tool == "Read" and motivo == "escrita em sinais":
        return ""  # ler sinais e permitido; so a chave e vedada
    return motivo


def decidir(evento: dict, ctx: Contexto) -> tuple:
    """Devolve (bloquear, via). `via` e vazio quando liberado."""
    tool = evento.get("tool_name")
    entrada = evento.get("tool_input")
    if tool not in ESCRITA | SHELL | {"Read"}:
        return False, ""
    if not isinstance(entrada, dict):
        return (True, "entrada ausente") if tool != "Read" else (False, "")
    if tool in SHELL:
        cmd = entrada.get("command")
        if not isinstance(cmd, str) or not cmd.strip():
            return True, "comando ausente"
        via = _decidir_shell(cmd, ctx)
    else:
        via = _decidir_arquivo(tool, entrada, ctx)
    return bool(via), via


def main() -> int:
    try:
        evento = json.loads(sys.stdin.read())
        if not isinstance(evento, dict):
            raise ValueError("evento nao e objeto")
        bloquear, via = decidir(evento, contexto_do_ambiente())
    except Exception as exc:  # falha fechada
        print(f"guarda-sinais: falha do hook ({type(exc).__name__}) bloqueada",
              file=sys.stderr)
        return 2
    if bloquear:
        print(f"guarda-sinais: {via} bloqueada", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
