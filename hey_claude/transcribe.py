"""On-device speech-to-text. Audio never leaves the computer."""

import os
import threading
from importlib.util import find_spec
from pathlib import Path

import numpy as np

from . import config
from .events import emit

# The newer download method can get stuck for good on some networks.
os.environ.setdefault("HF_HUB_DISABLE_XET", "1")
MEGABYTES = {"tiny.en": 75, "base.en": 141, "small.en": 464}


def _load(name: str):
    """Load the speech model, downloading it the first time."""
    from faster_whisper import WhisperModel

    options = {"device": "cpu", "compute_type": "int8"}
    try:
        # No need to go online, so it starts faster and works offline.
        return WhisperModel(name, local_files_only=True, **options)
    except (OSError, RuntimeError, ValueError):
        pass  # not downloaded yet, or only partly
    done = threading.Event()
    threading.Thread(target=_report_download, args=[name, done], daemon=True).start()
    try:
        return WhisperModel(name, **options)
    finally:
        done.set()


def _report_download(name: str, done: threading.Event) -> None:
    from huggingface_hub.constants import HF_HUB_CACHE

    folder = Path(HF_HUB_CACHE) / f"models--Systran--faster-whisper-{name}" / "blobs"
    while not done.wait(1):
        emit("download", str(percent_downloaded(folder, MEGABYTES.get(name, 141))))


def percent_downloaded(folder: Path, megabytes: int) -> int:
    size = 0
    for file in folder.glob("*"):
        try:
            size += file.stat().st_size
        except OSError:
            pass  # it was just renamed
    return min(99, round(size / megabytes / 2**20 * 100))


class Transcriber:
    def __init__(self):
        self.name = config.current().whisper
        self.model = _load(self.name)
        # The better noise filter needs a package that not every Python has yet.
        self.filter_noise = find_spec("onnxruntime") is not None

    def __call__(self, audio: np.ndarray) -> str:
        segments, _ = self.model.transcribe(
            audio,
            language="en",
            beam_size=1,
            vad_filter=self.filter_noise,
            condition_on_previous_text=False,
        )
        if not self.filter_noise:  # go by the speech model's own judgement instead
            segments = (s for s in segments if s.no_speech_prob < 0.6)
        return " ".join(s.text.strip() for s in segments).strip()
