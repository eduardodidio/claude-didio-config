"""F93-T01: testes de dados do contrato do sinal (schema + lista + exclusoes). Stdlib, sem rede."""
import json
import re
import tempfile
import unittest
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
SCHEMA = RAIZ / "schemas" / "sinal.schema.json"
PORTOES = RAIZ / "schemas" / "sinais-portoes.json"


def carregar_portoes(caminho=PORTOES):
    dados = json.loads(Path(caminho).read_text(encoding="utf-8"))
    if "versao" not in dados:
        raise AssertionError("sinais-portoes.json sem campo 'versao'")
    return dados


def classificar(portao, dados):
    """Retorna ('excluido', id) | ('lista', id) | ('fora', None). Exclusao vence lista."""
    for e in dados["exclusoes"]:
        if re.search(e["regex"], portao, re.IGNORECASE):
            return ("excluido", e["id"])
    for item in dados["lista"]:
        if re.fullmatch(item["regex"], portao):
            return ("lista", item["id"])
    return ("fora", None)


class TestSchema(unittest.TestCase):
    def setUp(self):
        self.s = json.loads(SCHEMA.read_text(encoding="utf-8"))

    def test_draft07_e_raiz_fechada(self):
        self.assertIn("draft-07", self.s["$schema"])
        self.assertIs(self.s["additionalProperties"], False)

    def test_obrigatorios(self):
        esperado = {"id", "versao", "portao", "card", "alert_id", "autor", "ts", "expira", "nonce",
                    "assinatura", "estado"}
        self.assertEqual(set(self.s["required"]), esperado)
        self.assertEqual(set(self.s["properties"]), esperado)

    def test_estado_enum(self):
        self.assertEqual(self.s["properties"]["estado"]["enum"], ["novo", "consumido", "executado", "recusado"])

    def test_padroes(self):
        p = self.s["properties"]
        self.assertTrue(re.fullmatch(p["id"]["pattern"], "SIG-20261203-001"))
        self.assertFalse(re.fullmatch(p["id"]["pattern"], "SIG-2026-1"))
        self.assertTrue(re.search(p["card"]["pattern"], "ABC-1236"))
        self.assertFalse(re.search(p["card"]["pattern"], "abc-1"))
        self.assertIn("null", p["card"]["type"])
        self.assertIn("null", p["alert_id"]["type"])
        self.assertEqual(p["portao"]["maxLength"], 120)
        self.assertFalse(re.search(p["portao"]["pattern"], "a\nb"))
        self.assertTrue(re.fullmatch(p["nonce"]["pattern"], "a" * 32))
        self.assertTrue(re.fullmatch(p["assinatura"]["pattern"], "0" * 64))
        self.assertFalse(re.fullmatch(p["assinatura"]["pattern"], "0" * 63))


class TestPortoes(unittest.TestCase):
    def setUp(self):
        self.d = carregar_portoes()

    def test_cabecalho(self):
        self.assertEqual(self.d["versao"], 1)
        self.assertIs(self.d["consumo_ligado_padrao"], False)
        self.assertEqual([i["id"] for i in self.d["lista"]], ["L1", "L2"])
        self.assertEqual([i["id"] for i in self.d["exclusoes"]], ["E%d" % n for n in range(1, 11)])

    def test_regex_compilam(self):
        for item in self.d["lista"] + self.d["exclusoes"]:
            with self.subTest(item=item["id"]):
                try:
                    re.compile(item["regex"])
                except re.error as exc:
                    self.fail("regex invalida em %s: %s" % (item["id"], exc))

    def test_exemplos_da_lista_casam(self):
        for item in self.d["lista"]:
            with self.subTest(item=item["id"]):
                self.assertEqual(classificar(item["exemplo"], self.d), ("lista", item["id"]))

    def test_frases_do_claude_md_recusadas(self):
        for frase in ["G-F12-SECRET", "G-F12-HOMOLOG", "G-F12-JIRA", "G-F12-PUSH",
                      "G-F12-MERGE", "G-F12-LIGAR", "G-F12-DEPLOY", "G-F12-PLANO-PROD"]:
            with self.subTest(frase=frase):
                self.assertEqual(classificar(frase, self.d)[0], "excluido")

    def test_plano_permitido(self):
        self.assertEqual(classificar("G-F12-PLANO", self.d), ("lista", "L1"))

    def test_fora_da_lista(self):
        for frase in ["G-F12-", "G-F7-PLANO", "G-F1234-PLANO", "g-f12-plano", "", "G-F12-SEGUIR-w2"]:
            with self.subTest(frase=frase):
                self.assertEqual(classificar(frase, self.d), ("fora", None))

    def test_limite_de_tamanho_l1(self):
        self.assertEqual(classificar("G-F12-SEGUIR-" + "A" * 20, self.d)[0], "lista")
        self.assertEqual(classificar("G-F12-SEGUIR-" + "A" * 21, self.d)[0], "fora")

    def test_exclusao_vence_lista(self):
        self.assertEqual(classificar("G-F12-SEGUIR-PRD", self.d), ("excluido", "E5"))

    def test_exclusao_ignora_caixa(self):
        self.assertEqual(classificar("g-f12-push", self.d)[0], "excluido")

    def test_json_sem_versao_falha_com_mensagem(self):
        with tempfile.TemporaryDirectory() as t:
            p = Path(t) / "x.json"
            p.write_text('{"lista": []}', encoding="utf-8")
            with self.assertRaisesRegex(AssertionError, "versao"):
                carregar_portoes(p)

    def test_regex_invalida_detectada(self):
        with self.assertRaises(re.error):
            re.compile("(")


if __name__ == "__main__":
    unittest.main()
