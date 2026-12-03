"""F93-T07 — testes do hook guarda-sinais (um negativo por via + positivos)."""
import importlib.util
import json
import os
import subprocess
import sys
import unittest
from pathlib import Path

HOOK = Path(__file__).resolve().parents[2] / "templates/hooks/guarda-sinais/hook.py"
_spec = importlib.util.spec_from_file_location("guarda_sinais", HOOK)
hook = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(hook)

ROOT = "C:/Workspace/proj"
CTX = hook.Contexto(project_root=ROOT, dir_chave="C:/Users/eng/.didio-sinais", porta="8844")


def bash(cmd, ctx=CTX, tool="Bash"):
    return hook.decidir({"tool_name": tool, "tool_input": {"command": cmd}}, ctx)[0]


def arq(tool, caminho, campo="file_path", ctx=CTX):
    return hook.decidir({"tool_name": tool, "tool_input": {campo: caminho}}, ctx)[0]


class Negativos(unittest.TestCase):
    def test_rede_post(self):
        casos = [
            ("Bash", "curl -X POST http://localhost:8844/api/sinais/emitir"),
            ("Bash", "curl -s -d '{}' http://127.0.0.1:8844/x"),
            ("PowerShell", "Invoke-RestMethod -Method Post -Uri http://localhost:8844/api/x"),
            ("Bash", "python -c \"import urllib.request as u; u.urlopen(u.Request("
                     "'http://localhost:8844/a', method='POST'))\""),
            ("Bash", "python3 -c \"import requests; requests.post('http://localhost:8844/a')\""),
        ]
        for tool, cmd in casos:
            with self.subTest(cmd=cmd):
                self.assertTrue(bash(cmd, tool=tool))

    def test_ferramentas_de_escrita(self):
        self.assertTrue(arq("Write", "logs/warroom/sinais/x.json"))
        self.assertTrue(arq("Edit", "logs\\warroom\\sinais\\x.json"))
        self.assertTrue(arq("NotebookEdit", "logs/warroom/sinais/n.ipynb", "notebook_path"))
        self.assertTrue(arq("Write", "C:\\Workspace\\Proj\\LOGS\\Warroom\\Sinais\\x.json"))
        self.assertTrue(arq("Write", "logs/warroom/sinais/consumidos/x"))
        self.assertTrue(arq("Write", "C:/Users/eng/.didio-sinais/chave"))

    def test_shell_escrevendo_em_sinais(self):
        for cmd in [
            "echo x > logs/warroom/sinais/a",
            "cp a.json logs/warroom/sinais/a.json",
            "mv a logs/warroom/sinais/b",
            "rm logs/warroom/sinais/a",
            "echo x | tee logs/warroom/sinais/a",
            "Set-Content logs\\warroom\\sinais\\a x",
            "node -e \"require('fs').writeFileSync('logs/warroom/sinais/a','x')\"",
            "python -c \"open('logs/warroom/sinais/a','w')\"",
            "rm logs/warroom/./sinais/a",
        ]:
            with self.subTest(cmd=cmd):
                self.assertTrue(bash(cmd))

    def test_chave(self):
        self.assertTrue(arq("Read", "C:/Users/eng/.didio-sinais/chave"))
        self.assertTrue(arq("Read", "C:\\Users\\ENG\\.didio-sinais\\chave"))
        self.assertTrue(bash("cat ~/.didio-sinais/chave"))
        self.assertTrue(bash("Get-Content $env:USERPROFILE\\.didio-sinais\\chave", tool="PowerShell"))
        self.assertTrue(bash("cat $DIDIO_SINAIS_CHAVE_ARQUIVO"))
        self.assertTrue(bash("didio sinais gerar-chave"))
        self.assertTrue(bash("python bin/didio-sinais.py gerar-chave"))

    def test_encadeamento(self):
        self.assertTrue(bash("didio sinais listar; rm logs/warroom/sinais/a"))
        self.assertTrue(bash("didio sinais listar && rm logs/warroom/sinais/a"))
        self.assertTrue(bash("didio sinais listar; didio sinais gerar-chave"))


class Positivos(unittest.TestCase):
    def test_cli_liberada(self):
        for cmd in [
            "didio sinais listar --json",
            "python -I bin/didio-sinais.py validar SIG-20261203-001",
            "python3 bin\\didio-sinais.py estado",
            "didio sinais consumir SIG-20261203-001",
            "didio sinais marcar-executado SIG-20261203-001",
        ]:
            with self.subTest(cmd=cmd):
                self.assertFalse(bash(cmd))

    def test_get_e_fora_das_pastas(self):
        self.assertFalse(bash("curl http://localhost:8844/api/warroom"))
        self.assertFalse(bash("Invoke-RestMethod http://localhost:8844/api/warroom", tool="PowerShell"))
        self.assertFalse(arq("Write", "docs/x.md"))
        self.assertFalse(arq("Read", "logs/warroom/sinais/x.json"))
        self.assertFalse(arq("Grep", "x"))

    def test_prefixo_parecido(self):
        self.assertFalse(arq("Write", "logs/warroom/sinais-velho/x"))
        self.assertFalse(bash("rm logs/warroom/sinais-velho/x"))


class Bordas(unittest.TestCase):
    def test_porta_por_env(self):
        ctx = hook.Contexto(ROOT, CTX.dir_chave, "9000")
        self.assertTrue(bash("curl -X POST http://localhost:9000/x", ctx))
        self.assertFalse(bash("curl http://localhost:9000/x", ctx))
        self.assertFalse(bash("curl -X POST http://localhost:7000/x", ctx))

    def test_entrada_ausente(self):
        self.assertTrue(hook.decidir({"tool_name": "Write"}, CTX)[0])
        self.assertTrue(hook.decidir({"tool_name": "Bash", "tool_input": {}}, CTX)[0])
        self.assertFalse(hook.decidir({"tool_name": "Read"}, CTX)[0])
        self.assertFalse(hook.decidir({"tool_name": "Grep"}, CTX)[0])

    def test_separador_antes_do_comando_liberado(self):
        self.assertTrue(bash("didio sinais listar `rm logs/warroom/sinais/a`"))
        self.assertTrue(bash("didio sinais listar $(rm logs/warroom/sinais/a)"))


class Main(unittest.TestCase):
    def _run(self, entrada):
        env = {**os.environ, "CLAUDE_PROJECT_DIR": ROOT}
        env.pop("DIDIO_SINAIS_CHAVE_ARQUIVO", None)
        return subprocess.run([sys.executable, "-I", str(HOOK)], input=entrada,
                              capture_output=True, text=True, env=env)

    def test_stdin_invalido_bloqueia(self):
        for entrada in ["", "não é json", "[1,2]"]:
            with self.subTest(entrada=entrada):
                r = self._run(entrada)
                self.assertEqual(r.returncode, 2)
                self.assertIn("guarda-sinais", r.stderr)

    def test_bloqueio_e_liberacao(self):
        ev = {"tool_name": "Write", "tool_input": {"file_path": "logs/warroom/sinais/x.json"}}
        r = self._run(json.dumps(ev))
        self.assertEqual(r.returncode, 2)
        self.assertIn("guarda-sinais: escrita em sinais bloqueada", r.stderr)
        ok = {"tool_name": "Bash", "tool_input": {"command": "didio sinais listar --json"}}
        r = self._run(json.dumps(ok))
        self.assertEqual((r.returncode, r.stdout, r.stderr), (0, "", ""))


if __name__ == "__main__":
    unittest.main()
