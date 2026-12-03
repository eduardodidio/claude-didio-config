"""F93-T05: testes do contrato HMAC do sinal. Stdlib, deterministico (agora injetado)."""
import io
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timedelta, timezone
from pathlib import Path

import didio_sinais_contrato as c

AGORA = datetime(2026, 12, 3, 14, 0, tzinfo=timezone.utc)
HEX = "ab" * 32
CHAVE = bytes.fromhex(HEX)


def iso(dt):
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def novo(**kw):
    s = {"id": "SIG-20261203-001", "versao": 1, "portao": "G-F12-PLANO", "card": "ABC-1236",
         "alert_id": "ALT-20261203-001", "autor": "board-operador", "ts": iso(AGORA),
         "expira": iso(AGORA + timedelta(seconds=c.VALIDADE_PADRAO_S)), "nonce": "0123456789abcdef" * 2,
         "estado": "novo"}
    s.update(kw)
    s["assinatura"] = c.assinar(s, CHAVE)
    return s


class Assinatura(unittest.TestCase):
    def test_deterministica(self):
        self.assertEqual(c.assinar(novo(), CHAVE), c.assinar(novo(), CHAVE))
        self.assertTrue(c.verificar(novo(), CHAVE))

    def test_cada_campo_assinado_muda(self):
        base = novo()
        trocas = {"id": "SIG-20261203-002", "portao": "G-F12-SEGUIR", "card": "ABC-1",
                  "ts": "2026-12-03T14:00:01Z", "expira": "2026-12-03T23:00:00Z", "nonce": "f" * 32}
        self.assertEqual(set(trocas), set(c.CAMPOS_ASSINADOS))
        for k, v in trocas.items():
            alt = dict(base, **{k: v})
            self.assertNotEqual(c.assinar(alt, CHAVE), base["assinatura"], k)
            self.assertFalse(c.verificar(alt, CHAVE), k)

    def test_autor_estado_fora_da_assinatura(self):
        base = novo()
        self.assertEqual(c.assinar(dict(base, estado="consumido", autor="x"), CHAVE), base["assinatura"])

    def test_verificar_sem_assinatura(self):
        s = novo()
        del s["assinatura"]
        self.assertFalse(c.verificar(s, CHAVE))


class Chave(unittest.TestCase):
    def setUp(self):
        self._r = tempfile.TemporaryDirectory()
        self._k = tempfile.TemporaryDirectory()
        self.root, self.kdir = Path(self._r.name), Path(self._k.name)
        self.addCleanup(self._r.cleanup)
        self.addCleanup(self._k.cleanup)

    def env(self, p):
        return {"DIDIO_SINAIS_CHAVE_ARQUIVO": str(p)}

    def test_ok(self):
        f = self.kdir / "chave"
        f.write_text(HEX + "\n")
        self.assertEqual(c.carregar_chave(self.root, None, self.env(f)), CHAVE)

    def test_no_workspace(self):
        f = self.root / "chave"
        f.write_text(HEX)
        with self.assertRaises(c.ChaveNoWorkspace):
            c.carregar_chave(self.root, None, self.env(f))

    def test_no_didio_home(self):
        f = self.kdir / "sub" / "chave"
        f.parent.mkdir()
        f.write_text(HEX)
        with self.assertRaises(c.ChaveNoWorkspace):
            c.carregar_chave(self.root, self.kdir, self.env(f))

    def test_invalidas_e_sem_vazamento(self):
        casos = {"vazio": "", "63hex": HEX[:-1], "naohex": "zz" * 32, "65hex": HEX + "a"}
        for nome, txt in casos.items():
            f = self.kdir / nome
            f.write_text(txt)
            out, err = io.StringIO(), io.StringIO()
            with redirect_stdout(out), redirect_stderr(err), self.assertRaises(c.ChaveAusente) as cm:
                c.carregar_chave(self.root, None, self.env(f))
            for amostra in (str(cm.exception), repr(cm.exception), out.getvalue(), err.getvalue()):
                self.assertNotIn(HEX[:16], amostra)
                if txt:
                    self.assertNotIn(txt, amostra)

    def test_inexistente(self):
        with self.assertRaises(c.ChaveAusente):
            c.carregar_chave(self.root, None, self.env(self.kdir / "nao-existe"))


