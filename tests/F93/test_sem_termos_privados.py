"""F93-T19: higiene. Nenhum termo privado nos arquivos versionados.

A lista de padroes (regex, uma por linha, `#` comenta) fica FORA do repo; o caminho vem de
DIDIO_PRIVATE_TERMS_FILE. Sem a variavel, o teste e pulado: o repo publico nunca contem a lista.
"""
import os
import re
import subprocess
import unittest
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
ARQ = os.environ.get("DIDIO_PRIVATE_TERMS_FILE")


@unittest.skipUnless(ARQ and Path(ARQ).is_file(), "DIDIO_PRIVATE_TERMS_FILE nao definido")
class SemTermosPrivados(unittest.TestCase):
    def test_arquivos_versionados_limpos(self):
        linhas = Path(ARQ).read_text(encoding="utf-8").splitlines()
        padroes = [re.compile(x.strip(), re.IGNORECASE) for x in linhas if x.strip() and not x.lstrip().startswith("#")]
        self.assertTrue(padroes, "lista de termos vazia")
        saida = subprocess.run(["git", "ls-files", "-z"], cwd=RAIZ, capture_output=True, check=True).stdout
        achados = []
        for nome in filter(None, saida.decode("utf-8").split("\0")):
            arq = RAIZ / nome
            if arq.resolve() == Path(__file__).resolve() or not arq.is_file():
                continue
            texto = arq.read_bytes().decode("utf-8", errors="replace")
            for n, linha in enumerate(texto.splitlines(), 1):
                if any(p.search(linha) for p in padroes):
                    achados.append(f"{nome}:{n}")  # so local, nunca o conteudo
        self.assertEqual(achados[:20], [], "termos privados em arquivos versionados")


if __name__ == "__main__":
    unittest.main()
