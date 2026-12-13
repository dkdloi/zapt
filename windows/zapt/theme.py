"""Tema visual do Zapt Windows inspirado no WinUI (Fluent Design).

É só apresentação: cores, fontes, cantos e espaçamentos parecidos com os apps
nativos do Windows 11. O comportamento da interface não muda.

As funções de paleta e de cor não importam tkinter (dá para testá-las no Linux);
as que mexem em widgets recebem o objeto pronto (root/style/janela).
"""

from __future__ import annotations

from dataclasses import dataclass
import re
import sys

DEFAULT_ACCENT = "#0078d4"
DEFAULT_ACCENT_DARK = "#60cdff"

BODY_FONTS = ("Segoe UI Variable Text", "Segoe UI")
DISPLAY_FONTS = ("Segoe UI Variable Display", "Segoe UI")
MONO_FONTS = ("Cascadia Mono", "Cascadia Code", "Consolas")
ICON_FONTS = ("Segoe Fluent Icons", "Segoe MDL2 Assets")

# Codepoints dos ícones do Segoe MDL2 Assets (o Fluent Icons mantém os mesmos).
GLYPHS = {
    "download": "\ue896",
    "convert": "\ue8ab",
    "queue": "\ue81c",
    "settings": "\ue713",
    "about": "\ue946",
}

_HEX_RE = re.compile(r"^#[0-9a-fA-F]{6}$")


@dataclass(frozen=True)
class Palette:
    dark: bool
    bg: str
    sidebar: str
    card: str
    border: str
    field: str
    text: str
    secondary: str
    disabled: str
    control: str
    control_border: str
    control_hover: str
    control_pressed: str
    nav_hover: str
    nav_selected: str
    trough: str
    accent: str
    accent_text: str
    accent_hover: str
    accent_pressed: str
    selection: str
    selection_text: str


@dataclass(frozen=True)
class Fonts:
    body: str
    display: str
    mono: str
    icon: str


@dataclass(frozen=True)
class Theme:
    palette: Palette
    fonts: Fonts


# ----------------------------------------------------------------------
# cores (sem tkinter)
# ----------------------------------------------------------------------
def parse_hex(value: str) -> tuple[int, int, int] | None:
    text = (value or "").strip()
    if not _HEX_RE.match(text):
        return None
    return int(text[1:3], 16), int(text[3:5], 16), int(text[5:7], 16)


def to_hex(rgb: tuple[float, float, float]) -> str:
    return "#%02x%02x%02x" % tuple(
        max(0, min(255, int(round(part)))) for part in rgb
    )


def blend(color: str, other: str, amount: float) -> str:
    """Mistura duas cores: 0 devolve `color`, 1 devolve `other`."""
    first, second = parse_hex(color), parse_hex(other)
    if not first or not second:
        return color
    amount = max(0.0, min(1.0, float(amount)))
    return to_hex(tuple(a + (b - a) * amount for a, b in zip(first, second)))


def brightness(color: str) -> float:
    """Brilho percebido (YIQ), de 0 a 1."""
    rgb = parse_hex(color)
    if not rgb:
        return 0.0
    red, green, blue = rgb
    return (0.299 * red + 0.587 * green + 0.114 * blue) / 255.0


def text_on(color: str) -> str:
    """Preto ou branco, o que fica legível em cima da cor informada."""
    return "#000000" if brightness(color) >= 0.55 else "#ffffff"


