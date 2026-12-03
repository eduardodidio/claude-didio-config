"""F93-T06: coluna 'published' no War Room (schema, didio_schema, servidor, board.html). Stdlib, sem rede."""
import importlib.util
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(RAIZ / "lib"))
import didio_schema as ds  # noqa: E402


def carregar_servidor(raiz_projeto):
    os.environ["DIDIO_PROJECT_ROOT"] = str(raiz_projeto)
    spec = importlib.util.spec_from_file_location("didio_board_server_t06", RAIZ / "bin" / "didio-board-server.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def card(status):
    return {"card_id": "WR-1", "title": "t", "source": "s", "created_at": "2026-12-03T00:00:00Z", "status": status}


class PublishedTest(unittest.TestCase):
    def test_move_valido(self):
        self.assertEqual(ds.validate_card_move({"card_id": "WR-1", "status": "published"}), [])

    def test_card_completo_valido(self):
        self.assertEqual(ds.validate_card(card("published")), [])

    def test_create_input_valido(self):
        self.assertEqual(ds.validate_card_create_input({"title": "x", "status": "published"}), [])

    def test_status_invalido_lista_published(self):
        erros = ds.validate_card_move({"card_id": "WR-1", "status": "publicado"})
        self.assertTrue(erros)
        self.assertIn("published", " ".join(erros))

    def test_enum_do_schema(self):
        schema = json.loads((RAIZ / "schemas" / "warroom-card.schema.json").read_text(encoding="utf-8"))
        self.assertIn("published", schema["properties"]["status"]["enum"])

    def test_counts_published(self):
        with tempfile.TemporaryDirectory() as tmp:
            cards = Path(tmp) / "logs" / "warroom" / "cards"
            cards.mkdir(parents=True)
            (cards / "a.json").write_text(json.dumps(card("published")), encoding="utf-8")
            (cards / "b.json").write_text(json.dumps({"card_id": "WR-2", "title": "antigo"}), encoding="utf-8")
            dados = carregar_servidor(tmp).get_warroom_data()
            self.assertEqual(dados["counts"]["published"], 1)
            self.assertEqual(dados["counts"]["incoming"], 1)

    def test_diretorio_vazio(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(carregar_servidor(tmp).get_warroom_data()["counts"]["published"], 0)

    def test_board_html_cols(self):
        html = (RAIZ / "bin" / "board.html").read_text(encoding="utf-8")
        linha = next(l for l in html.splitlines() if "var cols=" in l)
        self.assertIn("'published'", linha)
        self.assertLess(linha.index("'promoted'"), linha.index("'published'"))
        self.assertLess(linha.index("'published'"), linha.index("'deferred'"))


if __name__ == "__main__":
    unittest.main()
