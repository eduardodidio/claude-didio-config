"""F93-T18: favicon do falcao (servidor real em porta efemera, DIDIO_PROJECT_ROOT temporario)."""
import hashlib
import importlib.util
import os
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from http.server import HTTPServer
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
SERVIDOR = RAIZ / "bin" / "didio-board-server.py"
JPG = RAIZ / "bin" / "assets" / "hawk.jpg"


class FaviconTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self._env = os.environ.get("DIDIO_PROJECT_ROOT")
        os.environ["DIDIO_PROJECT_ROOT"] = self._tmp.name
        spec = importlib.util.spec_from_file_location("board_server_t18", SERVIDOR)
        self.mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.mod)
        self.srv = HTTPServer(("127.0.0.1", 0), self.mod.BoardHandler)
        self.porta = self.srv.server_address[1]
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()

    def tearDown(self):
        self.srv.shutdown()
        self.srv.server_close()
        if self._env is None:
            os.environ.pop("DIDIO_PROJECT_ROOT", None)
        else:
            os.environ["DIDIO_PROJECT_ROOT"] = self._env
        self._tmp.cleanup()

    def get(self, caminho):
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{self.porta}{caminho}", timeout=10) as r:
                return r.status, r.headers, r.read()
        except urllib.error.HTTPError as e:
            return e.code, e.headers, e.read()

    def test_favicon_e_asset_devolvem_jpg(self):
        esperado = hashlib.sha256(JPG.read_bytes()).hexdigest()
        for caminho in ("/favicon.ico", "/assets/hawk.jpg"):
            st, h, corpo = self.get(caminho)
            self.assertEqual(st, 200)
            self.assertEqual(h["Content-Type"], "image/jpeg")
            self.assertEqual(hashlib.sha256(corpo).hexdigest(), esperado)

    def test_query_string(self):
        self.assertEqual(self.get("/assets/hawk.jpg?v=2")[0], 200)

    def test_traversal_e_outro_arquivo_404(self):
        self.assertEqual(self.get("/assets/../didio-board-server.py")[0], 404)
        self.assertEqual(self.get("/assets/outro.jpg")[0], 404)

    def test_arquivo_ausente_404_e_servidor_segue(self):
        self.mod.ASSETS_DIR = Path(self._tmp.name) / "vazio"
        self.assertEqual(self.get("/favicon.ico")[0], 404)
        self.assertEqual(self.get("/board.html")[0], 200)

    def test_html_tem_link_icon(self):
        for nome in ("board.html", "dashboard.html"):
            txt = (RAIZ / "bin" / nome).read_text(encoding="utf-8")
            self.assertIn('<link rel="icon" type="image/jpeg" href="/assets/hawk.jpg">', txt)


if __name__ == "__main__":
    unittest.main()
