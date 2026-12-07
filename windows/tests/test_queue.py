from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from zapt import queue


class QueueTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.path = Path(self.tmp.name) / "fila.json"

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_add_next_and_mark(self) -> None:
        first = queue.add("https://a", "musica", "melhor", path=self.path)
        second = queue.add("https://b", "video", "720p", path=self.path)
        self.assertEqual(len(queue.items(self.path)), 2)
        self.assertEqual(queue.next_pending(self.path)["id"], first["id"])
        queue.mark(first["id"], "concluido", file="a.mp3", path=self.path)
        self.assertEqual(queue.next_pending(self.path)["id"], second["id"])
        queue.mark(second["id"], "erro", error="falhou", path=self.path)
        self.assertIsNone(queue.next_pending(self.path))
        self.assertEqual(queue.requeue_errors(self.path), 1)
        self.assertEqual(queue.next_pending(self.path)["id"], second["id"])
        self.assertEqual(queue.summary(self.path)["concluido"], 1)
        self.assertEqual(queue.summary(self.path)["pendente"], 1)

    def test_reset_running_and_clear_done(self) -> None:
        item = queue.add("https://a", "musica", path=self.path)
        queue.mark(item["id"], "baixando", path=self.path)
        self.assertEqual(queue.reset_running(self.path), 1)
        self.assertEqual(queue.items(self.path)[0]["status"], "pendente")
        queue.mark(item["id"], "concluido", path=self.path)
        self.assertEqual(queue.clear_done(self.path), 1)
        self.assertEqual(queue.items(self.path), [])

    def test_invalid_status(self) -> None:
        item = queue.add("https://a", "musica", path=self.path)
        with self.assertRaises(ValueError):
            queue.mark(item["id"], "sumiu", path=self.path)

    def test_corrupt_queue_is_empty(self) -> None:
        self.path.write_text("nada", encoding="utf-8")
        self.assertEqual(queue.items(self.path), [])

    def test_remove(self) -> None:
        item = queue.add("https://a", "musica", path=self.path)
        queue.remove(item["id"], path=self.path)
        self.assertEqual(queue.items(self.path), [])


if __name__ == "__main__":
    unittest.main()
