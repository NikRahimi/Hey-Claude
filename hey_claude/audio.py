"""Microphone capture and splitting the audio into utterances."""

import queue
import time
from collections import deque
from collections.abc import Callable

import numpy as np

SAMPLE_RATE = 16_000
FRAME = 480  # 30 ms
FRAME_SECONDS = FRAME / SAMPLE_RATE


# How far into someone talking to check early for the wake phrase, in seconds.
SPOT_AT = (1.0, 1.8, 2.8)


def loudness(frame: np.ndarray) -> float:
    """How loud a frame sounds, from 0 (quiet room) to 1 (loud voice)."""
    rms = float(np.sqrt(np.mean(np.square(frame))))
    decibels = 20 * np.log10(max(rms, 1e-6))
    return round(float(np.clip((decibels + 55) / 40, 0, 1)), 2)


class Segmenter:
    """Turns a stream of 30 ms frames into utterances, using loudness.

    The threshold follows the background noise, so it copes with a fan or a
    quiet room without tuning.
    """

    def __init__(self, end_silence=0.55, max_seconds=15.0, min_speech=0.25):
        self.end_frames = round(end_silence / FRAME_SECONDS)
        self.max_frames = round(max_seconds / FRAME_SECONDS)
        self.min_speech_frames = round(min_speech / FRAME_SECONDS)
        self.noise = 0.003
        self.reset()

    def reset(self) -> None:
        self.preroll: deque[np.ndarray] = deque(maxlen=12)
        self.frames: list[np.ndarray] = []
        self.levels: list[float] = []
        self.speech = 0
        self.silence = 0

    @property
    def active(self) -> bool:
        """True while someone is in the middle of speaking."""
        return bool(self.frames)

    @property
    def seconds(self) -> float:
        return len(self.frames) * FRAME_SECONDS

    def push(self, frame: np.ndarray) -> np.ndarray | None:
        """Add a frame. Returns a whole utterance when one has just ended."""
        level = float(np.sqrt(np.mean(np.square(frame))))
        loud = level > max(0.006, self.noise * 3)

        if not self.frames:
            # Drop to a quieter level fast, rise to a louder one slowly. Speech
            # itself must not count, or long requests would be cut short.
            rate = 0.1 if level < self.noise else 0.002
            self.noise += rate * (level - self.noise)
            self.preroll.append(frame)
            if loud:
                self.frames = list(self.preroll)
                self.preroll.clear()
                self.speech = 1
                self.silence = 0
            return None

        self.frames.append(frame)
        self.levels.append(level)
        if loud:
            self.speech += 1
            self.silence = 0
        else:
            self.silence += 1
        ended = self.silence >= self.end_frames
        if not ended and len(self.frames) < self.max_frames:
            return None
        if not ended:
            # Loud for the whole time limit. If there were no gaps, as there
            # are between words, this is a fan or similar: treat it as noise.
            self.noise = float(np.percentile(self.levels, 10))
        utterance = (
            np.concatenate(self.frames)
            if self.speech >= self.min_speech_frames
            else None
        )
        self.reset()
        return utterance


class Microphone:
    """Delivers utterances, and ignores audio while the assistant talks."""

    def __init__(
        self,
        is_muted: Callable[[], bool],
        interrupted: Callable[[], bool] = lambda: False,
    ):
        self.is_muted = is_muted
        self.interrupted = interrupted  # True when something more urgent came in
        self.frames: queue.Queue[np.ndarray] = queue.Queue()
        self.segmenter = Segmenter()
        self.peak = 0.0

    def __enter__(self):
        import sounddevice as sd

        self.stream = sd.InputStream(
            samplerate=SAMPLE_RATE,
            channels=1,
            dtype="float32",
            blocksize=FRAME,
            callback=self._on_audio,
        )
        self.stream.start()
        return self

    def __exit__(self, *_):
        self.stream.stop()
        self.stream.close()

    def _on_audio(self, data, _frames, _time, _status) -> None:
        self.frames.put(data[:, 0].copy())

    def flush(self) -> None:
        """Forget audio captured so far, such as our own voice."""
        while True:
            try:
                self.frames.get_nowait()
            except queue.Empty:
                break
        self.segmenter.reset()

    def listen(
        self,
        timeout: float | None = None,
        spot: Callable[[np.ndarray], bool] | None = None,
        on_level: Callable[[float], None] | None = None,
    ) -> np.ndarray | None:
        """Wait for one utterance. None if nobody starts speaking in time.

        spot is given the start of an utterance while it is still going on, and
        says whether it is meant for us. on_level gets the loudness of speech
        that is; without spot, that is everything.
        """
        checks: list[float] = []
        ours = spot is None
        count = 0
        deadline = None if timeout is None else time.monotonic() + timeout
        while True:
            if self.interrupted():
                self.segmenter.reset()
                return None
            if (
                deadline is not None
                and time.monotonic() > deadline
                and not self.segmenter.active
            ):
                return None
            try:
                frame = self.frames.get(timeout=0.2)
            except queue.Empty:
                continue
            if self.is_muted():
                self.segmenter.reset()
                continue
            self.peak = max(self.peak, float(np.abs(frame).max()))
            utterance = self.segmenter.push(frame)
            if utterance is not None:
                return utterance
            count += 1
            # Skip levels while catching up, so the animation stays live.
            if on_level and ours and count % 2 == 0 and self.frames.qsize() < 4:
                on_level(loudness(frame))
            if not self.segmenter.active:
                checks = list(SPOT_AT)
            elif not ours and checks and self.segmenter.seconds >= checks[0]:
                checks.pop(0)
                ours = spot(np.concatenate(self.segmenter.frames))
