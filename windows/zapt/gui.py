"""Interface gráfica do Zapt Windows (Tkinter).

A GUI nunca chama yt-dlp/ffmpeg na thread principal: cada trabalho roda numa
thread e manda eventos por uma fila, que o Tkinter consome com after().
"""

from __future__ import annotations

import os
import queue as thread_queue
import threading
import traceback
import webbrowser
from pathlib import Path
import tkinter as tk
from tkinter import filedialog, messagebox, ttk

from . import cli, convert, icon, history, prefs, queue as fila, tools, updates, ytdlp
from . import theme as ui
from .version import VERSION

GITHUB = "https://github.com/dkdloi/zapt"


class _ToolsWindow(tk.Toplevel):
    """Janela de progresso do primeiro download das ferramentas."""

    def __init__(self, master: "ZaptApp") -> None:
        super().__init__(master)
        self.theme = master.ui
        pal = self.theme.palette
        self.configure(bg=pal.bg)
        self.title("Zapt — preparando as ferramentas")
        try:
            self._icon = icon.apply_to(self, default=False)
        except Exception:
            self._icon = None
        self.geometry("520x232")
        self.resizable(False, False)
        self.transient(master)
        try:
            self.grab_set()
        except tk.TclError:
            pass
        card = tk.Frame(
            self, bg=pal.card, highlightbackground=pal.border, highlightthickness=1
        )
        card.pack(fill="both", expand=True, padx=18, pady=18)
        body = tk.Frame(card, bg=pal.card)
        body.pack(fill="both", expand=True, padx=16, pady=14)
        tk.Label(
            body,
            text="Preparando as ferramentas",
            bg=pal.card,
            fg=pal.text,
            font=(self.theme.fonts.display, 14, "bold"),
        ).pack(anchor="w")
        tk.Label(
            body,
            text=(
                "Baixando o yt-dlp e o ffmpeg do GitHub.\n"
                "Isso só acontece na primeira execução (ou ao atualizar)."
            ),
            justify="left",
            bg=pal.card,
            fg=pal.secondary,
            font=(self.theme.fonts.body, 9),
        ).pack(anchor="w", pady=(6, 12))
        self.label = tk.StringVar(value="Começando…")
        tk.Label(
            body,
            textvariable=self.label,
            bg=pal.card,
            fg=pal.secondary,
            font=(self.theme.fonts.mono, 9),
        ).pack(anchor="w", pady=(0, 6))
        self.bar = ttk.Progressbar(
            body, maximum=100, style="Accent.Horizontal.TProgressbar"
        )
        self.bar.pack(fill="x")
        self.protocol("WM_DELETE_WINDOW", lambda: None)
        self.after(80, lambda: ui.decorate(self, self.theme))

    def update_progress(self, done: int, total: int | None) -> None:
        if total:
            self.bar["value"] = int(done * 100 / total)
            self.label.set(
                f"{done // 1048576} MB de {total // 1048576} MB "
                f"({int(done * 100 / total)}%)"
            )
        else:
            self.label.set(f"{done // 1048576} MB")


