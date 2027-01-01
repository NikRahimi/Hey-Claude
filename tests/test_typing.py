"""Requests typed in the pill, instead of spoken."""

import queue

import numpy as np
import pytest

from hey_claude import __main__ as app
from hey_claude import audio, config, transcribe


class Done(Exception):
    pass


@pytest.mark.parametrize("follow_up", [0.0, 6.0])
def test_typed_requests_are_answered_in_order(monkeypatch, follow_up):
    typed = queue.Queue()
    asked = []

    class Brain:
        def ask(self, text):
            asked.append(text)
            if text == "first":
                typed.put("second")  # typed while it answers
            else:
                raise Done

    class Mic(audio.Microphone):
        def __enter__(self):
            return self

        def __exit__(self, *_):
            pass

    class Transcriber:
        name = config.Settings().whisper

    monkeypatch.setattr(config, "current", lambda: config.Settings(follow_up=follow_up))
    monkeypatch.setattr(audio, "Microphone", Mic)
    monkeypatch.setattr(transcribe, "Transcriber", Transcriber)
    speaker = app.Speaker()
    typed.put("first")
    with pytest.raises(Done):
        app.run_voice(speaker, Brain(), typed)
    assert asked == ["first", "second"]


def test_listening_stops_at_once_for_typing():
    mic = audio.Microphone(lambda: False, lambda: True)
    mic.frames.put(np.zeros(audio.FRAME, np.float32))
    assert mic.listen(60) is None
