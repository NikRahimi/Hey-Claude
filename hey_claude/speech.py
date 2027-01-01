"""Speaking replies aloud, one sentence at a time."""

import queue
import re
import shutil
import subprocess
import threading
from concurrent.futures import Future, ThreadPoolExecutor

from . import builtin_voice, config, elevenlabs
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
        self.queue: queue.Queue[tuple[str, Future | None]] = queue.Queue()
        self.playing: subprocess.Popen | None = None
        self.makers = {
            "builtin": builtin_voice.BuiltInVoice(),
            "elevenlabs": elevenlabs.ElevenLabs(),
        }
        # Sentences are fetched while earlier ones play, so there are no gaps.
        self.fetcher = ThreadPoolExecutor(max_workers=2)
        self.before = ""  # the sentence before, if it's part of the same answer
        if self.enabled and self._maker() is self.makers["builtin"]:
            self.fetcher.submit(self.makers["builtin"].prepare)
        self.stopped = False  # True drops speech until the next request
        self.idle = False  # True when no conversation is going on
        threading.Thread(target=self._run, daemon=True).start()

    @property
    def busy(self) -> bool:
        return self.queue.unfinished_tasks > 0

    def _maker(self):
        """What turns text into sound files, or None for the Mac's own voice."""
        speaker = config.current().speaker
        if speaker == "system":
            return None
        return self.makers.get(speaker, self.makers["builtin"])

    def say(self, text: str) -> None:
        text = clean_for_speech(text)
        if not text or self.stopped:
            return
        sound = None
        if self.enabled and (maker := self._maker()):
            before = self.before if self.busy else ""
            sound = self.fetcher.submit(maker.fetch, text, before)
        self.before = text
        self.queue.put((text, sound))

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
            text, sound = self.queue.get()
            try:
                self._speak(text, sound)
            except OSError as error:  # includes being stopped mid-sentence
                if not self.stopped:
                    emit("problem", f"Couldn't speak: {error}")
            finally:
                self.playing = None
                self.queue.task_done()
                if self.idle and not self.busy:  # a timer went off
                    emit("status", "listening")

    def _speak(self, text: str, sound: Future | None) -> None:
        file = None
        if sound and not (self.stopped and sound.cancel()):
            try:
                file = sound.result()
            except (elevenlabs.Unavailable, builtin_voice.Unavailable) as reason:
                if str(reason):
                    emit("problem", f"Using the Mac voice for now: {reason}.")
        try:
            if self.stopped:
                return
            emit("claude", text)
            if not self.enabled:
                return
            if file and self._play(["afplay", str(file)]):
                return
            if not self.stopped:
                self._play(self._mac_voice(), text)
        finally:
            if file:
                file.unlink(missing_ok=True)

    def _mac_voice(self) -> list[str]:
        settings = config.current()
        command = ["say"]
        if settings.voice:
            command += ["-v", settings.voice]
        if settings.rate:
            command += ["-r", str(round(settings.rate))]
        return command

    def _play(self, command: list[str], text: str = "") -> bool:
        # Text goes through stdin so it can't be read as an option.
        self.playing = subprocess.Popen(command, stdin=subprocess.PIPE, text=True)
        self.playing.communicate(text)
        return self.playing.returncode == 0
