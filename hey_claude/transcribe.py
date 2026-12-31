"""On-device speech-to-text. Audio never leaves the computer."""

from importlib.util import find_spec

import numpy as np

from . import config


class Transcriber:
    def __init__(self):
        from faster_whisper import WhisperModel

        self.name = config.current().whisper
        self.model = WhisperModel(self.name, device="cpu", compute_type="int8")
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
