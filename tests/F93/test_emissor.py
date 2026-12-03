"""F93-T12: emissor do sinal (puro, relogio fixo, chave temporaria fora do workspace)."""
import json
import re
import sys
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(RAIZ / "lib"))
import didio_sinais_contrato as c  # noqa: E402
import didio_sinais_emissor as em  # noqa: E402

AGORA = datetime(2026, 12, 3, 14, 5, 0, tzinfo=timezone.utc)


class EmissorTest(unittest.TestCase):
    def setUp(self):
        self._t1, self._t2 = tempfile.TemporaryDirectory(), tempfile.TemporaryDirectory()
        self.raiz, self.fora = Path(self._t1.name), Path(self._t2.name)
        self.chave_arq = self.fora / "chave"
        self.chave_arq.write_text("ab" * 32, encoding="ascii")
        self.env = {"DIDIO_SINAIS_CHAVE_ARQUIVO": str(self.chave_arq)}
        self.pasta = self.raiz / "logs" / "warroom" / "sinais"

    def tearDown(self):
        self._t1.cleanup()
        self._t2.cleanup()

    def emitir(self, portao="G-F12-PLANO", card="ABC-1236", env=None):
        return em.emitir(self.raiz, portao, card, "ALT-20261203-001", agora=AGORA, env=env or self.env)

    def arquivos(self):
        return sorted(self.pasta.glob("SIG-*.json"))

    def eventos(self):
        f = self.pasta / "eventos.jsonl"
        return [json.loads(x) for x in f.read_text(encoding="utf-8").splitlines()] if f.exists() else []

    def test_happy_sinal_valido(self):
        r = self.emitir()
        self.assertEqual(r["sinal"], "SIG-20261203-001")
        sinal = json.loads(self.arquivos()[0].read_text(encoding="utf-8"))
        chave = c.carregar_chave(self.raiz, None, self.env)
        self.assertIsNone(c.validar(sinal, chave, AGORA, {sinal["nonce"]: sinal["id"]}))
        self.assertEqual(sinal["autor"], "board-operador")
        self.assertEqual(sinal["estado"], "novo")
        self.assertEqual(sinal["expira"], "2026-12-03T22:05:00Z")
        self.assertEqual(self.eventos()[-1]["evento"], "emitido")

    def test_dois_sinais_ids_sequenciais_nonces_distintos(self):
        a, b = self.emitir(), self.emitir("G-F94-PLANO")
        self.assertEqual((a["sinal"], b["sinal"]), ("SIG-20261203-001", "SIG-20261203-002"))
        linhas = (self.pasta / "nonces.jsonl").read_text().splitlines()
        self.assertEqual(len({json.loads(x)["nonce"] for x in linhas}), 2)

    def test_portao_vazio_ou_none(self):
        for p in (None, "", "   "):
            self.assertEqual(self.emitir(p), {"sinal": None, "motivo": "sem_portao"})
        self.assertEqual(self.arquivos(), [])

    def test_excluidos(self):
        for p in ("G-F12-HOMOLOG", "G-F12-DEPLOY: x"):
            self.assertEqual(self.emitir(p)["motivo"], "portao_excluido")
        self.assertEqual(self.arquivos(), [])
        self.assertEqual([e["evento"] for e in self.eventos()], ["emissao_negada"] * 2)

    def test_fora_da_lista(self):
        self.assertEqual(self.emitir("qualquer coisa")["motivo"], "portao_fora_da_lista")

    def test_sem_chave(self):
        r = self.emitir(env={"DIDIO_SINAIS_CHAVE_ARQUIVO": str(self.fora / "nao-existe")})
        self.assertEqual(r["motivo"], "chave_ausente")
        self.assertEqual(self.arquivos(), [])

    def test_chave_no_workspace(self):
        dentro = self.raiz / "chave"
        dentro.write_text("ab" * 32, encoding="ascii")
        r = self.emitir(env={"DIDIO_SINAIS_CHAVE_ARQUIVO": str(dentro)})
        self.assertEqual(r["motivo"], "chave_no_workspace")
        self.assertEqual(self.arquivos(), [])

    def test_portao_121_chars(self):
        self.assertEqual(self.emitir("G-F12-SEGUIR-" + "A" * 108)["motivo"], "schema_invalido")
        self.assertEqual(self.arquivos(), [])

    def test_card_invalido_e_card_nulo(self):
        self.assertEqual(self.emitir(card="abc")["motivo"], "schema_invalido")
        self.assertIsNotNone(self.emitir(card=None)["sinal"])

    def test_evento_nao_vaza_chave(self):
        self.emitir()
        self.emitir("G-F12-DEPLOY: x")
        texto = (self.pasta / "eventos.jsonl").read_text(encoding="utf-8")
        self.assertNotIn("ab" * 32, texto)
        self.assertNotIn("assinatura", texto)

    def test_id_nao_reaproveita_sinal_ja_consumido(self):
        a = self.emitir()
        (self.pasta / "consumidos").mkdir()
        self.arquivos()[0].rename(self.pasta / "consumidos" / f"{a['sinal']}.json")
        (self.pasta / "recusados").mkdir()
        (self.pasta / "recusados" / "SIG-20261203-002.json").write_text("{}", encoding="utf-8")
        b = self.emitir()
        self.assertEqual(b["sinal"], "SIG-20261203-003")
        self.assertEqual([p.name for p in self.arquivos()], ["SIG-20261203-003.json"])

    def test_sem_subprocess_e_tamanho(self):
        fonte = (RAIZ / "lib" / "didio_sinais_emissor.py").read_text(encoding="utf-8")
        self.assertIsNone(re.search(r"subprocess|os\.system", fonte))
        self.assertLessEqual(len(fonte.splitlines()), 150)


if __name__ == "__main__":
    unittest.main()
