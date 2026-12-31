"""Speaking replies aloud, one sentence at a time."""

import queue
import re
import shutil
import subprocess
import threading

from . import config
from .events import emit

_SENTENCE_END = re.compile(r"(?<=[.!?])\s+|\n+")


def clean_for_speech(text: str) -> str:
    text = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", text)  # links
    text = re.sub(r"https?://\S+", "", text)
    text = re.sub(r"[*_`#]+", "", text)
    return text.strip()


class SentenceBuffer:
    """Collects streamed text and releases it a full sentence at a time."""

    def __init__(self):
        self.text = ""

    def add(self, delta: str) -> list[str]:
        self.text += delta
        *done, self.text = _SENTENCE_END.split(self.text)
        return [s for s in done if s.strip()]

    def finish(self) -> list[str]:
        rest, self.text = self.text, ""
        return [rest] if rest.strip() else []


class Speaker:
    """Plays speech on a background thread, so replies start early."""

    def __init__(self):
        self.enabled = shutil.which("say") is not None
        self.queue: queue.Queue[str] = queue.Queue()
        self.playing: subprocess.Popen | None = None
        self.stopped = False  # True drops speech until the next request
        self.idle = False  # True when no conversation is going on
        threading.Thread(target=self._run, daemon=True).start()

    @property
    def busy(self) -> bool:
        return self.queue.unfinished_tasks > 0

    def say(self, text: str) -> None:
        text = clean_for_speech(text)
        if text and not self.stopped:
            self.queue.put(text)

    def stop(self) -> None:
        """Stop talking now, and skip the rest of this answer."""
        self.stopped = True
        if self.playing:
            self.playing.terminate()

    def wait(self) -> None:
        self.queue.join()

    def chime(self) -> None:
        if config.current().chime and shutil.which("afplay"):
            subprocess.run(
                ["afplay", "/System/Library/Sounds/Tink.aiff"], check=False
            )

    def _run(self) -> None:
        while True:
            text = self.queue.get()
            try:
                if self.stopped:
                    continue
                emit("claude", text)
                if self.enabled:
                    command = ["say"]
                    settings = config.current()
                    if settings.voice:
                        command += ["-v", settings.voice]
                    if settings.rate:
                        command += ["-r", str(round(settings.rate))]
                    # Text goes through stdin so it can't be read as an option.
                    self.playing = subprocess.Popen(
                        command, stdin=subprocess.PIPE, text=True
                    )
                    self.playing.communicate(text)
            except OSError as error:  # includes being stopped mid-sentence
                if not self.stopped:
                    emit("problem", f"Couldn't speak: {error}")
            finally:
                self.playing = None
                self.queue.task_done()
                if self.idle and not self.busy:  # a timer went off
                    emit("status", "listening")