class ZaptApp(tk.Tk):
    def __init__(self) -> None:
        super().__init__()
        choice = str(prefs.get("theme", "sistema") or "sistema")
        dark = None if choice not in ("claro", "escuro") else choice == "escuro"
        self.ui = ui.theme_for(self, dark=dark)
        self.pal = self.ui.palette
        self.fonts = self.ui.fonts
        self._theme_choice = choice
        self.title(f"Zapt {VERSION}")
        try:
            self._icon = icon.apply_to(self)
        except Exception:
            self._icon = None
        try:
            screen = int(self.winfo_screenheight())
        except Exception:
            screen = 900
        height = min(740, max(620, screen - 150))
        self.geometry(f"980x{height}")
        self.minsize(880, 620)
        self.events: thread_queue.Queue = thread_queue.Queue()
        self.busy = False
        self._tools_window: _ToolsWindow | None = None
        self._pending_updates: list[tuple[str, object]] = []
        self._current = ""
        self.pages: dict[str, tk.Frame] = {}
        self._nav: dict[str, dict] = {}
        self._build()
        self.after(100, self._poll)
        self.after(400, self._startup)
        self.after(80, lambda: ui.decorate(self, self.ui))
        self.protocol("WM_DELETE_WINDOW", self._on_close)

    # ------------------------------------------------------------------
    # construção da janela
    # ------------------------------------------------------------------
    def _build(self) -> None:
        style = ttk.Style(self)
        ui.apply(self, style, self.ui)
        self.configure(bg=self.pal.bg)

        shell = tk.Frame(self, bg=self.pal.bg)
        shell.pack(fill="both", expand=True)

        sidebar = tk.Frame(shell, bg=self.pal.sidebar, width=216)
        sidebar.pack(side="left", fill="y")
        sidebar.pack_propagate(False)
        tk.Frame(shell, width=1, bg=self.pal.border).pack(side="left", fill="y")

        area = tk.Frame(shell, bg=self.pal.bg)
        area.pack(side="left", fill="both", expand=True)
        self._status_bar(area)

        self.page_area = tk.Frame(area, bg=self.pal.bg)
        self.page_area.pack(fill="both", expand=True)
        self.page_area.rowconfigure(0, weight=1)
        self.page_area.columnconfigure(0, weight=1)

        self._brand(sidebar)
        nav = tk.Frame(sidebar, bg=self.pal.sidebar)
        nav.pack(fill="x")
        for key, label, glyph in (
            ("download", "Baixar", "download"),
            ("convert", "Converter", "convert"),
            ("queue", "Fila", "queue"),
            ("prefs", "Preferências", "settings"),
            ("about", "Sobre", "about"),
        ):
            self._nav_item(nav, key, label, glyph)

        self._page_download()
        self._page_convert()
        self._page_queue()
        self._page_prefs()
        self._page_about()
        self._show_page("download")

    def _brand(self, sidebar: tk.Frame) -> None:
        brand = tk.Frame(sidebar, bg=self.pal.sidebar)
        brand.pack(fill="x", padx=18, pady=(20, 14))
        tk.Label(
            brand,
            text="Z",
            bg=self.pal.accent,
            fg=self.pal.accent_text,
            font=(self.fonts.display, 12, "bold"),
            padx=10,
            pady=4,
        ).pack(side="left")
        name = tk.Frame(brand, bg=self.pal.sidebar)
        name.pack(side="left", padx=(10, 0))
        tk.Label(
            name,
            text="Zapt",
            bg=self.pal.sidebar,
            fg=self.pal.text,
            font=(self.fonts.display, 15, "bold"),
        ).pack(anchor="w")
        tk.Label(
            name,
            text=f"v{VERSION}",
            bg=self.pal.sidebar,
            fg=self.pal.secondary,
            font=(self.fonts.body, 9),
        ).pack(anchor="w")

    def _status_bar(self, parent: tk.Frame) -> None:
        self.status = tk.StringVar(value="Pronto.")
        ttk.Label(parent, textvariable=self.status, style="Status.TLabel").pack(
            side="bottom", anchor="w", padx=26, pady=(8, 12)
        )
        tk.Frame(parent, height=1, bg=self.pal.border).pack(side="bottom", fill="x")

    def _nav_item(self, parent: tk.Frame, key: str, label: str, glyph: str) -> None:
        p = self.pal
        item = tk.Frame(parent, bg=p.sidebar, cursor="hand2")
        item.pack(fill="x", padx=8, pady=1)
        bar = tk.Frame(item, width=3, bg=p.sidebar)
        bar.pack(side="left", fill="y", padx=(0, 8))
        inner = tk.Frame(item, bg=p.sidebar)
        inner.pack(side="left", fill="x", expand=True, pady=7)
        parts: list[tk.Widget] = [item, bar, inner]
        icon_label = None
        if self.fonts.icon and ui.icon(glyph):
            icon_label = tk.Label(
                inner,
                text=ui.icon(glyph),
                bg=p.sidebar,
                fg=p.secondary,
                font=(self.fonts.icon, 12),
            )
            icon_label.pack(side="left", padx=(0, 10))
            parts.append(icon_label)
        text_label = tk.Label(
            inner,
            text=label,
            bg=p.sidebar,
            fg=p.text,
            font=(self.fonts.body, 10),
            anchor="w",
        )
        text_label.pack(side="left")
        parts.append(text_label)
        self._nav[key] = {
            "item": item,
            "bar": bar,
            "parts": parts,
            "icon": icon_label,
            "label": text_label,
        }
        for part in parts:
            part.bind("<Button-1>", lambda _event, k=key: self._show_page(k))
            part.bind("<Enter>", lambda _event, k=key: self._nav_hover(k, True))
            part.bind("<Leave>", lambda _event, k=key: self._nav_leave(k))

    def _nav_paint(self, key: str, hover: bool = False) -> None:
        info = self._nav.get(key)
        if not info:
            return
        p = self.pal
        selected = key == self._current
        bg = p.nav_selected if selected else (p.nav_hover if hover else p.sidebar)
        for part in info["parts"]:
            if part is not info["bar"]:
                part.configure(bg=bg)
        info["bar"].configure(bg=p.accent if selected else bg)
        if info["icon"] is not None:
            info["icon"].configure(fg=p.accent if selected else p.secondary)
        info["label"].configure(fg=p.text)

    def _nav_hover(self, key: str, inside: bool) -> None:
        if key != self._current:
            self._nav_paint(key, hover=inside)

    def _nav_leave(self, key: str) -> None:
        self.after(20, lambda: self._nav_unhover(key))

    def _nav_unhover(self, key: str) -> None:
        if key == self._current:
            return
        info = self._nav.get(key)
        if not info or not info["item"].winfo_exists():
            return
        item = info["item"]
        px, py = self.winfo_pointerxy()
        x1, y1 = item.winfo_rootx(), item.winfo_rooty()
        if x1 <= px < x1 + item.winfo_width() and y1 <= py < y1 + item.winfo_height():
            return
        self._nav_paint(key, hover=False)

    def _show_page(self, key: str) -> None:
        page = self.pages.get(key)
        if page is None:
            return
        self._current = key
        page.tkraise()
        for name in self.pages:
            self._nav_paint(name)

    def _page(self, key: str) -> tk.Frame:
        frame = tk.Frame(self.page_area, bg=self.pal.bg)
        frame.grid(row=0, column=0, sticky="nsew")
        self.pages[key] = frame
        return frame

    def _header(self, page: tk.Frame, title: str, subtitle: str) -> None:
        box = tk.Frame(page, bg=self.pal.bg)
        box.pack(fill="x", padx=26, pady=(20, 12))
        tk.Label(
            box,
            text=title,
            bg=self.pal.bg,
            fg=self.pal.text,
            font=(self.fonts.display, 21, "bold"),
        ).pack(anchor="w")
        tk.Label(
            box,
            text=subtitle,
            bg=self.pal.bg,
            fg=self.pal.secondary,
            font=(self.fonts.body, 10),
        ).pack(anchor="w", pady=(2, 0))

    def _card(
        self, page: tk.Misc, title: str | None = None, expand: bool = False
    ) -> tk.Frame:
        card = tk.Frame(
            page,
            bg=self.pal.card,
            highlightbackground=self.pal.border,
            highlightthickness=1,
        )
        card.pack(
            fill="both" if expand else "x",
            expand=expand,
            padx=26,
            pady=(0, 10),
        )
        inner = tk.Frame(card, bg=self.pal.card)
        inner.pack(fill="both", expand=True, padx=16, pady=13)
        if title:
            tk.Label(
                inner,
                text=title,
                bg=self.pal.card,
                fg=self.pal.text,
                font=(self.fonts.body, 10, "bold"),
            ).pack(anchor="w", pady=(0, 8))
        return inner

    def _card_label(self, parent: tk.Misc, text: str) -> tk.Label:
        return tk.Label(
            parent,
            text=text,
            bg=self.pal.card,
            fg=self.pal.secondary,
            font=(self.fonts.body, 9),
        )

    def _text_field(self, parent: tk.Misc, height: int, mono: bool = False):
        holder = tk.Frame(parent, bg=self.pal.card)
        font = (self.fonts.mono, 9) if mono else (self.fonts.body, 10)
        box = tk.Text(
            holder,
            height=height,
            wrap="none",
            bg=self.pal.field,
            fg=self.pal.text,
            insertbackground=self.pal.text,
            selectbackground=self.pal.selection,
            selectforeground=self.pal.selection_text,
            relief="flat",
            bd=0,
            highlightthickness=1,
            highlightbackground=self.pal.border,
            highlightcolor=self.pal.accent,
            padx=9,
            pady=7,
            font=font,
        )
        bar = ttk.Scrollbar(
            holder,
            orient="vertical",
            command=box.yview,
            style="Card.Vertical.TScrollbar",
        )
        box.configure(yscrollcommand=bar.set)
        box.pack(side="left", fill="both", expand=True)
        bar.pack(side="right", fill="y", padx=(6, 0))
        return holder, box

    def _log_box(self, parent: tk.Misc, height: int) -> tk.Text:
        holder, box = self._text_field(parent, height, mono=True)
        box.configure(state="disabled")
        holder.pack(fill="both", expand=True)
        return box

    def _page_download(self) -> None:
        page = self._page("download")
        self._header(page, "Baixar", "Cole os links, escolha o formato e a qualidade.")

        links_card = self._card(page, "Links (um por linha)")
        holder, self.links = self._text_field(links_card, 4)
        holder.pack(fill="both", expand=True)

        opts = self._card(page, "Opções")
        row = tk.Frame(opts, bg=self.pal.card)
        row.pack(fill="x")
        self.kind = tk.StringVar(value="musica")
        ttk.Radiobutton(
            row,
            text="Música (MP3)",
            value="musica",
            variable=self.kind,
            command=self._update_qualities,
            style="Card.TRadiobutton",
        ).pack(side="left", padx=(0, 14))
        ttk.Radiobutton(
            row,
            text="Vídeo (MP4)",
            value="video",
            variable=self.kind,
            command=self._update_qualities,
            style="Card.TRadiobutton",
        ).pack(side="left")
        self._card_label(row, "Qualidade").pack(side="left", padx=(24, 6))
        self.quality = ttk.Combobox(
            row, state="readonly", width=12, style="Field.TCombobox"
        )
        self.quality.pack(side="left")

        row2 = tk.Frame(opts, bg=self.pal.card)
        row2.pack(fill="x", pady=(10, 0))
        self.playlist = tk.BooleanVar(value=False)
        ttk.Checkbutton(
            row2,
            text="Playlist inteira",
            variable=self.playlist,
            style="Card.TCheckbutton",
        ).pack(side="left", padx=(0, 14))
        self.subtitles = tk.BooleanVar(value=False)
        ttk.Checkbutton(
            row2,
            text="Legendas do autor",
            variable=self.subtitles,
            style="Card.TCheckbutton",
        ).pack(side="left", padx=(0, 14))
        self.queue_it = tk.BooleanVar(value=False)
        ttk.Checkbutton(
            row2,
            text="Só adicionar à fila",
            variable=self.queue_it,
            style="Card.TCheckbutton",
        ).pack(side="left")

        dest_row = tk.Frame(opts, bg=self.pal.card)
        dest_row.pack(fill="x", pady=(10, 0))
        self._card_label(dest_row, "Pasta").pack(side="left", padx=(0, 6))
        self.dest = tk.StringVar()
        ttk.Entry(dest_row, textvariable=self.dest, style="Field.TEntry").pack(
            side="left", fill="x", expand=True
        )
        ttk.Button(
            dest_row,
            text="Escolher…",
            command=self._choose_dest,
            style="Secondary.TButton",
        ).pack(side="left", padx=(8, 0))
        ttk.Button(
            dest_row,
            text="Abrir pasta",
            command=self._open_dest,
            style="Secondary.TButton",
        ).pack(side="left", padx=(6, 0))

        actions = tk.Frame(opts, bg=self.pal.card)
        actions.pack(fill="x", pady=(12, 0))
        self.download_btn = ttk.Button(
            actions, text="Baixar", command=self._on_download, style="Accent.TButton"
        )
        self.download_btn.pack(side="right")

        log_card = self._card(page, "Progresso", expand=True)
        self.dl_progress = ttk.Progressbar(
            log_card, maximum=100, style="Accent.Horizontal.TProgressbar"
        )
        self.dl_progress.pack(fill="x", pady=(0, 10))
        self.dl_log = self._log_box(log_card, 4)

        self._update_qualities()
        self.dest.set(str(prefs.output_dir("musica")))

    def _page_convert(self) -> None:
        page = self._page("convert")
        self._header(
            page,
            "Converter",
            "Ajuste o formato para Discord, WhatsApp ou redes sociais.",
        )

        source = self._card(page, "Arquivo ou pasta")
        row = tk.Frame(source, bg=self.pal.card)
        row.pack(fill="x")
        self.conv_source = tk.StringVar()
        ttk.Entry(row, textvariable=self.conv_source, style="Field.TEntry").pack(
            side="left", fill="x", expand=True
        )
        ttk.Button(
            row,
            text="Arquivo…",
            command=self._choose_file,
            style="Secondary.TButton",
        ).pack(side="left", padx=(8, 0))
        ttk.Button(
            row,
            text="Pasta…",
            command=self._choose_folder,
            style="Secondary.TButton",
        ).pack(side="left", padx=(6, 0))

        opts = self._card(page, "Opções de conversão")
        line = tk.Frame(opts, bg=self.pal.card)
        line.pack(fill="x")
        self._card_label(line, "Preset").pack(side="left", padx=(0, 6))
        self.preset = ttk.Combobox(
            line, state="readonly", width=30, style="Field.TCombobox"
        )
        self.preset["values"] = [label for _, label in convert.preset_labels()]
        self.preset.current(0)
        self.preset.pack(side="left")
        self.normalize = tk.BooleanVar(value=bool(prefs.get("normalize", False)))
        ttk.Checkbutton(
            line,
            text="Normalizar volume",
            variable=self.normalize,
            style="Card.TCheckbutton",
        ).pack(side="left", padx=(18, 0))
        self.cut_silence = tk.BooleanVar(value=bool(prefs.get("cut_silence", False)))
        ttk.Checkbutton(
            line,
            text="Cortar silêncio",
            variable=self.cut_silence,
            style="Card.TCheckbutton",
        ).pack(side="left", padx=(14, 0))

        line2 = tk.Frame(opts, bg=self.pal.card)
        line2.pack(fill="x", pady=(10, 0))
        self.recursive = tk.BooleanVar(value=False)
        ttk.Checkbutton(
            line2,
            text="Incluir subpastas",
            variable=self.recursive,
            style="Card.TCheckbutton",
        ).pack(side="left", padx=(0, 18))
        self._card_label(line2, "Recorte (segundos)").pack(side="left")
        self.clip_start = tk.StringVar()
        self.clip_end = tk.StringVar()
        ttk.Entry(
            line2, textvariable=self.clip_start, width=6, style="Field.TEntry"
        ).pack(side="left", padx=(6, 0))
        self._card_label(line2, "até").pack(side="left", padx=4)
        ttk.Entry(
            line2, textvariable=self.clip_end, width=6, style="Field.TEntry"
        ).pack(side="left")

        actions = tk.Frame(page, bg=self.pal.bg)
        actions.pack(fill="x", padx=26, pady=(0, 10))
        self.convert_btn = ttk.Button(
            actions, text="Converter", command=self._on_convert, style="Accent.TButton"
        )
        self.convert_btn.pack(side="right")

        log_card = self._card(page, "Progresso")
        self.conv_progress = ttk.Progressbar(
            log_card, maximum=100, style="Accent.Horizontal.TProgressbar"
        )
        self.conv_progress.pack(fill="x", pady=(0, 10))
        self.conv_log = self._log_box(log_card, 9)

    def _page_queue(self) -> None:
        page = self._page("queue")
        self._header(page, "Fila", "Downloads guardados para depois.")
        card = self._card(page, expand=True)
        self.queue_tree = ttk.Treeview(
            card,
            columns=("id", "status", "tipo", "url"),
            show="headings",
            height=14,
            style="Treeview",
        )
        for column, title, width in (
            ("id", "ID", 110),
            ("status", "Status", 110),
            ("tipo", "Tipo", 90),
            ("url", "Link / arquivo", 560),
        ):
            self.queue_tree.heading(column, text=title)
            self.queue_tree.column(
                column, width=width, anchor="w", stretch=column == "url"
            )
        self.queue_tree.pack(fill="both", expand=True)
        actions = tk.Frame(card, bg=self.pal.card)
        actions.pack(fill="x", pady=(10, 0))
        ttk.Button(
            actions,
            text="Atualizar",
            command=self._refresh_queue,
            style="Secondary.TButton",
        ).pack(side="left")
        self.resume_btn = ttk.Button(
            actions,
            text="Retomar pendentes",
            command=self._on_resume,
            style="Accent.TButton",
        )
        self.resume_btn.pack(side="left", padx=8)
        ttk.Button(
            actions,
            text="Limpar concluídos",
            command=self._clear_done,
            style="Secondary.TButton",
        ).pack(side="left")
        self._refresh_queue()

    def _page_prefs(self) -> None:
        page = self._page("prefs")
        self._header(page, "Preferências", "Pastas, cookies e opções de download.")
        card = self._card(page)
        self.pref_vars: dict[str, tk.Variable] = {}

        def label(text: str, row: int) -> None:
            tk.Label(
                card,
                text=text,
                bg=self.pal.card,
                fg=self.pal.text,
                font=(self.fonts.body, 10),
            ).grid(row=row, column=0, sticky="e", padx=(0, 12), pady=5)

        for index, key, text in (
            (0, "dir_musica", "Pasta de música"),
            (1, "dir_video", "Pasta de vídeo"),
        ):
            label(text, index)
            var = tk.StringVar(value=str(prefs.get(key, "") or ""))
            self.pref_vars[key] = var
            ttk.Entry(card, textvariable=var, style="Field.TEntry").grid(
                row=index, column=1, sticky="we", pady=5
            )
            ttk.Button(
                card,
                text="Escolher…",
                command=lambda v=var: self._choose_into(v),
                style="Secondary.TButton",
            ).grid(row=index, column=2, padx=(8, 0), pady=5)

        label("Cookies do navegador", 2)
        cookies = tk.StringVar(value=str(prefs.get("cookies", "") or ""))
        self.pref_vars["cookies"] = cookies
        ttk.Combobox(
            card,
            textvariable=cookies,
            values=["", "firefox", "chrome", "chromium", "edge", "brave", "opera", "vivaldi"],
            width=18,
            style="Field.TCombobox",
        ).grid(row=2, column=1, sticky="w", pady=5)
        self._card_label(
            card, "Opcional: usa os cookies do navegador em vídeos que pedem login."
        ).grid(row=3, column=1, sticky="w", pady=(0, 6))

        label("Nome do arquivo", 4)
        name_tpl = tk.StringVar(value=str(prefs.get("name_tpl", "titulo") or "titulo"))
        self.pref_vars["name_tpl"] = name_tpl
        ttk.Combobox(
            card,
            textvariable=name_tpl,
            values=["titulo", "canal", "data", "artista"],
            state="readonly",
            width=18,
            style="Field.TCombobox",
        ).grid(row=4, column=1, sticky="w", pady=5)

        label("Tema", 5)
        theme_var = tk.StringVar(value=self._theme_choice)
        self.pref_vars["theme"] = theme_var
        ttk.Combobox(
            card,
            textvariable=theme_var,
            values=["sistema", "claro", "escuro"],
            state="readonly",
            width=18,
            style="Field.TCombobox",
        ).grid(row=5, column=1, sticky="w", pady=5)
        self._card_label(
            card, "Reinicie o Zapt para aplicar o tema escolhido."
        ).grid(row=6, column=1, sticky="w", pady=(0, 6))

        meta = tk.BooleanVar(value=bool(prefs.get("meta_clean", True)))
        self.pref_vars["meta_clean"] = meta
        ttk.Checkbutton(
            card,
            text="Limpar metadados de música",
            variable=meta,
            style="Card.TCheckbutton",
        ).grid(row=7, column=1, columnspan=2, sticky="w", pady=(6, 0))

        upd = tk.BooleanVar(value=bool(prefs.get("update_check", True)))
        self.pref_vars["update_check"] = upd
        ttk.Checkbutton(
            card,
            text="Avisar sobre novas versões do yt-dlp",
            variable=upd,
            style="Card.TCheckbutton",
        ).grid(row=8, column=1, columnspan=2, sticky="w", pady=(6, 0))

        app_upd = tk.BooleanVar(value=bool(prefs.get("app_update_check", True)))
        self.pref_vars["app_update_check"] = app_upd
        ttk.Checkbutton(
            card,
            text="Avisar sobre novas versões do Zapt",
            variable=app_upd,
            style="Card.TCheckbutton",
        ).grid(row=9, column=1, columnspan=2, sticky="w", pady=(6, 0))

        ttk.Button(
            card,
            text="Salvar preferências",
            command=self._save_prefs,
            style="Accent.TButton",
        ).grid(row=10, column=1, columnspan=2, sticky="e", pady=(16, 0))
        card.columnconfigure(1, weight=1)

    def _page_about(self) -> None:
        page = self._page("about")
        self._header(page, "Sobre", "Versão instalada e ferramentas.")
        card = self._card(page)
        self.about_text = tk.StringVar(value="")
        tk.Label(
            card,
            textvariable=self.about_text,
            justify="left",
            anchor="w",
            bg=self.pal.card,
            fg=self.pal.text,
            font=(self.fonts.body, 10),
        ).pack(fill="x", anchor="w", pady=(0, 14))
        row = tk.Frame(card, bg=self.pal.card)
        row.pack(fill="x")
        ttk.Button(
            row,
            text="Verificar atualizações",
            command=self._check_updates_now,
            style="Accent.TButton",
        ).pack(side="left")
        ttk.Button(
            row,
            text="Atualizar ferramentas",
            command=self._on_update_tools,
            style="Secondary.TButton",
        ).pack(side="left", padx=8)
        ttk.Button(
            row,
            text="Abrir página do projeto",
            command=lambda: webbrowser.open(GITHUB),
            style="Secondary.TButton",
        ).pack(side="left")
        self._refresh_about()

    # ------------------------------------------------------------------
    # utilidades de interface
    # ------------------------------------------------------------------
    def _append(self, box: tk.Text, text: str) -> None:
        box.configure(state="normal")
        box.insert("end", text.rstrip() + "\n")
        box.see("end")
        box.configure(state="disabled")

    def _update_qualities(self) -> None:
        if self.kind.get() == "musica":
            values = ["melhor", "320", "192", "128"]
        else:
            values = ["melhor", "1080p", "720p", "480p", "360p"]
        self.quality["values"] = values
        if self.quality.get() not in values:
            self.quality.set(values[0])
        self.dest.set(str(prefs.output_dir(self.kind.get())))

    def _choose_dest(self) -> None:
        folder = filedialog.askdirectory(initialdir=self.dest.get() or str(Path.home()))
        if folder:
            self.dest.set(folder)

    def _choose_into(self, var: tk.Variable) -> None:
        folder = filedialog.askdirectory(initialdir=str(var.get() or Path.home()))
        if folder:
            var.set(folder)

    def _choose_file(self) -> None:
        path = filedialog.askopenfilename()
        if path:
            self.conv_source.set(path)

    def _choose_folder(self) -> None:
        path = filedialog.askdirectory()
        if path:
            self.conv_source.set(path)

    def _open_dest(self) -> None:
        folder = self.dest.get()
        if folder and Path(folder).is_dir():
            os.startfile(folder)  # type: ignore[attr-defined]
        else:
            messagebox.showinfo("Zapt", "A pasta ainda não existe.")

    def _refresh_queue(self) -> None:
        for row in self.queue_tree.get_children():
            self.queue_tree.delete(row)
        for item in fila.items():
            self.queue_tree.insert(
                "", "end", values=(item["id"], item["status"], item["kind"], item.get("file") or item["url"])
            )

    def _clear_done(self) -> None:
        removed = fila.clear_done()
        self._refresh_queue()
        self.status.set(f"{removed} item(ns) concluído(s) removido(s).")

    def _refresh_about(self) -> None:
        self.about_text.set(self._about_text())

    def _about_text(self) -> str:
        return (
            f"Zapt {VERSION} para Windows\n\n"
            f"yt-dlp: {tools.tool_version('yt-dlp.exe')}\n"
            f"ffmpeg: {tools.tool_version('ffmpeg.exe')}\n\n"
            "As ferramentas são baixadas do GitHub na primeira execução.\n"
            "Projeto: " + GITHUB
        )

    def _save_prefs(self) -> None:
        values = {key: var.get() for key, var in self.pref_vars.items()}
        prefs.set_many(values)
        if str(values.get("theme", "")) != self._theme_choice:
            self.status.set("Preferências salvas. Reinicie o Zapt para aplicar o tema.")
        else:
            self.status.set("Preferências salvas.")

    # ------------------------------------------------------------------
    # trabalhos em segundo plano
    # ------------------------------------------------------------------
    def _set_busy(self, busy: bool) -> None:
        self.busy = busy
        state = "disabled" if busy else "normal"
        for button in (self.download_btn, self.convert_btn, self.resume_btn):
            button.configure(state=state)

    def _start(self, target, *args) -> None:
        if self.busy:
            messagebox.showinfo("Zapt", "Já existe um trabalho em andamento.")
            return
        self._set_busy(True)

        def runner() -> None:
            try:
                target(*args)
                self.events.put(("done", "Concluído."))
            except Exception as exc:
                self.events.put(("error", f"{exc}\n\n{traceback.format_exc(limit=1)}"))

        threading.Thread(target=runner, daemon=True).start()

    def _poll(self) -> None:
        try:
            while True:
                kind, value = self.events.get_nowait()
                if kind == "log":
                    self._append(self.dl_log, str(value))
                elif kind == "log_conv":
                    self._append(self.conv_log, str(value))
                elif kind == "progress":
                    self.dl_progress["value"] = float(value)
                elif kind == "progress_conv":
                    self.conv_progress["value"] = float(value)
                elif kind == "status":
                    self.status.set(str(value))
                elif kind == "refresh_about":
                    self.about_text.set(str(value))
                elif kind == "tool_progress":
                    if self._tools_window is not None:
                        self._tools_window.update_progress(*value)
                elif kind == "tools_done":
                    self._close_tools_window()
                    self.status.set("Ferramentas prontas.")
                    self._refresh_about()
                    self._finish()
                    self._check_updates()
                elif kind == "tools_error":
                    self._close_tools_window()
                    self.status.set("Não foi possível baixar as ferramentas.")
                    messagebox.showerror(
                        "Zapt",
                        "Não foi possível baixar o yt-dlp e o ffmpeg agora.\n\n"
                        f"{value}\n\n"
                        "Tente de novo pela página Sobre → Atualizar ferramentas.",
                    )
                    self._finish()
                elif kind == "update_ytdlp":
                    self._queue_update("ytdlp", value)
                elif kind == "update_app":
                    self._queue_update("app", str(value))
                elif kind == "update_none":
                    messagebox.showinfo("Zapt", "Você já está com a versão mais recente.")
                elif kind == "update_problem":
                    messagebox.showwarning(
                        "Zapt",
                        "Não consegui consultar a versão mais recente de: "
                        f"{value}.\n\nVerifique a conexão com a internet e tente de novo.",
                    )
                elif kind == "done":
                    self.status.set(str(value))
                    self.dl_progress["value"] = 0
                    self.conv_progress["value"] = 0
                    self._finish()
                elif kind == "error":
                    self.status.set("Falhou.")
                    messagebox.showerror("Zapt", str(value))
                    self._finish()
        except thread_queue.Empty:
            pass
        self.after(100, self._poll)

    def _finish(self) -> None:
        self._set_busy(False)
        self._refresh_queue()
        pending, self._pending_updates = self._pending_updates, []
        for kind, value in pending:
            self._show_update(kind, value)

    def _log_dl(self, text: str) -> None:
        self.events.put(("log", text))

    def _log_conv(self, text: str) -> None:
        self.events.put(("log_conv", text))

    def _progress_dl(self, value: float) -> None:
        self.events.put(("progress", value))

    def _progress_conv(self, value: float) -> None:
        self.events.put(("progress_conv", value))

    def _ensure_tools(self) -> None:
        self.events.put(("status", "Preparando yt-dlp e ffmpeg…"))
        tools.ensure_tools(progress=self._tool_status)

    def _tool_status(self, done: int, total: int | None) -> None:
        text = f"{int(done * 100 / total)}%" if total else f"{done // 1048576} MB"
        self.events.put(("status", f"Baixando ferramentas: {text}"))

    # ------------------------------------------------------------------
    # primeira execução e avisos de versão
    # ------------------------------------------------------------------
    def _startup(self) -> None:
        """Baixa as ferramentas na primeira vez e procura versões novas."""
        if tools.have_tools():
            self._check_updates()
        else:
            self._first_run_download()

    def _first_run_download(self) -> None:
        if self.busy:
            return
        self._set_busy(True)
        self.status.set("Baixando o yt-dlp e o ffmpeg (primeira execução)…")
        self._tools_window = _ToolsWindow(self)

        def worker() -> None:
            try:
                tools.ensure_tools(progress=self._tool_progress)
            except Exception as exc:
                self.events.put(("tools_error", str(exc)))
            else:
                self.events.put(("tools_done", ""))

        threading.Thread(target=worker, daemon=True).start()

    def _tool_progress(self, done: int, total: int | None) -> None:
        self.events.put(("tool_progress", (done, total)))

    def _close_tools_window(self) -> None:
        if self._tools_window is not None:
            try:
                self._tools_window.grab_release()
                self._tools_window.destroy()
            except tk.TclError:
                pass
            self._tools_window = None

    def _check_updates(self, force: bool = False) -> None:
        check_ytdlp = bool(prefs.get("update_check", True))
        check_app = bool(prefs.get("app_update_check", True))
        if not (check_ytdlp or check_app):
            if force:
                messagebox.showinfo(
                    "Zapt", "Os avisos de versão estão desligados nas Preferências."
                )
            return
        self.status.set("Verificando atualizações…")

        def worker() -> None:
            found = False
            problems: list[str] = []
            if check_ytdlp:
                installed = tools.tool_version("yt-dlp.exe")
                channel = (
                    updates.ytdlp_channel(installed)
                    if updates.VERSION_RE.match(installed)
                    else "stable"
                )
                latest = updates.latest_ytdlp(channel, force=force)
                if not latest:
                    problems.append("yt-dlp")
                elif updates.is_newer(latest, installed):
                    found = True
                    self.events.put(("update_ytdlp", (latest, installed)))
            if check_app:
                ok, latest = updates.app_check(force=force)
                if not ok:
                    problems.append("Zapt")
                elif latest and updates.is_newer(latest, VERSION):
                    found = True
                    self.events.put(("update_app", latest))
            if force and not found:
                if problems:
                    self.events.put(("update_problem", ", ".join(problems)))
                else:
                    self.events.put(("update_none", ""))
            if not self.busy:
                self.events.put(("status", "Pronto."))

        threading.Thread(target=worker, daemon=True).start()

    def _check_updates_now(self) -> None:
        self._check_updates(force=True)

    def _queue_update(self, kind: str, value) -> None:
        if self.busy:
            self._pending_updates.append((kind, value))
        else:
            self._show_update(kind, value)

    def _show_update(self, kind: str, value) -> None:
        if kind == "ytdlp":
            latest, installed = value
            self._ask_ytdlp_update(latest, installed)
        elif kind == "app":
            self._ask_app_update(str(value))

    def _ask_ytdlp_update(self, latest: str, installed: str) -> None:
        if not prefs.get("update_check", True) or prefs.get("update_seen") == latest:
            return
        prefs.set_value("update_seen", latest)
        if messagebox.askyesno(
            "Zapt",
            "Há uma versão nova do yt-dlp.\n\n"
            f"Você usa: {installed}\nNova: {latest}\n\n"
            "O YouTube muda sempre e versões antigas podem dar erro 403. "
            "Atualizar agora?",
        ):
            self._on_update_ytdlp()

    def _ask_app_update(self, latest: str) -> None:
        if not prefs.get("app_update_check", True) or prefs.get("app_update_seen") == latest:
            return
        prefs.set_value("app_update_seen", latest)
        if messagebox.askyesno(
            "Zapt",
            "Há uma versão nova do Zapt.\n\n"
            f"Você usa: {VERSION}\nNova: {latest}\n\n"
            "Abrir o download do instalador novo? (o Windows deve avisar do "
            "SmartScreen porque o instalador ainda não é assinado)",
        ):
            webbrowser.open(updates.app_installer_url(latest))

    # ------------------------------------------------------------------
    # ações
    # ------------------------------------------------------------------
    def _urls(self) -> list[str]:
        return [line.strip() for line in self.links.get("1.0", "end").splitlines() if line.strip()]

    def _on_download(self) -> None:
        urls = self._urls()
        if not urls:
            messagebox.showinfo("Zapt", "Cole pelo menos um link.")
            return
        kind = self.kind.get()
        quality = self.quality.get() or "melhor"
        if self.queue_it.get():
            for url in urls:
                fila.add(url, kind, quality)
            self._refresh_queue()
            self.status.set(f"{len(urls)} link(s) adicionado(s) à fila.")
            return
        dest = self.dest.get().strip() or str(prefs.output_dir(kind))
        playlist = bool(self.playlist.get())
        subtitles = bool(self.subtitles.get())
        cookies = ""
        if "cookies" in self.pref_vars:
            cookies = str(self.pref_vars["cookies"].get() or "")
        else:
            cookies = str(prefs.get("cookies", "") or "")
        # Os valores do Tkinter são lidos aqui, na thread da interface; a thread
        # de trabalho recebe só dados simples (Tkinter não é seguro entre threads).
        self._start(
            self._download_worker, urls, kind, quality, dest, playlist, subtitles, cookies
        )

    def _download_worker(
        self,
        urls: list[str],
        kind: str,
        quality: str,
        dest: str,
        playlist: bool,
        subtitles: bool,
        cookies: str,
    ) -> None:
        self._ensure_tools()
        output = Path(dest)
        output.mkdir(parents=True, exist_ok=True)
        opts = ytdlp.DownloadOptions(
            kind=kind,
            quality=quality,
            audio_quality=cli._audio_quality(quality),
            playlist=playlist,
            subtitles=subtitles and kind == "video",
            cookies=cookies,
            output_dir=output,
            name_tpl=str(prefs.get("name_tpl", "titulo") or "titulo"),
            meta_clean=bool(prefs.get("meta_clean", True)),
        )
        for url in urls:
            self.events.put(("status", f"Baixando: {url}"))
            saved = ytdlp.download(url, opts, progress=self._progress_dl, log=self._log_dl)
            if saved:
                history.add(url, kind, str(saved), saved.stat().st_size)
                self.events.put(("log", f"Pronto: {saved}"))

    def _on_convert(self) -> None:
        source = Path(self.conv_source.get().strip())
        if not self.conv_source.get().strip():
            messagebox.showinfo("Zapt", "Escolha um arquivo ou uma pasta.")
            return
        if not source.exists():
            messagebox.showerror("Zapt", f"Não encontrei: {source}")
            return
        index = self.preset.current()
        preset = convert.preset_labels()[max(0, index)][0]
        start = self._float_or_none(self.clip_start.get())
        end = self._float_or_none(self.clip_end.get())
        self._start(
            self._convert_worker,
            source,
            preset,
            start,
            end,
            source.is_dir(),
            bool(self.normalize.get()),
            bool(self.cut_silence.get()),
            bool(self.recursive.get()),
        )

    def _float_or_none(self, text: str) -> float | None:
        text = (text or "").strip().replace(",", ".")
        if not text:
            return None
        try:
            return float(text)
        except ValueError:
            raise ValueError(f"Número inválido: {text}")

    def _convert_worker(
        self,
        source: Path,
        preset: str,
        start,
        end,
        is_dir: bool,
        normalize: bool,
        cut_silence: bool,
        recursive: bool,
    ) -> None:
        self._ensure_tools()
        opts = convert.ConvertOptions(
            preset=preset,
            clip_start=start,
            clip_end=end,
            normalize=normalize,
            cut_silence=cut_silence,
            recursive=recursive,
        )
        if is_dir:
            done, errors = convert.convert_folder(
                source, opts, progress=self._progress_conv, log=self._log_conv
            )
            self.events.put(("log_conv", f"Convertidos: {len(done)}; falhas: {len(errors)}"))
            for item, message in errors:
                self.events.put(("log_conv", f"Falhou {item.name}: {message}"))
        else:
            target = convert.convert_file(
                source, opts, progress=self._progress_conv, log=self._log_conv
            )
            self.events.put(("log_conv", f"Pronto: {target}"))

    def _on_resume(self) -> None:
        if not fila.next_pending():
            messagebox.showinfo("Zapt", "Não há itens pendentes na fila.")
            return
        self._start(self._resume_worker)

    def _resume_worker(self) -> None:
        self._ensure_tools()
        fila.reset_running()
        fila.requeue_errors()
        while True:
            item = fila.next_pending()
            if not item:
                break
            self.events.put(("status", f"Baixando da fila: {item['url']}"))
            fila.mark(item["id"], "baixando")
            try:
                output = prefs.output_dir(item["kind"])
                output.mkdir(parents=True, exist_ok=True)
                opts = ytdlp.DownloadOptions(
                    kind=item["kind"],
                    quality=item.get("quality", "melhor"),
                    audio_quality=cli._audio_quality(item.get("quality", "melhor")),
                    cookies=str(prefs.get("cookies", "") or ""),
                    output_dir=output,
                    name_tpl=str(prefs.get("name_tpl", "titulo") or "titulo"),
                )
                saved = ytdlp.download(item["url"], opts, progress=self._progress_dl, log=self._log_dl)
                fila.mark(item["id"], "concluido", file=str(saved or ""))
                self.events.put(("log", f"Pronto: {saved or item['url']}"))
            except Exception as exc:
                fila.mark(item["id"], "erro", error=str(exc))
                self.events.put(("log", f"Falhou {item['url']}: {exc}"))

    def _on_update_tools(self) -> None:
        self._start(self._update_tools_worker)

    def _update_tools_worker(self) -> None:
        tools.ensure_tools(force=True, progress=self._tool_status)
        self.events.put(("refresh_about", self._about_text()))

    def _on_update_ytdlp(self) -> None:
        self._start(self._update_ytdlp_worker)

    def _update_ytdlp_worker(self) -> None:
        self.events.put(("status", "Atualizando o yt-dlp…"))
        tools.update_ytdlp(progress=self._tool_status)
        self.events.put(("refresh_about", self._about_text()))
        self.events.put(("status", "yt-dlp atualizado."))

    def _on_close(self) -> None:
        if self.busy and not messagebox.askyesno(
            "Zapt", "Há um trabalho em andamento. Fechar mesmo assim?"
        ):
            return
        self.destroy()


def main() -> int:
    if os.name == "nt":
        try:
            import ctypes

            ctypes.windll.shcore.SetProcessDpiAwareness(1)
        except Exception:
            pass
    app = ZaptApp()
    app.mainloop()
    return 0
