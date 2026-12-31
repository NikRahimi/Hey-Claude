"""On-device speech-to-text. Audio never leaves the computer."""

import numpy as np

from . import config


class Transcriber:
    def __init__(self):
        from faster_whisper import WhisperModel

        self.name = config.current().whisper
        self.model = WhisperModel(self.name, device="cpu", compute_type="int8")

    def __call__(self, audio: np.ndarray) -> str:
        segments, _ = self.model.transcribe(
            audio,
            language="en",
            beam_size=1,
            vad_filter=True,  # drops noise that isn't speech
            condition_on_previous_text=False,
        )
        return " ".join(s.text.strip() for s in segments).strip()