def palette_for(dark: bool = False, accent: str | None = None) -> Palette:
    if dark:
        tones = {
            "bg": "#202020",
            "sidebar": "#202020",
            "card": "#2b2b2b",
            "border": "#3d3d3d",
            "field": "#2d2d2d",
            "text": "#ffffff",
            "secondary": "#c8c8c8",
            "disabled": "#8a8a8a",
            "control": "#2d2d2d",
            "control_border": "#4a4a4a",
            "control_hover": "#333333",
            "control_pressed": "#272727",
            "nav_hover": "#292929",
            "nav_selected": "#333333",
            "trough": "#3a3a3a",
        }
        default = DEFAULT_ACCENT_DARK
    else:
        tones = {
            "bg": "#f3f3f3",
            "sidebar": "#f3f3f3",
            "card": "#ffffff",
            "border": "#e5e5e5",
            "field": "#ffffff",
            "text": "#1b1b1b",
            "secondary": "#5f5f5f",
            "disabled": "#9a9a9a",
            "control": "#fdfdfd",
            "control_border": "#d6d6d6",
            "control_hover": "#f5f5f5",
            "control_pressed": "#ebebeb",
            "nav_hover": "#eaeaea",
            "nav_selected": "#e0e0e0",
            "trough": "#e6e6e6",
        }
        default = DEFAULT_ACCENT
    parsed = parse_hex(accent or "")
    fill = to_hex(parsed) if parsed else default
    selected = blend(fill, tones["bg"], 0.62)
    return Palette(
        dark=dark,
        accent=fill,
        accent_text=text_on(fill),
        accent_hover=blend(fill, "#ffffff", 0.12),
        accent_pressed=blend(fill, "#000000", 0.14),
        selection=selected,
        selection_text=text_on(selected),
        **tones,
    )


# ----------------------------------------------------------------------
# fontes e ajustes do sistema (Windows)
# ----------------------------------------------------------------------
def fonts_for(families: set[str] | None = None) -> Fonts:
    available = families or set()

    def pick(names: tuple[str, ...]) -> str:
        for name in names:
            if name in available:
                return name
        return names[-1]

    icon = ""
    for name in ICON_FONTS:
        if name in available:
            icon = name
            break
    return Fonts(
        body=pick(BODY_FONTS),
        display=pick(DISPLAY_FONTS),
        mono=pick(MONO_FONTS),
        icon=icon,
    )


def _families(root) -> set[str]:
    if root is None:
        return set()
    try:
        import tkinter.font as tkfont

        return set(tkfont.families(root))
    except Exception:
        return set()


def system_dark() -> bool:
    """Segue o tema dos aplicativos do Windows; fora do Windows, claro."""
    if sys.platform != "win32":
        return False
    try:
        import winreg

        key_path = r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, key_path) as key:
            value, _ = winreg.QueryValueEx(key, "AppsUseLightTheme")
        return not int(value)
    except Exception:
        return False


def color_from_dword(value: int) -> str | None:
    """O AccentColor do registro vem em ABGR (0xAABBGGRR)."""
    try:
        number = int(value) & 0xFFFFFFFF
    except (TypeError, ValueError):
        return None
    if number == 0:  # AccentColor não definido no registro
        return None
    red, green, blue = number & 0xFF, (number >> 8) & 0xFF, (number >> 16) & 0xFF
    return to_hex((red, green, blue))


def system_accent() -> str | None:
    """Cor de destaque escolhida em Personalização > Cores, se houver."""
    if sys.platform != "win32":
        return None
    try:
        import winreg

        with winreg.OpenKey(
            winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\DWM"
        ) as key:
            value, _ = winreg.QueryValueEx(key, "AccentColor")
        return color_from_dword(value)
    except Exception:
        return None


def theme_for(root=None, dark: bool | None = None, accent: str | None = None) -> Theme:
    if dark is None:
        dark = system_dark()
    if accent is None:
        accent = system_accent()
    return Theme(palette_for(dark, accent), fonts_for(_families(root)))


def icon(name: str) -> str:
    return GLYPHS.get(name, "")


# ----------------------------------------------------------------------
# aplicação no Tkinter
# ----------------------------------------------------------------------
def _set(style, name: str, **options) -> None:
    # As opções variam com o tema/versão do Tk; as desconhecidas são ignoradas.
    for key, value in options.items():
        try:
            style.configure(name, **{key: value})
        except Exception:
            pass


def _map(style, name: str, **options) -> None:
    for key, value in options.items():
        try:
            style.map(name, **{key: value})
        except Exception:
            pass


