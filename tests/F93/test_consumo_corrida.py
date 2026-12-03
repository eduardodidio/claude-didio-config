"""F93-T11: corrida entre 2 processos (spawn) consumindo o mesmo sinal, 20 rodadas."""
import json
import multiprocessing as mp
import os
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

RODADAS = 20
HEX = "cd" * 32


def _worker(root, ids, chave_arq, barreira, fila):
    os.environ["DIDIO_SINAIS_CHAVE_ARQUIVO"] = chave_arq
    import didio_sinais_consumo as cs
    for i, sid in enumerate(ids):
        barreira.wait(30)
        cod, _ = cs.consumir(root, sid, "w", True)
        fila.put((i, cod))


def _iso(dt):
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


class Corrida(unittest.TestCase):
    def test_exatamente_um_vence_por_rodada(self):
        import didio_sinais_consumo as cs
        from didio_sinais_contrato import assinar
        from tests.F93.test_consumo import fazer
        agora = datetime.now(timezone.utc)
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as kd:
            chave = Path(kd) / "chave"
            chave.write_text(HEX, encoding="ascii")
            d = cs._dirs(root)
            d["base"].mkdir(parents=True)
            ids = []
            for n in range(1, RODADAS + 1):
                s = fazer(n, ts=_iso(agora), expira=_iso(agora + timedelta(hours=8)))
                s["assinatura"] = assinar(s, bytes.fromhex(HEX))
                (d["base"] / f"{s['id']}.json").write_text(json.dumps(s), encoding="utf-8")
                ids.append(s["id"])
            ctx = mp.get_context("spawn")
            barreira, fila = ctx.Barrier(2), ctx.Queue()
            ps = [ctx.Process(target=_worker, args=(root, ids, str(chave), barreira, fila)) for _ in range(2)]
            for p in ps:
                p.start()
            res = {}
            for _ in range(RODADAS * 2):
                i, cod = fila.get(timeout=60)
                res.setdefault(i, []).append(cod)
            for p in ps:
                p.join(30)
            for i in range(RODADAS):
                self.assertEqual(sorted(res[i]), ["ja_consumido", "ok"], f"rodada {i}: {res[i]}")
            self.assertFalse(d["recusados"].exists())


if __name__ == "__main__":
    unittest.main()
