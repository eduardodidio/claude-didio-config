"""F93-T12: sinal so em /api/alerts/approve (servidor HTTP em thread, porta efemera, temp dirs)."""
import importlib.util
import json
import os
import re
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from datetime import datetime, timezone
from http.server import HTTPServer
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
SERVIDOR = RAIZ / "bin" / "didio-board-server.py"
sys.path.insert(0, str(RAIZ / "lib"))
import didio_sinais_contrato as c  # noqa: E402


class ServidorSinalTest(unittest.TestCase):
    def setUp(self):
        self._t1, self._t2 = tempfile.TemporaryDirectory(), tempfile.TemporaryDirectory()
        self.raiz, self.fora = Path(self._t1.name), Path(self._t2.name)
        self.chave = self.fora / "chave"
        self.chave.write_text("cd" * 32, encoding="ascii")
        self._env = {k: os.environ.get(k) for k in ("DIDIO_PROJECT_ROOT", "DIDIO_SINAIS_CHAVE_ARQUIVO")}
        os.environ["DIDIO_PROJECT_ROOT"] = str(self.raiz)
        os.environ["DIDIO_SINAIS_CHAVE_ARQUIVO"] = str(self.chave)
        spec = importlib.util.spec_from_file_location("board_server_t12", SERVIDOR)
        self.mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.mod)
        self.alerts = self.mod.get_alerts_dir()
        self.alerts.mkdir(parents=True, exist_ok=True)
        self.srv = HTTPServer(("127.0.0.1", 0), self.mod.BoardHandler)
        self.porta = self.srv.server_address[1]
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()
        self.sinais = self.raiz / "logs" / "warroom" / "sinais"

    def tearDown(self):
        self.srv.shutdown()
        self.srv.server_close()
        for k, v in self._env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        self._t1.cleanup()
        self._t2.cleanup()

    def alerta(self, aid="ALT-20261203-001", **extra):
        d = {"alert_id": aid, "status": "pending", "suggestion": ""}
        d.update(extra)
        (self.alerts / f"{aid}.json").write_text(json.dumps(d), encoding="utf-8")
        return aid

    def post(self, caminho, corpo):
        req = urllib.request.Request(f"http://127.0.0.1:{self.porta}{caminho}", data=json.dumps(corpo).encode(),
                                     headers={"Content-Type": "application/json"}, method="POST")
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, json.loads(r.read())

    def arquivos(self):
        return sorted(self.sinais.glob("SIG-*.json")) if self.sinais.exists() else []

    def status_alerta(self, aid):
        return json.loads((self.alerts / f"{aid}.json").read_text(encoding="utf-8"))["status"]

    def test_aprovar_com_frase_grava_sinal_valido(self):
        aid = self.alerta(frase="G-F12-PLANO", card_id="ABC-1236")
        st, resp = self.post("/api/alerts/approve", {"alert_id": aid})
        self.assertEqual(st, 200)
        self.assertEqual(len(self.arquivos()), 1)
        self.assertEqual(resp["sinal"], self.arquivos()[0].stem)
        self.assertEqual(self.status_alerta(aid), "approved")
        sinal = json.loads(self.arquivos()[0].read_text(encoding="utf-8"))
        self.assertEqual(sinal["card"], "ABC-1236")
        self.assertIsNone(c.validar(sinal, c.carregar_chave(self.raiz, None, os.environ),
                                    datetime.now(timezone.utc), {sinal["nonce"]: sinal["id"]}))

    def test_portao_explicito_vence_frase(self):
        aid = self.alerta(portao="G-F94-PLANO", frase="G-F12-PLANO")
        self.post("/api/alerts/approve", {"alert_id": aid})
        self.assertEqual(json.loads(self.arquivos()[0].read_text())["portao"], "G-F94-PLANO")

    def test_excluidos_sem_arquivo(self):
        for i, frase in enumerate(("G-F12-HOMOLOG", "G-F12-DEPLOY: x"), 1):
            aid = self.alerta(f"ALT-20261203-00{i}", frase=frase)
            st, resp = self.post("/api/alerts/approve", {"alert_id": aid})
            self.assertEqual((st, resp["sinal"], resp["sinal_motivo"]), (200, None, "portao_excluido"))
        self.assertEqual(self.arquivos(), [])

    def test_sem_chave(self):
        os.environ["DIDIO_SINAIS_CHAVE_ARQUIVO"] = str(self.fora / "nao-existe")
        aid = self.alerta(frase="G-F12-PLANO")
        st, resp = self.post("/api/alerts/approve", {"alert_id": aid})
        self.assertEqual((st, resp["sinal_motivo"]), (200, "chave_ausente"))
        self.assertEqual(self.arquivos(), [])
        self.assertEqual(self.status_alerta(aid), "approved")

    def test_sem_portao(self):
        aid = self.alerta()
        _, resp = self.post("/api/alerts/approve", {"alert_id": aid})
        self.assertEqual(resp["sinal_motivo"], "sem_portao")

    def test_dois_alertas_dois_sinais(self):
        a = self.alerta("ALT-20261203-001", frase="G-F12-PLANO")
        b = self.alerta("ALT-20261203-002", frase="G-F94-PLANO")
        self.post("/api/alerts/approve", {"alert_id": a})
        self.post("/api/alerts/approve", {"alert_id": b})
        self.assertEqual(len(self.arquivos()), 2)

    def test_erro_do_emissor_nao_derruba_aprovacao(self):
        aid = self.alerta(frase="G-F12-PLANO")

        def quebra():
            raise OSError("pasta sem permissao")
        self.mod._get_emissor = quebra
        st, resp = self.post("/api/alerts/approve", {"alert_id": aid})
        self.assertEqual((st, resp["sinal"], resp["sinal_motivo"]), (200, None, "erro_emissor"))
        self.assertEqual(self.status_alerta(aid), "approved")

    def test_outras_rotas_nao_emitem(self):
        for i in range(1, 4):
            self.alerta(f"ALT-20261203-00{i}", frase="G-F12-PLANO")
        self.post("/api/alerts/reject", {"alert_id": "ALT-20261203-001"})
        self.post("/api/alerts/approve-all", {})
        self.post("/api/alerts/dismiss-all", {})
        self.post("/api/command", {"action": "didio x"})
        self.assertEqual(self.arquivos(), [])

    def test_warroom_move_e_scheduler_approve_nao_emitem(self):
        for caminho, corpo in (("/api/warroom/move", {"card_id": "WR-1", "status": "published"}),
                               ("/api/scheduler/approve/F01", {}),
                               ("/api/scheduler/approve-all", {})):
            try:
                self.post(caminho, corpo)
            except urllib.error.HTTPError:
                pass
        self.assertEqual(self.arquivos(), [])

    def test_emissao_so_no_ramo_approve_e_sem_subprocess(self):
        fonte = SERVIDOR.read_text(encoding="utf-8")
        self.assertEqual(len(re.findall(r"\.emitir\(", fonte)), 1)
        self.assertIsNone(re.search(r"subprocess|os\.system", fonte))


if __name__ == "__main__":
    unittest.main()