class Validar(unittest.TestCase):
    def v(self, s, chave=CHAVE, agora=AGORA, nonces=None):
        return c.validar(s, chave, agora, nonces or {})

    def test_valido(self):
        self.assertIsNone(self.v(novo()))

    def test_card_e_alert_nulos(self):
        self.assertIsNone(self.v(novo(card=None, alert_id=None)))

    def test_json_corrompido(self):
        for x in ([], "texto", None, 3):
            self.assertEqual(self.v(x), "json_corrompido")

    def test_schema(self):
        self.assertEqual(self.v(dict(novo(), extra=1)), "schema_invalido:extra")
        s = novo()
        del s["nonce"]
        self.assertEqual(self.v(s), "schema_invalido:nonce")
        self.assertEqual(self.v(dict(novo(), versao="1")), "schema_invalido:versao")
        self.assertEqual(self.v(dict(novo(), versao=True)), "schema_invalido:versao")
        self.assertEqual(self.v(dict(novo(), ts="ontem")), "schema_invalido:ts")
        self.assertEqual(self.v(dict(novo(), ts="2026-12-03T14:00:00")), "schema_invalido:ts")
        self.assertEqual(self.v(dict(novo(), portao="a\nb")), "schema_invalido:portao")
        self.assertEqual(self.v(dict(novo(), estado="x")), "schema_invalido:estado")

    def test_chave(self):
        self.assertEqual(self.v(novo(), chave=None), "chave_ausente")
        self.assertEqual(self.v(novo(), chave=b""), "chave_ausente")
        self.assertEqual(self.v(novo(), chave=c.ChaveNoWorkspace("x")), "chave_no_workspace")

    def test_assinatura(self):
        s = novo()
        del s["assinatura"]
        self.assertEqual(self.v(s), "assinatura_ausente")
        self.assertEqual(self.v(dict(novo(), assinatura="0" * 64)), "assinatura_invalida")
        self.assertEqual(self.v(dict(novo(), assinatura="nao-hex")), "assinatura_invalida")
        for k, val in {"id": "SIG-20261203-009", "portao": "G-F12-SEGUIR", "card": "ABC-2",
                       "nonce": "e" * 32, "expira": "2026-12-04T00:00:00Z"}.items():
            self.assertEqual(self.v(dict(novo(), **{k: val})), "assinatura_invalida", k)
        self.assertEqual(self.v(novo(), chave=bytes(32)), "assinatura_invalida")

    def test_ts_futuro_limite(self):
        exp = iso(AGORA + timedelta(hours=8))
        self.assertIsNone(self.v(novo(ts=iso(AGORA + timedelta(seconds=120)), expira=exp)))
        self.assertEqual(self.v(novo(ts=iso(AGORA + timedelta(seconds=121)), expira=exp)), "ts_futuro")

    def test_expira_limites(self):
        s = novo(ts=iso(AGORA - timedelta(hours=1)), expira=iso(AGORA))
        self.assertIsNone(self.v(s, agora=AGORA))
        self.assertEqual(self.v(s, agora=AGORA + timedelta(seconds=1)), "expirado")

    def test_expira_antes_ou_igual_a_ts(self):
        self.assertEqual(self.v(novo(expira=iso(AGORA - timedelta(hours=1)))), "expirado")
        self.assertEqual(self.v(novo(ts=iso(AGORA), expira=iso(AGORA))), "expirado")

    def test_nonce(self):
        s = novo()
        self.assertEqual(self.v(s, nonces={s["nonce"]: "SIG-20261203-777"}), "nonce_repetido")
        self.assertIsNone(self.v(s, nonces={s["nonce"]: s["id"]}))

    def test_portoes(self):
        self.assertEqual(self.v(novo(portao="G-F12-LIGAR")), "portao_excluido")
        self.assertEqual(self.v(novo(portao="G-F12-HOMOLOG")), "portao_excluido")
        self.assertEqual(self.v(novo(portao="G-QUALQUER-COISA")), "portao_fora_da_lista")
        self.assertIsNone(self.v(novo(portao="G-F12-PLANO")))

    def test_ordem_schema_antes_de_chave(self):
        self.assertEqual(self.v(dict(novo(), extra=1), chave=None), "schema_invalido:extra")

    def test_motivos(self):
        self.assertEqual(len(set(c.MOTIVOS)), 12)


class Portoes(unittest.TestCase):
    def test_classificar(self):
        p = c.carregar_portoes()
        self.assertIs(p, c.carregar_portoes())
        self.assertIsNone(c.classificar_portao("G-F94-PLANO", p))
        self.assertEqual(c.classificar_portao("g-f94-plano push", p), "portao_excluido")
        self.assertEqual(c.classificar_portao("G-F94-PLANO\n", p), "portao_fora_da_lista")


if __name__ == "__main__":
    unittest.main()
