"""F93-T11: ciclo de vida do sinal (listar, validar, consumir, marcar executado). Stdlib."""
import json
import os
import tempfile
import time
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

import didio_sinais_consumo as cs
import didio_sinais_contrato as ct

HEX = "cd" * 32
CHAVE = bytes.fromhex(HEX)
AGORA = datetime(2026, 12, 3, 14, 0, tzinfo=timezone.utc)


def iso(dt):
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def fazer(n=1, **kw):
    s = {"id": f"SIG-20261203-{n:03d}", "versao": 1, "portao": "G-F12-PLANO", "card": "ABC-1236",
         "alert_id": None, "autor": "board-operador", "ts": iso(AGORA),
         "expira": iso(AGORA + timedelta(seconds=ct.VALIDADE_PADRAO_S)), "nonce": f"{n:032x}",
         "estado": "novo"}
    s.update(kw)
    s["assinatura"] = ct.assinar(s, CHAVE)
    return s


class Base(unittest.TestCase):
    def setUp(self):
        self._r, self._k = tempfile.TemporaryDirectory(), tempfile.TemporaryDirectory()
        self.addCleanup(self._r.cleanup)
        self.addCleanup(self._k.cleanup)
        self.root = self._r.name
        self.chave_arq = Path(self._k.name) / "chave"
        self.chave_arq.write_text(HEX, encoding="ascii")
        p = mock.patch.dict(os.environ, {"DIDIO_SINAIS_CHAVE_ARQUIVO": str(self.chave_arq)})
        p.start()
        self.addCleanup(p.stop)
        self.d = cs._dirs(self.root)

    def grava(self, sinal, nome=None):
        self.d["base"].mkdir(parents=True, exist_ok=True)
        p = self.d["base"] / f"{nome or sinal['id']}.json"
        p.write_text(json.dumps(sinal), encoding="utf-8")
        return p

    def arvore(self):
        return sorted(str(p.relative_to(self.root)) for p in Path(self.root).rglob("*"))

    def consumir(self, id="SIG-20261203-001", ligado=True):
        return cs.consumir(self.root, id, "t1", ligado, agora=AGORA)


class Fluxo(Base):
    def test_listar_validar_consumir_executar(self):
        self.grava(fazer(1))
        _, lst = cs.listar(self.root, agora=AGORA)
        self.assertEqual([(i["id"], i["valido"]) for i in lst["sinais"]], [("SIG-20261203-001", True)])
        self.assertEqual(cs.validar_id(self.root, "SIG-20261203-001", AGORA)[0], "ok")
        cod, s = self.consumir()
        self.assertEqual((cod, s["estado"], s["consumo"]["terminal"]), ("ok", "consumido", "t1"))
        self.assertFalse((self.d["base"] / "SIG-20261203-001.json").exists())
        cod, s = cs.marcar_executado(self.root, "SIG-20261203-001", "ok", "feito", AGORA)
        self.assertEqual((cod, s["estado"], s["execucao"]["resultado"]), ("ok", "executado", "ok"))
        self.assertEqual(cs.marcar_executado(self.root, "SIG-20261203-001", "ok", "", AGORA)[0], "nao_consumido")

    def test_flag_desligada_nao_toca_em_nada(self):
        self.grava(fazer(1))
        self.grava(fazer(2, expira="2026-01-01T00:00:00Z"))
        antes = self.arvore()
        for id in ("SIG-20261203-001", "SIG-20261203-002"):
            self.assertEqual(self.consumir(id, ligado=False)[0], "desligado")
        self.assertEqual(self.arvore(), antes)

    def test_replay(self):
        s = fazer(1)
        self.grava(s)
        self.assertEqual(self.consumir()[0], "ok")
        self.assertEqual(self.consumir()[0], "ja_consumido")
        self.grava(s, nome="SIG-20261203-099")
        cod, r = self.consumir("SIG-20261203-099")
        self.assertEqual((cod, r["motivo"]), ("invalido", "nonce_repetido"))
        self.assertTrue((self.d["recusados"] / "SIG-20261203-099.json").exists())

    def test_nonce_em_nonces_jsonl_com_outro_id(self):
        self.d["base"].mkdir(parents=True)
        self.d["nonces"].write_text(json.dumps({"nonce": fazer(1)["nonce"], "id": "SIG-20261203-777"}) + "\n")
        self.grava(fazer(1))
        self.assertEqual(self.consumir()[1]["motivo"], "nonce_repetido")

    def test_invalidos_vao_para_recusados_com_motivo(self):
        casos = {
            1: (fazer(1, expira=iso(AGORA - timedelta(seconds=1))), "expirado"),
            2: (fazer(2, ts=iso(AGORA + timedelta(seconds=121))), "ts_futuro"),
            3: ({**fazer(3), "assinatura": ""}, "assinatura_ausente"),
            4: ({**fazer(4), "portao": "G-F12-SEGUIR"}, "assinatura_invalida"),
        }
        for n, (s, motivo) in casos.items():
            self.grava(s)
            cod, r = self.consumir(s["id"])
            self.assertEqual((cod, r["motivo"]), ("invalido", motivo), n)
            rec = json.loads((self.d["recusados"] / f"{s['id']}.json").read_text())
            self.assertEqual((rec["estado"], rec["recusa"]["motivo"]), ("recusado", motivo))
            self.assertFalse((self.d["base"] / f"{s['id']}.json").exists())

    def test_corrompido(self):
        self.d["base"].mkdir(parents=True)
        (self.d["base"] / "SIG-20261203-005.json").write_text("{nao json")
        self.assertEqual(self.consumir("SIG-20261203-005")[1]["motivo"], "json_corrompido")
        self.assertTrue((self.d["recusados"] / "SIG-20261203-005.json").exists())

    def test_chave_ausente(self):
        self.grava(fazer(1))
        self.chave_arq.unlink()
        cod, r = self.consumir()
        self.assertEqual((cod, r["motivo"]), ("invalido", "chave_ausente"))
        self.assertTrue((self.d["recusados"] / "SIG-20261203-001.json").exists())

    def test_id_inexistente_e_malformado(self):
        self.assertEqual(self.consumir("SIG-20261203-404"),
                         ("invalido", {"id": "SIG-20261203-404", "motivo": "nao_encontrado"}))
        self.assertEqual(self.consumir("../x")[1]["motivo"], "nao_encontrado")
        self.assertEqual(cs.validar_id(self.root, "SIG-20261203-404", AGORA)[1]["motivo"], "nao_encontrado")
        self.assertFalse(self.d["recusados"].exists())

    def test_id_diferente_do_arquivo(self):
        self.grava(fazer(1), nome="SIG-20261203-050")
        self.assertEqual(self.consumir("SIG-20261203-050")[1]["motivo"], "schema_invalido:id")


