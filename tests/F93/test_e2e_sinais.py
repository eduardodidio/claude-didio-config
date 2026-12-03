"""F93-T16: e2e clique -> sinal -> vigia -> validar -> consumir (raiz temporaria, servidor em subprocess)."""
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path

FRAMEWORK = Path(__file__).resolve().parent.parent.parent
SERVIDOR = FRAMEWORK / "bin" / "didio-board-server.py"
CLI = FRAMEWORK / "bin" / "didio-sinais.py"
# O vigia e do projeto, nunca do framework: caminho vem da variavel F93_VIGIA (sem ela o e2e e pulado).
VIGIA = Path(os.environ["F93_VIGIA"]) if os.environ.get("F93_VIGIA") else None
TIMEOUT = 30


def porta_livre():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


@unittest.skipUnless(VIGIA and VIGIA.is_file(), "F93_VIGIA nao definido (vigia do projeto)")
class E2E(unittest.TestCase):
    def setUp(self):
        self._t1, self._t2 = tempfile.TemporaryDirectory(), tempfile.TemporaryDirectory()
        self.addCleanup(self._t1.cleanup)
        self.addCleanup(self._t2.cleanup)
        self.raiz = Path(self._t1.name).resolve()
        self.fora = Path(self._t2.name).resolve()
        self.chave = self.fora / "chave"
        self.env = dict(os.environ, DIDIO_PROJECT_ROOT=str(self.raiz),
                        DIDIO_SINAIS_CHAVE_ARQUIVO=str(self.chave))
        self.env.pop("DIDIO_DEBUG", None)
        self.alerts = self.raiz / "logs" / "warroom" / "alerts"
        self.alerts.mkdir(parents=True)
        self.sinais = self.raiz / "logs" / "warroom" / "sinais"
        self.proc = None

    def tearDown(self):
        if self.proc is not None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait(timeout=10)

    # ---- helpers
    def cli(self, *args):
        return subprocess.run([sys.executable, "-I", str(CLI), *args], env=self.env, capture_output=True,
                              text=True, encoding="utf-8", cwd=str(self.raiz), timeout=TIMEOUT)

    def _dispatcher(self):
        """Imita `didio sinais ...` (bin/didio descarta 'sinais' e chama didio-sinais.py): o vigia monta
        `<--didio> sinais listar --json`, forma que o CLI direto nao aceita."""
        w = self.fora / "didio_fake.py"
        w.write_text(
            "import subprocess, sys\n"
            f"cli = {str(CLI)!r}\n"
            "args = sys.argv[1:]\n"
            "assert args and args[0] == 'sinais', args\n"
            "sys.exit(subprocess.run([sys.executable, '-I', cli, *args[1:]]).returncode)\n",
            encoding="utf-8")
        return w

    def vigia(self):
        return subprocess.run(
            [sys.executable, "-I", str(VIGIA), "--didio", f'"{sys.executable}" -I "{self._dispatcher()}"',
             "--raiz", str(self.raiz)],
            env=self.env, capture_output=True, text=True, encoding="utf-8", errors="replace",  # vigia imprime cp1252 no Windows
            cwd=str(self.raiz), timeout=TIMEOUT)

    def subir(self):
        self.porta = porta_livre()
        self.proc = subprocess.Popen(
            [sys.executable, str(SERVIDOR), "--port", str(self.porta), "--no-open"], env=self.env,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, cwd=str(self.raiz))
        fim = time.time() + 20
        while time.time() < fim:
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{self.porta}/api/alerts", timeout=2).read()
                return
            except (urllib.error.URLError, OSError):
                if self.proc.poll() is not None:
                    self.fail("servidor encerrou ao subir")
                time.sleep(0.3)
        self.fail("servidor nao subiu")

    def alerta(self, aid, **extra):
        d = {"alert_id": aid, "status": "pending", "suggestion": ""}
        d.update(extra)
        (self.alerts / f"{aid}.json").write_text(json.dumps(d), encoding="utf-8")

    def post(self, caminho, corpo):
        req = urllib.request.Request(f"http://127.0.0.1:{self.porta}{caminho}", data=json.dumps(corpo).encode(),
                                     headers={"Content-Type": "application/json"}, method="POST")
        with urllib.request.urlopen(req, timeout=10) as r:
            return json.loads(r.read())

    def arvore(self):
        return sorted(str(p.relative_to(self.raiz)) for p in self.raiz.rglob("*"))

    def novos(self):
        return sorted(self.sinais.glob("SIG-*.json")) if self.sinais.exists() else []

    def ligar_flag(self):
        (self.raiz / "didio.config.json").write_text(
            json.dumps({"board_sinais": {"consumo_ligado": True}}), encoding="utf-8")

    def gerar_chave(self):
        r = self.cli("gerar-chave", "--destino", str(self.chave))
        self.assertEqual(r.returncode, 0, r.stderr)

    def consumir_em_paralelo(self, sid):
        cmd = [sys.executable, "-I", str(CLI), "consumir", sid]
        ps = [subprocess.Popen(cmd + ["--terminal", f"T{i}"], env=self.env, cwd=str(self.raiz),
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE) for i in range(2)]
        self.ultimas_saidas = [p.communicate(timeout=TIMEOUT) for p in ps]
        return sorted(p.returncode for p in ps)

    # ---- cenarios
    def test_fluxo_completo(self):
        self.gerar_chave()
        self.subir()
        self.alerta("ALT-20261203-001", frase="G-F12-PLANO", card_id="ABC-9001")
        resp = self.post("/api/alerts/approve", {"alert_id": "ALT-20261203-001"})
        self.assertTrue(resp["sinal"])
        sid = resp["sinal"]

        r = self.cli("listar", "--json")
        self.assertEqual(r.returncode, 0, r.stderr)
        dados = json.loads(r.stdout)
        self.assertEqual(len(dados["sinais"]), 1)
        self.assertTrue(dados["sinais"][0]["valido"])
        self.assertIs(dados["vale_como_frase"], False)  # contrato: campo no topo do JSON (flag off)

        v1 = self.vigia()
        self.assertEqual(v1.returncode, 10, v1.stdout + v1.stderr)
        self.assertIn("consumo desligado", v1.stdout)
        self.assertEqual(self.vigia().returncode, 0)

        antes = self.arvore()
        self.assertEqual(self.cli("consumir", sid).returncode, 3)
        self.assertEqual(self.arvore(), antes)

        self.ligar_flag()
        self.assertEqual(self.consumir_em_paralelo(sid), [0, 5])
        self.assertTrue((self.sinais / "consumidos" / f"{sid}.json").exists())
        self.assertEqual(self.cli("marcar-executado", sid, "--resultado", "ok").returncode, 0)

        self.alerta("ALT-20261203-002", frase="G-F94-PLANO")
        self.post("/api/alerts/approve-all", {})
        self.assertEqual(self.novos(), [])
        self.alerta("ALT-20261203-003", frase="G-F12-HOMOLOG")
        resp = self.post("/api/alerts/approve", {"alert_id": "ALT-20261203-003"})
        self.assertIsNone(resp["sinal"])
        self.assertEqual(resp["sinal_motivo"], "portao_excluido")
        self.assertEqual(self.novos(), [])

    def test_corrida_dez_rodadas(self):
        self.gerar_chave()
        self.subir()
        self.ligar_flag()
        for i in range(1, 11):
            aid = f"ALT-20261203-{i:03d}"
            self.alerta(aid, frase="G-F12-PLANO")
            sid = self.post("/api/alerts/approve", {"alert_id": aid})["sinal"]
            self.assertEqual(self.consumir_em_paralelo(sid), [0, 5], f"rodada {i} {sid} {self.ultimas_saidas}")

    def test_sem_chave(self):
        self.subir()
        self.alerta("ALT-20261203-001", frase="G-F12-PLANO")
        resp = self.post("/api/alerts/approve", {"alert_id": "ALT-20261203-001"})
        self.assertIsNone(resp["sinal"])
        self.assertEqual(resp["sinal_motivo"], "chave_ausente")
        self.assertEqual(self.novos(), [])
        self.assertEqual(self.vigia().returncode, 0)


if __name__ == "__main__":
    unittest.main()
