#!/usr/bin/env python3
"""F93-T14: CLI `didio sinais` (listar, validar, consumir, marcar-executado, gerar-chave, estado).

Contrato: _brief/01-contrato-sinal.md secao 6. Toda a logica mora em lib/didio_sinais_consumo.py;
aqui so ha parser, impressao e codigos de saida. Nunca imprime chave nem assinatura.
"""
from __future__ import annotations

import argparse
import json
import os
import secrets
import sys
from pathlib import Path

FRAMEWORK = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(FRAMEWORK / "lib"))

import didio_sinais_consumo as cs  # noqa: E402

EXIT_CHAVE = 7
MSG_DESLIGADO = "consumo desligado: falta autorizacao para ligar (board_sinais.consumo_ligado)"


def _root() -> Path:
    return Path(os.environ.get("DIDIO_PROJECT_ROOT") or os.getcwd()).resolve()


def _saida(dados: dict, usar_json: bool, linhas=None) -> None:
    if usar_json:
        print(json.dumps(dados, ensure_ascii=False, separators=(",", ":")))
    else:
        for linha in (linhas or [json.dumps(dados, ensure_ascii=False)]):
            print(linha)


def _erro(msg: str, usar_json: bool, extra=None) -> None:
    print(msg, file=sys.stderr)
    if usar_json:
        print(json.dumps({"erro": msg, **(extra or {})}, ensure_ascii=False, separators=(",", ":")))


def _linha(i: dict) -> str:
    ok = {True: "valido", False: "invalido", None: "-"}[i.get("valido")]
    motivo = f" ({i['motivo']})" if i.get("motivo") else ""
    return f"{i.get('id', '?'):<18} {i.get('estado', ''):<10} {ok}{motivo}  {i.get('portao') or ''}  {i.get('card') or ''}"


def _cmd_listar(a, root, ligado):
    cod, dados = cs.listar(root, todos=a.todos)
    dados["vale_como_frase"] = ligado
    linhas = [_linha(i) for i in dados["sinais"]] or ["nenhum sinal"]
    _saida(dados, a.json, linhas)
    return cs.CODIGOS_SAIDA[cod]


def _cmd_validar(a, root, ligado):
    cod, dados = cs.validar_id(root, a.id)
    dados["vale_como_frase"] = ligado
    dados["exige_conferencia_responsavel"] = True
    linhas = [f"{dados.get('id')}: {'valido' if dados.get('valido') else 'invalido'}"
              + (f" ({dados['motivo']})" if dados.get("motivo") else "")]
    _saida(dados, a.json, linhas)
    return cs.CODIGOS_SAIDA[cod]


def _cmd_consumir(a, root, ligado):
    if not ligado:
        _erro(MSG_DESLIGADO, a.json, {"id": a.id, "vale_como_frase": False})
        return cs.CODIGOS_SAIDA["desligado"]
    term = a.terminal or os.environ.get("DIDIO_TERMINAL", "sessao")
    cod, dados = cs.consumir(root, a.id, term, ligado)
    if cod != "ok":
        _erro(f"{a.id}: {dados.get('motivo')}", a.json, {"id": a.id, "motivo": dados.get("motivo")})
        return cs.CODIGOS_SAIDA[cod]
    _saida(dados, a.json, [f"{a.id}: consumido por {dados['consumo']['terminal']} ({dados['portao']})"])
    return 0


def _cmd_marcar(a, root, ligado):
    cod, dados = cs.marcar_executado(root, a.id, a.resultado, a.nota)
    if cod != "ok":
        _erro(f"{a.id}: {dados.get('motivo')}", a.json, {"id": a.id, "motivo": dados.get("motivo")})
        return cs.CODIGOS_SAIDA[cod]
    _saida(dados, a.json, [f"{a.id}: executado ({a.resultado})"])
    return 0


def _cmd_estado(a, root, ligado):
    _, dados = cs.estado(root)
    c = dados["contagens"]
    linhas = [f"consumo_ligado: {str(dados['consumo_ligado']).lower()}", f"chave: {dados['chave_presente']}",
              "novos={novos} consumidos={consumidos} executados={executados} recusados={recusados}".format(**c)]
    _saida(dados, a.json, linhas)
    return 0


def _dentro(alvo: Path, raiz: Path) -> bool:
    return alvo == raiz or raiz in alvo.parents


def _cmd_gerar_chave(a, root, ligado):
    destino = Path(a.destino) if a.destino else Path.home() / ".didio-sinais" / "chave"
    alvo = destino.expanduser().resolve()
    if _dentro(alvo, root.resolve()) or _dentro(alvo, FRAMEWORK.resolve()):
        _erro("destino dentro do workspace: recusado", a.json)
        return EXIT_CHAVE
    try:
        alvo.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        fd = os.open(alvo, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    except FileExistsError:
        _erro("chave ja existe: nao sobrescrevo", a.json)
        return EXIT_CHAVE
    try:
        os.write(fd, secrets.token_bytes(32).hex().encode("ascii"))
    finally:
        os.close(fd)
    _saida({"caminho": str(alvo)}, a.json, [str(alvo)])
    return 0


def _parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="didio sinais", description="Sinais de portao do board (F93)")
    sub = p.add_subparsers(dest="cmd", required=True)

    def novo(nome, fn):
        s = sub.add_parser(nome)
        s.add_argument("--json", action="store_true")
        s.set_defaults(fn=fn)
        return s

    novo("listar", _cmd_listar).add_argument("--todos", action="store_true")
    novo("validar", _cmd_validar).add_argument("id")
    s = novo("consumir", _cmd_consumir)
    s.add_argument("id")
    s.add_argument("--terminal")
    s = novo("marcar-executado", _cmd_marcar)
    s.add_argument("id")
    s.add_argument("--resultado", required=True, choices=cs.RESULTADOS)
    s.add_argument("--nota", default="")
    novo("gerar-chave", _cmd_gerar_chave).add_argument("--destino")
    novo("estado", _cmd_estado)
    return p


def main(argv=None) -> int:
    for fluxo in (sys.stdout, sys.stderr):
        fluxo.reconfigure(encoding="utf-8")
    a = _parser().parse_args(argv)
    root = _root()
    try:
        return a.fn(a, root, cs.flag_ligada(root))
    except Exception as exc:  # noqa: BLE001 - fronteira da CLI: sem stack trace salvo DIDIO_DEBUG
        if os.environ.get("DIDIO_DEBUG") == "1":
            raise
        _erro(f"erro: {type(exc).__name__}", a.json)
        return 1


if __name__ == "__main__":
    sys.exit(main())
