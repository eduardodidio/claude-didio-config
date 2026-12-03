"""F93-T14: CLI `didio sinais` via subprocess (raiz e chave temporarias; stdlib)."""
import json
import os
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

import didio_sinais_contrato as ct

FRAMEWORK = Path(__file__).resolve().parent.parent.parent
CLI = FRAMEWORK / "bin" / "didio-sinais.py"
CHAVE = bytes.fromhex("ab" * 32)


def iso(dt):
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


class Base(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        tmp = Path(self._tmp.name).resolve()
        self.root = tmp / "proj"
        self.root.mkdir()
        self.chave = tmp / "fora" / "chave"
        self.chave.parent.mkdir()
        self.chave.write_text(CHAVE.hex(), encoding="ascii")
        self.base = self.root / "logs" / "warroom" / "sinais"
        self.base.mkdir(parents=True)

    def run_cli(self, *args, ligado=None):
        env = dict(os.environ, DIDIO_PROJECT_ROOT=str(self.root),
                   DIDIO_SINAIS_CHAVE_ARQUIVO=str(self.chave))
        env.pop("DIDIO_DEBUG", None)
        if ligado is not None:
            (self.root / "didio.config.json").write_text(
                json.dumps({"board_sinais": {"consumo_ligado": ligado}}), encoding="utf-8")
        return subprocess.run([sys.executable, "-I", str(CLI), *args], env=env, capture_output=True,
                              text=True, encoding="utf-8", cwd=str(self.root))

    def sinal(self, n=1, portao="G-F12-PLANO"):
        agora = datetime.now(timezone.utc)
        s = {"id": f"SIG-20261203-{n:03d}", "versao": 1, "portao": portao, "card": "ABC-1236",
             "alert_id": None, "autor": "board-operador", "ts": iso(agora - timedelta(minutes=1)),
             "expira": iso(agora + timedelta(hours=1)), "nonce": f"{n:032x}", "estado": "novo"}
        s["assinatura"] = ct.assinar(s, CHAVE)
        (self.base / f"{s['id']}.json").write_text(json.dumps(s), encoding="utf-8")
        return s["id"]

    def arvore(self):
        return sorted(str(p.relative_to(self.root)) for p in self.root.rglob("*"))


class TestFlagDesligada(Base):
    def test_consumir_exit3_arvore_inalterada(self):
        sid = self.sinal()
        antes = self.arvore()
        r = self.run_cli("consumir", sid)
        self.assertEqual(r.returncode, 3)
        self.assertIn("consumo desligado: falta autorizacao para ligar", r.stderr)
        self.assertEqual(antes, self.arvore())

    def test_flag_false_explicita_tambem_exit3(self):
        sid = self.sinal()
        self.assertEqual(self.run_cli("consumir", sid, ligado=False).returncode, 3)

    def test_listar_json_vale_como_frase_false(self):
        self.sinal()
        r = self.run_cli("listar", "--json")
        self.assertEqual(r.returncode, 0)
        dados = json.loads(r.stdout)
        self.assertIs(dados["vale_como_frase"], False)
        self.assertEqual(len(dados["sinais"]), 1)
        self.assertTrue(dados["sinais"][0]["valido"])

    def test_validar_vale_como_frase_false(self):
        sid = self.sinal()
        r = self.run_cli("validar", sid, "--json")
        self.assertEqual(r.returncode, 0)
        self.assertIs(json.loads(r.stdout)["vale_como_frase"], False)

    def test_erro_json_parseavel(self):
        r = self.run_cli("consumir", "SIG-20261203-001", "--json")
        self.assertEqual(r.returncode, 3)
        self.assertIn("erro", json.loads(r.stdout))


class TestFluxoLigado(Base):
    def test_listar_sem_pasta(self):
        self.base.rmdir()
        r = self.run_cli("listar", "--json")
        self.assertEqual(r.returncode, 0)
        self.assertEqual(json.loads(r.stdout)["sinais"], [])

    def test_fluxo_completo(self):
        sid = self.sinal()
        self.assertEqual(self.run_cli("validar", sid, ligado=True).returncode, 0)
        r = self.run_cli("consumir", sid, "--terminal", "meu terminal", "--json")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(json.loads(r.stdout)["estado"], "consumido")
        self.assertEqual(self.run_cli("consumir", sid).returncode, 5)
        r = self.run_cli("marcar-executado", sid, "--resultado", "ok", "--nota", "feito", "--json")
        self.assertEqual(r.returncode, 0)
        self.assertEqual(json.loads(r.stdout)["estado"], "executado")
        self.assertEqual(self.run_cli("marcar-executado", sid, "--resultado", "ok").returncode, 6)

    def test_marcar_sem_consumir_exit6(self):
        r = self.run_cli("marcar-executado", self.sinal(), "--resultado", "ok", ligado=True)
        self.assertEqual(r.returncode, 6)

    def test_sinal_invalido_exit4(self):
        sid = self.sinal()
        p = self.base / f"{sid}.json"
        dados = json.loads(p.read_text(encoding="utf-8"))
        dados["portao"] = "G-F12-SEGUIR"
        p.write_text(json.dumps(dados), encoding="utf-8")
        self.assertEqual(self.run_cli("validar", sid, "--json").returncode, 4)
        r = self.run_cli("consumir", sid, ligado=True)
        self.assertEqual(r.returncode, 4)
        self.assertTrue((self.base / "recusados" / f"{sid}.json").exists())

    def test_subcomando_desconhecido_exit2(self):
        self.assertEqual(self.run_cli("xpto").returncode, 2)

    def test_estado(self):
        self.sinal()
        r = self.run_cli("estado", "--json", ligado=True)
        dados = json.loads(r.stdout)
        self.assertEqual((r.returncode, dados["chave_presente"], dados["contagens"]["novos"]),
                         (0, "SIM", 1))
        self.assertTrue(dados["consumo_ligado"])
        self.assertNotIn(CHAVE.hex(), r.stdout)


class TestGerarChave(Base):
    def test_gera_sem_imprimir_valor(self):
        destino = self.chave.parent / "nova" / "chave"
        r = self.run_cli("gerar-chave", "--destino", str(destino))
        self.assertEqual(r.returncode, 0, r.stderr)
        valor = destino.read_text(encoding="ascii")
        self.assertEqual(len(valor), 64)
        self.assertNotIn(valor, r.stdout + r.stderr)
        self.assertIn(str(destino), r.stdout)

    def test_ja_existe_exit7(self):
        r = self.run_cli("gerar-chave", "--destino", str(self.chave))
        self.assertEqual(r.returncode, 7)
        self.assertEqual(self.chave.read_text(encoding="ascii"), CHAVE.hex())

    def test_destino_no_workspace_exit7(self):
        for destino in (self.root / "chave", FRAMEWORK / "chave-nao-criar"):
            r = self.run_cli("gerar-chave", "--destino", str(destino))
            self.assertEqual(r.returncode, 7)
            self.assertFalse(destino.exists())


class TestDispatcher(unittest.TestCase):
    def test_didio_sinais_estado(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, DIDIO_HOME=str(FRAMEWORK), DIDIO_PROJECT_ROOT=tmp,
                       DIDIO_SINAIS_CHAVE_ARQUIVO=str(Path(tmp, "x")))
            gitbash = Path("C:/Program Files/Git/bin/bash.exe")
            bash = str(gitbash) if gitbash.exists() else "bash"
            try:
                r = subprocess.run([bash, str(FRAMEWORK / "bin" / "didio"), "sinais", "estado"],
                                   env=env, capture_output=True, text=True, encoding="utf-8", timeout=60)
            except FileNotFoundError:
                self.skipTest("bash indisponivel")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("consumo_ligado: false", r.stdout)


if __name__ == "__main__":
    unittest.main()