class Eventos(Base):
    def test_log_sem_chave_nem_assinatura_completa(self):
        s = fazer(1)
        self.grava(s)
        self.consumir()
        cs.marcar_executado(self.root, s["id"], "falhou", "nota", AGORA)
        self.grava(fazer(2, expira="2026-01-01T00:00:00Z"))
        self.consumir("SIG-20261203-002")
        texto = self.d["eventos"].read_text(encoding="utf-8")
        self.assertNotIn(HEX, texto)
        self.assertNotIn(s["assinatura"], texto)
        linhas = [json.loads(x) for x in texto.splitlines()]
        self.assertEqual([x["evento"] for x in linhas], ["consumido", "executado", "recusado"])
        self.assertEqual(linhas[0]["sig8"], s["assinatura"][:8])
        self.assertEqual(linhas[0]["terminal"], "t1")
        nonces = self.d["nonces"].read_text()
        self.assertIn(s["nonce"], nonces)
        self.assertNotIn(s["assinatura"], nonces)


class Marcar(Base):
    def setUp(self):
        super().setUp()
        self.grava(fazer(1))
        self.consumir()

    def test_nota_e_resultado(self):
        id = "SIG-20261203-001"
        self.assertEqual(cs.marcar_executado(self.root, id, "ok", "x" * 201, AGORA)[1]["motivo"], "nota_invalida")
        self.assertEqual(cs.marcar_executado(self.root, id, "ok", "a\nb", AGORA)[1]["motivo"], "nota_invalida")
        self.assertEqual(cs.marcar_executado(self.root, id, "talvez", "", AGORA)[1]["motivo"], "resultado_invalido")
        self.assertEqual(cs.marcar_executado(self.root, id, "desistiu", "x" * 200, AGORA)[0], "ok")

    def test_nao_consumido(self):
        self.assertEqual(cs.marcar_executado(self.root, "SIG-20261203-009", "ok", None, AGORA)[0], "nao_consumido")


class ListagemEEstado(Base):
    def test_todos_inclui_consumidos_e_recusados_e_card_none(self):
        self.grava(fazer(1))
        self.grava(fazer(2, card=None))
        self.grava(fazer(3, expira="2026-01-01T00:00:00Z"))
        self.consumir("SIG-20261203-001")
        self.consumir("SIG-20261203-003")
        _, novos = cs.listar(self.root, agora=AGORA)
        self.assertEqual([i["id"] for i in novos["sinais"]], ["SIG-20261203-002"])
        self.assertIsNone(novos["sinais"][0]["card"])
        _, todos = cs.listar(self.root, todos=True, agora=AGORA)
        self.assertEqual({(i["id"], i["estado"]) for i in todos["sinais"]},
                         {("SIG-20261203-002", "novo"), ("SIG-20261203-001", "consumido"),
                          ("SIG-20261203-003", "recusado")})

    def test_vazio_e_500_sinais_rapido(self):
        self.assertEqual(cs.listar(self.root, agora=AGORA), ("ok", {"sinais": []}))
        for n in range(1, 501):
            self.grava(fazer(n))
        t0 = time.monotonic()
        _, r = cs.listar(self.root, agora=AGORA)
        self.assertEqual(len(r["sinais"]), 500)
        self.assertLess(time.monotonic() - t0, 2.0)

    def test_flag_ligada(self):
        cfg = Path(self.root) / "didio.config.json"
        self.assertFalse(cs.flag_ligada(self.root))
        cfg.write_text("{corrompido")
        self.assertFalse(cs.flag_ligada(self.root))
        for valor, esperado in ((True, True), ("true", False), (1, False), (False, False)):
            cfg.write_text(json.dumps({"board_sinais": {"consumo_ligado": valor}}))
            self.assertIs(cs.flag_ligada(self.root), esperado)
        cfg.write_text(json.dumps({"board_sinais": []}))
        self.assertFalse(cs.flag_ligada(self.root))

    def test_estado_sem_valor_da_chave(self):
        self.grava(fazer(1))
        self.grava(fazer(2))
        self.consumir("SIG-20261203-002")
        _, e = cs.estado(self.root)
        self.assertEqual(e["chave_presente"], "SIM")
        self.assertEqual(e["contagens"], {"novos": 1, "consumidos": 1, "executados": 0, "recusados": 0})
        self.assertNotIn(HEX, json.dumps(e))
        self.chave_arq.unlink()
        self.assertEqual(cs.estado(self.root)[1]["chave_presente"], "NÃO")

    def test_codigos_de_saida(self):
        self.assertEqual(cs.CODIGOS_SAIDA,
                         {"ok": 0, "desligado": 3, "invalido": 4, "ja_consumido": 5, "nao_consumido": 6})


if __name__ == "__main__":
    unittest.main()
