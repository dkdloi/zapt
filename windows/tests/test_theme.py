from __future__ import annotations

import unittest

from zapt import theme


class ColorTest(unittest.TestCase):
    def test_parse_hex(self) -> None:
        self.assertEqual(theme.parse_hex("#0078d4"), (0, 120, 212))
        self.assertEqual(theme.parse_hex("  #FFFFFF "), (255, 255, 255))
        for bad in ("", "0078d4", "#fff", "#gggggg", None):
            self.assertIsNone(theme.parse_hex(bad))

    def test_to_hex_limita_os_canais(self) -> None:
        self.assertEqual(theme.to_hex((0, 120, 212)), "#0078d4")
        self.assertEqual(theme.to_hex((-10, 300, 12.6)), "#00ff0d")

    def test_blend(self) -> None:
        self.assertEqual(theme.blend("#000000", "#ffffff", 0), "#000000")
        self.assertEqual(theme.blend("#000000", "#ffffff", 1), "#ffffff")
        self.assertEqual(theme.blend("#000000", "#ffffff", 0.5), "#808080")
        # cor inválida volta como veio, sem quebrar
        self.assertEqual(theme.blend("roxo", "#ffffff", 0.5), "roxo")

    def test_text_on_usa_brilho_percebido(self) -> None:
        self.assertEqual(theme.text_on("#ffffff"), "#000000")
        self.assertEqual(theme.text_on("#0078d4"), "#ffffff")
        self.assertEqual(theme.text_on("#ffb900"), "#000000")  # amarelo
        self.assertEqual(theme.text_on("#c42b1c"), "#ffffff")  # vermelho
        self.assertEqual(theme.text_on("#60cdff"), "#000000")

    def test_color_from_dword_converte_abgr(self) -> None:
        # 0xAABBGGRR: alfa FF, azul D4, verde 78, vermelho 00
        self.assertEqual(theme.color_from_dword(0xFFD47800), "#0078d4")
        self.assertEqual(theme.color_from_dword(0xFF0000FF), "#ff0000")
        self.assertEqual(theme.color_from_dword(0xFF000000), "#000000")
        self.assertIsNone(theme.color_from_dword(0))
        self.assertIsNone(theme.color_from_dword("nao e numero"))


class PaletteTest(unittest.TestCase):
    def test_claro_e_escuro(self) -> None:
        light = theme.palette_for(False)
        dark = theme.palette_for(True)
        self.assertFalse(light.dark)
        self.assertTrue(dark.dark)
        self.assertEqual(light.accent, theme.DEFAULT_ACCENT)
        self.assertEqual(dark.accent, theme.DEFAULT_ACCENT_DARK)
        self.assertEqual(light.accent_text, "#ffffff")
        self.assertEqual(dark.accent_text, "#000000")
        self.assertNotEqual(light.bg, dark.bg)
        self.assertNotEqual(light.card, dark.card)

    def test_accent_do_sistema_e_normalizado(self) -> None:
        pal = theme.palette_for(False, "#FF8000")
        self.assertEqual(pal.accent, "#ff8000")
        self.assertEqual(pal.accent_text, "#000000")
        pal2 = theme.palette_for(False, "invalida")
        self.assertEqual(pal2.accent, theme.DEFAULT_ACCENT)

    def test_cores_derivadas_sao_hex_validas(self) -> None:
        for dark in (False, True):
            pal = theme.palette_for(dark, "#0078d4")
            for name in (
                "bg", "sidebar", "card", "border", "field", "text", "secondary",
                "disabled", "control", "control_border", "control_hover",
                "control_pressed", "nav_hover", "nav_selected", "trough",
                "accent", "accent_text", "accent_hover", "accent_pressed",
                "selection", "selection_text",
            ):
                value = getattr(pal, name)
                self.assertIsNotNone(theme.parse_hex(value), f"{name}={value}")

    def test_selecao_fica_visivel_nos_dois_temas(self) -> None:
        for dark in (False, True):
            pal = theme.palette_for(dark)
            self.assertNotEqual(pal.selection, pal.bg)
            self.assertNotEqual(pal.selection, pal.card)


class FontsTest(unittest.TestCase):
    FAMILIES = {
        "Segoe UI",
        "Segoe UI Variable Text",
        "Segoe UI Variable Display",
        "Cascadia Mono",
        "Segoe Fluent Icons",
    }

    def test_escolhe_as_fontes_do_windows_11(self) -> None:
        fonts = theme.fonts_for(self.FAMILIES)
        self.assertEqual(fonts.body, "Segoe UI Variable Text")
        self.assertEqual(fonts.display, "Segoe UI Variable Display")
        self.assertEqual(fonts.mono, "Cascadia Mono")
        self.assertEqual(fonts.icon, "Segoe Fluent Icons")

    def test_sem_as_fontes_novas_usa_as_antigas(self) -> None:
        fonts = theme.fonts_for({"Segoe UI", "Consolas", "Segoe MDL2 Assets"})
        self.assertEqual(fonts.body, "Segoe UI")
        self.assertEqual(fonts.display, "Segoe UI")
        self.assertEqual(fonts.mono, "Consolas")
        self.assertEqual(fonts.icon, "Segoe MDL2 Assets")

    def test_sem_lista_de_fontes(self) -> None:
        fonts = theme.fonts_for(None)
        self.assertEqual(fonts.body, "Segoe UI")
        self.assertEqual(fonts.mono, "Consolas")
        self.assertEqual(fonts.icon, "")

    def test_icones(self) -> None:
        self.assertEqual(theme.icon("download"), "\ue896")
        self.assertEqual(theme.icon("settings"), "\ue713")
        self.assertEqual(theme.icon("nao existe"), "")


class ThemeForTest(unittest.TestCase):
    def test_linux_sem_tkinter_nao_quebra(self) -> None:
        # Fora do Windows e sem root, assume claro e fontes padrão.
        th = theme.theme_for()
        self.assertFalse(th.palette.dark)
        self.assertEqual(th.fonts.body, "Segoe UI")

    def test_forca_tema_escuro(self) -> None:
        th = theme.theme_for(None, dark=True, accent="#0078d4")
        self.assertTrue(th.palette.dark)
        self.assertEqual(th.palette.accent, "#0078d4")


if __name__ == "__main__":
    unittest.main()