def apply(root, style, theme: Theme) -> None:
    """Configura o ttk com a paleta e as fontes do tema (tema `clam`, plano)."""
    p, f = theme.palette, theme.fonts
    try:
        style.theme_use("clam")
    except Exception:
        pass
    # A lista suspensa do Combobox é um Listbox do Tk clássico e não segue o
    # ttk; sem isso ela fica branca no tema escuro.
    for pattern, value in (
        ("*TCombobox*Listbox.background", p.card),
        ("*TCombobox*Listbox.foreground", p.text),
        ("*TCombobox*Listbox.selectBackground", p.selection),
        ("*TCombobox*Listbox.selectForeground", p.selection_text),
        ("*TCombobox*Listbox.font", (f.body, 10)),
    ):
        try:
            root.option_add(pattern, value)
        except Exception:
            pass

    body = (f.body, 10)
    body_bold = (f.body, 10, "bold")
    small = (f.body, 9)
    display = (f.display, 21, "bold")
    brand = (f.display, 15, "bold")
    icon_font = (f.icon, 12) if f.icon else (f.body, 10)

    _set(
        style,
        ".",
        background=p.bg,
        foreground=p.text,
        fieldbackground=p.field,
        bordercolor=p.border,
        focuscolor=p.accent,
        troughcolor=p.trough,
        font=body,
    )

    # fundos
    _set(style, "TFrame", background=p.bg)
    _set(style, "Card.TFrame", background=p.card)
    _set(style, "Sidebar.TFrame", background=p.sidebar)

    # textos
    _set(style, "TLabel", background=p.bg, foreground=p.text, font=body)
    _set(style, "Card.TLabel", background=p.card, foreground=p.text, font=body)
    _set(style, "Hint.TLabel", background=p.bg, foreground=p.secondary, font=small)
    _set(
        style,
        "CardHint.TLabel",
        background=p.card,
        foreground=p.secondary,
        font=small,
    )
    _set(style, "Status.TLabel", background=p.bg, foreground=p.secondary, font=small)
    _set(style, "Title.TLabel", background=p.bg, foreground=p.text, font=display)
    _set(style, "CardTitle.TLabel", background=p.card, foreground=p.text, font=body_bold)
    _set(style, "Brand.TLabel", background=p.sidebar, foreground=p.text, font=brand)
    _set(
        style,
        "BrandHint.TLabel",
        background=p.sidebar,
        foreground=p.secondary,
        font=small,
    )
    _set(
        style,
        "Nav.TLabel",
        background=p.sidebar,
        foreground=p.text,
        font=body,
    )
    _set(
        style,
        "NavIcon.TLabel",
        background=p.sidebar,
        foreground=p.secondary,
        font=icon_font,
    )

    # botões
    _set(
        style,
        "Accent.TButton",
        background=p.accent,
        foreground=p.accent_text,
        bordercolor=p.accent,
        lightcolor=p.accent,
        darkcolor=p.accent,
        focuscolor=p.accent_text,
        relief="flat",
        padding=(16, 7),
        font=body,
    )
    _map(
        style,
        "Accent.TButton",
        background=[
            ("disabled", p.control),
            ("pressed", p.accent_pressed),
            ("active", p.accent_hover),
        ],
        foreground=[("disabled", p.disabled)],
        bordercolor=[("disabled", p.control_border)],
        lightcolor=[("disabled", p.control)],
        darkcolor=[("disabled", p.control)],
    )
    for name in ("TButton", "Secondary.TButton"):
        _set(
            style,
            name,
            background=p.control,
            foreground=p.text,
            bordercolor=p.control_border,
            lightcolor=p.control,
            darkcolor=p.control,
            focuscolor=p.accent,
            relief="flat",
            padding=(12, 7),
            font=body,
        )
        _map(
            style,
            name,
            background=[
                ("disabled", p.bg),
                ("pressed", p.control_pressed),
                ("active", p.control_hover),
            ],
            foreground=[("disabled", p.disabled)],
            bordercolor=[("disabled", p.border)],
            lightcolor=[("disabled", p.bg)],
            darkcolor=[("disabled", p.bg)],
        )

    # campos
    for name in ("TEntry", "Field.TEntry"):
        _set(
            style,
            name,
            fieldbackground=p.field,
            foreground=p.text,
            background=p.field,
            bordercolor=p.control_border,
            lightcolor=p.field,
            darkcolor=p.field,
            insertcolor=p.text,
            padding=(8, 6),
        )
        _map(
            style,
            name,
            fieldbackground=[("disabled", p.bg)],
            foreground=[("disabled", p.disabled)],
        )
    for name in ("TCombobox", "Field.TCombobox"):
        _set(
            style,
            name,
            fieldbackground=p.field,
            foreground=p.text,
            background=p.control,
            arrowcolor=p.text,
            bordercolor=p.control_border,
            lightcolor=p.field,
            darkcolor=p.field,
            padding=(8, 4),
        )
        _map(
            style,
            name,
            fieldbackground=[("readonly", p.field), ("disabled", p.bg)],
            foreground=[("readonly", p.text), ("disabled", p.disabled)],
            selectbackground=[("readonly", p.field)],
            selectforeground=[("readonly", p.text)],
            background=[("active", p.control_hover)],
        )

    # marcações
    for name, bg in (
        ("TCheckbutton", p.bg),
        ("TRadiobutton", p.bg),
        ("Card.TCheckbutton", p.card),
        ("Card.TRadiobutton", p.card),
    ):
        _set(
            style,
            name,
            background=bg,
            foreground=p.text,
            focuscolor=p.accent,
            font=body,
            indicatorbackground=p.field,
            indicatorforeground=p.text,
            indicatormargin=(0, 0, 8, 0),
        )
        _map(
            style,
            name,
            background=[("active", bg)],
            foreground=[("disabled", p.disabled)],
            indicatorbackground=[("disabled", p.bg)],
        )

    # progresso, lista e rolagem
    _set(
        style,
        "Accent.Horizontal.TProgressbar",
        background=p.accent,
        troughcolor=p.trough,
        bordercolor=p.trough,
        lightcolor=p.accent,
        darkcolor=p.accent,
        thickness=6,
    )
    _set(
        style,
        "Treeview",
        background=p.card,
        fieldbackground=p.card,
        foreground=p.text,
        bordercolor=p.border,
        borderwidth=0,
        relief="flat",
        rowheight=30,
        font=body,
    )
    _map(
        style,
        "Treeview",
        background=[("selected", p.selection)],
        foreground=[("selected", p.selection_text)],
    )
    _set(
        style,
        "Treeview.Heading",
        background=p.card,
        foreground=p.secondary,
        bordercolor=p.border,
        borderwidth=0,
        relief="flat",
        padding=(8, 6),
        font=body_bold,
    )
    _map(
        style,
        "Treeview.Heading",
        background=[("active", p.control_hover)],
    )
    for name, trough in (
        ("Vertical.TScrollbar", p.bg),
        ("Card.Vertical.TScrollbar", p.card),
    ):
        _set(
            style,
            name,
            background=p.control,
            troughcolor=trough,
            bordercolor=trough,
            lightcolor=p.control,
            darkcolor=p.control,
            arrowcolor=p.secondary,
            relief="flat",
            borderwidth=0,
            arrowsize=13,
        )
        _map(
            style,
            name,
            background=[("active", p.control_hover), ("pressed", p.control_pressed)],
        )


def decorate(window, theme: Theme) -> None:
    """Cantos arredondados (Win11) e barra de título escura, quando der."""
    if sys.platform != "win32":
        return
    try:
        import ctypes

        window.update_idletasks()
        hwnd = ctypes.windll.user32.GetParent(window.winfo_id())
        if not hwnd:
            return
        if theme.palette.dark:
            enabled = ctypes.c_int(1)
            # 20 no Windows 10 2004+ e 11; 19 nas compilações 1809-1909.
            if not ctypes.windll.dwmapi.DwmSetWindowAttribute(
                hwnd, 20, ctypes.byref(enabled), ctypes.sizeof(enabled)
            ):
                ctypes.windll.dwmapi.DwmSetWindowAttribute(
                    hwnd, 19, ctypes.byref(enabled), ctypes.sizeof(enabled)
                )
        # DWMWA_WINDOW_CORNER_PREFERENCE: 2 = arredondado (só Windows 11).
        rounded = ctypes.c_int(2)
        ctypes.windll.dwmapi.DwmSetWindowAttribute(
            hwnd, 33, ctypes.byref(rounded), ctypes.sizeof(rounded)
        )
    except Exception:
        pass
