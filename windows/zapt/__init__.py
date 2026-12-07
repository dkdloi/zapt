"""Zapt para Windows (Python + Tkinter).

Este pacote é independente do AppImage de Linux. As ferramentas (yt-dlp, ffmpeg e
ffprobe) são baixadas na primeira execução e guardadas na pasta de dados do app.
"""

from .version import VERSION

__all__ = ["VERSION"]
