"""F93-T19: extensao local por projeto (board_sinais no didio.config.json do PROJETO)."""
import json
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


class ExtensaoTest(unittest.TestCase):
    def setUp(self):
        self._t = tempfile.TemporaryDirectory()
        self.addCleanup(self._t.cleanup)
        self.raiz = Path(self._t.name)

    def cfg(self, bloco):
        (self.raiz / "didio.config.json").write_text(json.dumps({"board_sinais": bloco}), encoding="utf-8")

    def classif(self, portao):
        return c.classificar_portao(portao, c.carregar_portoes(project_root=self.raiz))

    def test_sem_board_sinais_so_base(self):
        (self.raiz / "didio.config.json").write_text("{}", encoding="utf-8")
        self.assertIsNone(self.classif("G-F12-PLANO"))
        self.assertEqual(self.classif("G-F12-OUTRO"), "portao_fora_da_lista")

    def test_sem_arquivo_so_base(self):
        self.assertEqual(self.classif("G-F12-OUTRO"), "portao_fora_da_lista")

    def test_lista_extra_aceita_portao(self):
        self.cfg({"lista_extra": [{"id": "X1", "regex": r"^G-F\d{2}-ABRIR [A-Z]{3}$", "exemplo": "G-F12-ABRIR ABC"}]})
        self.assertIsNone(self.classif("G-F12-ABRIR ABC"))
        self.assertIsNone(self.classif("G-F12-PLANO"))

    def test_exclusao_extra_vence_lista_extra(self):
        self.cfg({"lista_extra": [{"id": "X1", "regex": r"^G-F12-ABRIR-[A-Z]+$", "exemplo": "G-F12-ABRIR-AB"}],
                  "exclusoes_extra": [{"id": "Y1", "regex": "ABRIR-BLOQ", "cobre": "bloqueado"}]})
        self.assertIsNone(self.classif("G-F12-ABRIR-AB"))
        self.assertEqual(self.classif("G-F12-ABRIR-BLOQ"), "portao_excluido")

    def test_extra_nao_remove_exclusao_da_base(self):
        self.cfg({"lista_extra": [{"id": "X1", "regex": r"^G-F12-PUSH$", "exemplo": "G-F12-PUSH"}]})
        self.assertEqual(self.classif("G-F12-PUSH"), "portao_excluido")

    def test_regex_invalida_falha_fechada(self):
        self.cfg({"lista_extra": [{"id": "X1", "regex": "(", "exemplo": "x"}]})
        with self.assertRaises(ValueError):
            c.carregar_portoes(project_root=self.raiz)

    def test_id_repetido_falha(self):
        self.cfg({"lista_extra": [{"id": "L1", "regex": "^a$", "exemplo": "a"}]})
        with self.assertRaises(ValueError):
            c.carregar_portoes(project_root=self.raiz)

    def test_bloco_malformado_falha(self):
        self.cfg("texto")
        with self.assertRaises(ValueError):
            c.carregar_portoes(project_root=self.raiz)

    def test_emissor_nega_com_portoes_invalidos(self):
        self.cfg({"exclusoes_extra": [{"id": "Y1", "regex": "[", "cobre": "x"}]})
        r = em.emitir(self.raiz, "G-F12-PLANO", None, "ALT-20261203-001", agora=AGORA, env={})
        self.assertEqual(r, {"sinal": None, "motivo": "portoes_invalidos"})


if __name__ == "__main__":
    unittest.main()
