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

from . import cli, convert, history, prefs, queue as fila, tools, updates, ytdlp
from .version import VERSION

GITHUB = "https://github.com/dkdloi/zapt"


class _ToolsWindow(tk.Toplevel):
    """Janela de progresso do primeiro download das ferramentas."""

    def __init__(self, master: tk.Misc) -> None:
        super().__init__(master)
        self.title("Zapt — preparando as ferramentas")
        self.resizable(False, False)
        self.transient(master)
        try:
            self.grab_set()
        except tk.TclError:
            pass
        frame = ttk.Frame(self, padding=16)
        frame.pack(fill="both", expand=True)
        ttk.Label(
            frame,
            text=(
                "Baixando o yt-dlp e o ffmpeg do GitHub.\n"
                "Isso só acontece na primeira execução (ou ao atualizar)."
            ),
            justify="left",
        ).pack(anchor="w")
        self.label = tk.StringVar(value="Começando…")
        ttk.Label(frame, textvariable=self.label).pack(anchor="w", pady=(10, 2))
        self.bar = ttk.Progressbar(frame, maximum=100, length=380)
        self.bar.pack(fill="x")
        self.protocol("WM_DELETE_WINDOW", lambda: None)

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
        self.title(f"Zapt {VERSION}")
        self.geometry("880x680")
        self.minsize(760, 560)
        self.events: thread_queue.Queue = thread_queue.Queue()
        self.busy = False
        self._tools_window: _ToolsWindow | None = None
        self._pending_updates: list[tuple[str, object]] = []
        self._build()
        self.after(100, self._poll)
        self.after(400, self._startup)
        self.protocol("WM_DELETE_WINDOW", self._on_close)

    # ------------------------------------------------------------------
    # construção da janela
    # ------------------------------------------------------------------
    def _build(self) -> None:
        style = ttk.Style(self)
        if "vista" in style.theme_names():
            style.theme_use("vista")
        notebook = ttk.Notebook(self)
        notebook.pack(fill="both", expand=True, padx=8, pady=8)
        self._tab_download(notebook)
        self._tab_convert(notebook)
        self._tab_queue(notebook)
        self._tab_prefs(notebook)
        self._tab_about(notebook)
        self.status = tk.StringVar(value="Pronto.")
        ttk.Label(self, textvariable=self.status, anchor="w").pack(fill="x", padx=10, pady=(0, 8))

    def _tab_download(self, notebook: ttk.Notebook) -> None:
        frame = ttk.Frame(notebook)
        notebook.add(frame, text="Baixar")
        top = ttk.LabelFrame(frame, text="Links (um por linha)")
        top.pack(fill="both", expand=True, padx=6, pady=6)
        self.links = tk.Text(top, height=5, wrap="none")
        self.links.pack(fill="both", expand=True, padx=6, pady=6)

        options = ttk.Frame(frame)
        options.pack(fill="x", padx=6)
        self.kind = tk.StringVar(value="musica")
        ttk.Radiobutton(
            options, text="Música (MP3)", value="musica", variable=self.kind,
            command=self._update_qualities,
        ).grid(row=0, column=0, sticky="w", padx=4, pady=3)
        ttk.Radiobutton(
            options, text="Vídeo (MP4)", value="video", variable=self.kind,
            command=self._update_qualities,
        ).grid(row=0, column=1, sticky="w", padx=4, pady=3)
        ttk.Label(options, text="Qualidade:").grid(row=0, column=2, sticky="e", padx=(18, 4))
        self.quality = ttk.Combobox(options, state="readonly", width=16)
        self.quality.grid(row=0, column=3, sticky="w")
        self.playlist = tk.BooleanVar(value=False)
        ttk.Checkbutton(options, text="Playlist inteira", variable=self.playlist).grid(
            row=1, column=0, sticky="w", padx=4
        )
        self.subtitles = tk.BooleanVar(value=False)
        ttk.Checkbutton(options, text="Legendas do autor", variable=self.subtitles).grid(
            row=1, column=1, sticky="w", padx=4
        )
        self.queue_it = tk.BooleanVar(value=False)
        ttk.Checkbutton(options, text="Só adicionar à fila", variable=self.queue_it).grid(
            row=1, column=2, columnspan=2, sticky="w", padx=4
        )

        dest = ttk.Frame(frame)
        dest.pack(fill="x", padx=6, pady=6)
        ttk.Label(dest, text="Pasta:").pack(side="left")
        self.dest = tk.StringVar()
        ttk.Entry(dest, textvariable=self.dest).pack(side="left", fill="x", expand=True, padx=4)
        ttk.Button(dest, text="Escolher…", command=self._choose_dest).pack(side="left")

        actions = ttk.Frame(frame)
        actions.pack(fill="x", padx=6)
        self.download_btn = ttk.Button(actions, text="Baixar", command=self._on_download)
        self.download_btn.pack(side="left")
        ttk.Button(actions, text="Abrir pasta", command=self._open_dest).pack(side="left", padx=6)

        self.dl_progress = ttk.Progressbar(frame, maximum=100)
        self.dl_progress.pack(fill="x", padx=6, pady=(8, 4))
        self.dl_log = self._log_box(frame, 10)
        self._update_qualities()
        self.dest.set(str(prefs.output_dir("musica")))

    def _tab_convert(self, notebook: ttk.Notebook) -> None:
        frame = ttk.Frame(notebook)
        notebook.add(frame, text="Converter")
        source = ttk.LabelFrame(frame, text="Arquivo ou pasta")
        source.pack(fill="x", padx=6, pady=6)
        self.conv_source = tk.StringVar()
        ttk.Entry(source, textvariable=self.conv_source).pack(
            side="left", fill="x", expand=True, padx=6, pady=6
        )
        ttk.Button(source, text="Arquivo…", command=self._choose_file).pack(side="left", padx=2)
        ttk.Button(source, text="Pasta…", command=self._choose_folder).pack(side="left", padx=2)

        opts = ttk.Frame(frame)
        opts.pack(fill="x", padx=6)
        ttk.Label(opts, text="Preset:").grid(row=0, column=0, sticky="e")
        self.preset = ttk.Combobox(opts, state="readonly", width=34)
        self.preset["values"] = [label for _, label in convert.preset_labels()]
        self.preset.current(0)
        self.preset.grid(row=0, column=1, sticky="w", padx=4, pady=3)
        self.normalize = tk.BooleanVar(value=bool(prefs.get("normalize", False)))
        ttk.Checkbutton(opts, text="Normalizar volume", variable=self.normalize).grid(
            row=0, column=2, sticky="w", padx=8
        )
        self.cut_silence = tk.BooleanVar(value=bool(prefs.get("cut_silence", False)))
        ttk.Checkbutton(opts, text="Cortar silêncio", variable=self.cut_silence).grid(
            row=0, column=3, sticky="w", padx=8
        )
        self.recursive = tk.BooleanVar(value=False)
        ttk.Checkbutton(opts, text="Incluir subpastas", variable=self.recursive).grid(
            row=1, column=0, columnspan=2, sticky="w", padx=4
        )
        ttk.Label(opts, text="Recorte (segundos):").grid(row=1, column=2, sticky="e")
        rec = ttk.Frame(opts)
        rec.grid(row=1, column=3, sticky="w")
        self.clip_start = tk.StringVar()
        self.clip_end = tk.StringVar()
        ttk.Entry(rec, textvariable=self.clip_start, width=6).pack(side="left")
        ttk.Label(rec, text=" até ").pack(side="left")
        ttk.Entry(rec, textvariable=self.clip_end, width=6).pack(side="left")

        actions = ttk.Frame(frame)
        actions.pack(fill="x", padx=6, pady=6)
        self.convert_btn = ttk.Button(actions, text="Converter", command=self._on_convert)
        self.convert_btn.pack(side="left")
        self.conv_progress = ttk.Progressbar(frame, maximum=100)
        self.conv_progress.pack(fill="x", padx=6, pady=(4, 4))
        self.conv_log = self._log_box(frame, 10)

    def _tab_queue(self, notebook: ttk.Notebook) -> None:
        frame = ttk.Frame(notebook)
        notebook.add(frame, text="Fila")
        self.queue_tree = ttk.Treeview(
            frame, columns=("id", "status", "tipo", "url"), show="headings", height=14
        )
        for column, title, width in (
            ("id", "ID", 90),
            ("status", "Status", 90),
            ("tipo", "Tipo", 80),
            ("url", "Link / arquivo", 500),
        ):
            self.queue_tree.heading(column, text=title)
            self.queue_tree.column(column, width=width, anchor="w")
        self.queue_tree.pack(fill="both", expand=True, padx=6, pady=6)
        actions = ttk.Frame(frame)
        actions.pack(fill="x", padx=6, pady=(0, 6))
        ttk.Button(actions, text="Atualizar", command=self._refresh_queue).pack(side="left")
        self.resume_btn = ttk.Button(actions, text="Retomar pendentes", command=self._on_resume)
        self.resume_btn.pack(side="left", padx=6)
        ttk.Button(actions, text="Limpar concluídos", command=self._clear_done).pack(side="left")
        self._refresh_queue()

    def _tab_prefs(self, notebook: ttk.Notebook) -> None:
        frame = ttk.Frame(notebook)
        notebook.add(frame, text="Preferências")
        self.pref_vars: dict[str, tk.Variable] = {}
        rows = [
            ("dir_musica", "Pasta de música"),
            ("dir_video", "Pasta de vídeo"),
        ]
        for index, (key, label) in enumerate(rows):
            ttk.Label(frame, text=label + ":").grid(row=index, column=0, sticky="e", padx=6, pady=4)
            var = tk.StringVar(value=str(prefs.get(key, "") or ""))
            self.pref_vars[key] = var
            ttk.Entry(frame, textvariable=var, width=60).grid(
                row=index, column=1, sticky="we", padx=6, pady=4
            )
            ttk.Button(
                frame, text="…", command=lambda v=var: self._choose_into(v)
            ).grid(row=index, column=2, padx=4)
        ttk.Label(frame, text="Cookies do navegador:").grid(
            row=2, column=0, sticky="e", padx=6, pady=4
        )
        cookies = tk.StringVar(value=str(prefs.get("cookies", "") or ""))
        self.pref_vars["cookies"] = cookies
        ttk.Combobox(
            frame,
            textvariable=cookies,
            values=["", "firefox", "chrome", "chromium", "edge", "brave", "opera", "vivaldi"],
            width=20,
        ).grid(row=2, column=1, sticky="w", padx=6)
        ttk.Label(frame, text="Nome do arquivo:").grid(row=3, column=0, sticky="e", padx=6)
        name_tpl = tk.StringVar(value=str(prefs.get("name_tpl", "titulo") or "titulo"))
        self.pref_vars["name_tpl"] = name_tpl
        ttk.Combobox(
            frame,
            textvariable=name_tpl,
            values=["titulo", "canal", "data", "artista"],
            state="readonly",
            width=20,
        ).grid(row=3, column=1, sticky="w", padx=6)
        meta = tk.BooleanVar(value=bool(prefs.get("meta_clean", True)))
        self.pref_vars["meta_clean"] = meta
        ttk.Checkbutton(frame, text="Limpar metadados de música", variable=meta).grid(
            row=4, column=1, sticky="w", padx=6, pady=4
        )
        upd = tk.BooleanVar(value=bool(prefs.get("update_check", True)))
        self.pref_vars["update_check"] = upd
        ttk.Checkbutton(frame, text="Avisar sobre novas versões do yt-dlp", variable=upd).grid(
            row=5, column=1, sticky="w", padx=6, pady=4
        )
        app_upd = tk.BooleanVar(value=bool(prefs.get("app_update_check", True)))
        self.pref_vars["app_update_check"] = app_upd
        ttk.Checkbutton(frame, text="Avisar sobre novas versões do Zapt", variable=app_upd).grid(
            row=6, column=1, sticky="w", padx=6, pady=4
        )
        ttk.Button(frame, text="Salvar preferências", command=self._save_prefs).grid(
            row=7, column=1, sticky="w", padx=6, pady=10
        )
        frame.columnconfigure(1, weight=1)

    def _tab_about(self, notebook: ttk.Notebook) -> None:
        frame = ttk.Frame(notebook)
        notebook.add(frame, text="Sobre")
        self.about_text = tk.StringVar(value="")
        ttk.Label(frame, textvariable=self.about_text, justify="left").pack(
            anchor="w", padx=14, pady=14
        )
        ttk.Button(frame, text="Verificar atualizações", command=self._check_updates_now).pack(
            anchor="w", padx=14
        )
        ttk.Button(frame, text="Atualizar ferramentas", command=self._on_update_tools).pack(
            anchor="w", padx=14, pady=6
        )
        ttk.Button(
            frame, text="Abrir página do projeto", command=lambda: webbrowser.open(GITHUB)
        ).pack(anchor="w", padx=14, pady=6)
        self._refresh_about()

    def _log_box(self, parent: tk.Widget, height: int) -> tk.Text:
        box = tk.Text(parent, height=height, state="disabled", wrap="word")
        box.pack(fill="both", expand=True, padx=6, pady=(0, 6))
        return box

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
                        "Tente de novo pela aba Sobre → Atualizar ferramentas.",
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
