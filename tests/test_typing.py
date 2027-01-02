"""Requests typed in the pill, instead of spoken."""

import io
import os
import queue

import numpy as np
import pytest

from hey_claude import __main__ as app
from hey_claude import audio, config, transcribe


class Done(Exception):
    pass


class Mic(audio.Microphone):
    def __enter__(self):
        return self

    def __exit__(self, *_):
        pass


class Transcriber:
    name = config.Settings().whisper


def set_up(monkeypatch, follow_up):
    monkeypatch.setattr(config, "current", lambda: config.Settings(follow_up=follow_up))
    monkeypatch.setattr(audio, "Microphone", Mic)
    monkeypatch.setattr(transcribe, "Transcriber", Transcriber)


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

    set_up(monkeypatch, follow_up)
    speaker = app.Speaker()
    typed.put("first")
    with pytest.raises(Done):
        app.run_voice(speaker, Brain(), typed)
    assert asked == ["first", "second"]


def test_listening_stops_at_once_for_typing():
    mic = audio.Microphone(lambda: False, lambda: True)
    mic.frames.put(np.zeros(audio.FRAME, np.float32))
    assert mic.listen(60) is None


def test_closing_the_pill_ends_the_conversation(monkeypatch):
    """No follow-up is listened for, and the next request still works."""
    typed = queue.Queue()
    speaker = app.Speaker()
    events = []

    class Brain:
        def ask(self, text):
            events.append(text)
            if text == "second":
                raise Done
            monkeypatch.setattr(app.sys, "stdin", io.StringIO("ask never\nclose\n"))
            monkeypatch.setattr(os, "_exit", lambda _: None)
            app.follow_app(speaker, [], typed)
            assert speaker.stopped

    def emit(kind, text):
        events.append(kind if kind == "follow_up" else text)
        if text == "listening" and "first" in events:
            typed.put("second")

    set_up(monkeypatch, 6.0)
    monkeypatch.setattr(app, "emit", emit)
    typed.put("first")
    with pytest.raises(Done):
        app.run_voice(speaker, Brain(), typed)
    assert "never" not in events and "follow_up" not in events
    assert events[-1] == "second"
