"""Testes do ícone embutido das janelas do Zapt (sem precisar de tkinter)."""

import base64
import struct
import sys
import unittest
from pathlib import Path
from unittest import mock

from zapt import icon


class TestIcon(unittest.TestCase):
    def test_png_valido(self):
        data = icon.png_bytes()
        self.assertTrue(data.startswith(b"\x89PNG\r\n\x1a\n"))

    def test_tamanho_256x256_rgba(self):
        data = icon.png_bytes()
        largura, altura = struct.unpack(">II", data[16:24])
        self.assertEqual((largura, altura), (256, 256))
        self.assertEqual(data[25], 6)  # tipo de cor 6 = RGBA

    def test_igual_ao_png_do_linux(self):
        origem = Path(__file__).resolve().parents[2] / "src" / "zapt.png"
        self.assertEqual(icon.png_bytes(), origem.read_bytes())

    def test_ignora_quebras_de_linha(self):
        self.assertEqual(
            icon.png_bytes(),
            base64.b64decode("".join(icon.PNG_BASE64.split())),
        )

    def test_apply_to_define_icone_padrao_das_janelas(self):
        visto = {}

        class FakePhoto:
            def __init__(self, master=None, data=None):
                visto["master"] = master
                visto["data"] = data

        class FakeTk:
            PhotoImage = FakePhoto

        class Janela:
            def __init__(self):
                self.chamada = None

            def iconphoto(self, *args):
                self.chamada = args

        janela = Janela()
        with mock.patch.dict(sys.modules, {"tkinter": FakeTk}):
            retorno = icon.apply_to(janela)

        self.assertIsInstance(retorno, FakePhoto)
        self.assertIs(visto["master"], janela)
        self.assertEqual(base64.b64decode("".join(visto["data"].split())), icon.png_bytes())
        self.assertEqual(janela.chamada, (True, retorno))

        janela2 = Janela()
        with mock.patch.dict(sys.modules, {"tkinter": FakeTk}):
            retorno2 = icon.apply_to(janela2, default=False)
        self.assertEqual(janela2.chamada, (False, retorno2))


if __name__ == "__main__":
    unittest.main()
