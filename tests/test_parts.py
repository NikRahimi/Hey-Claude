import sys

import numpy as np
import pytest

from hey_claude import config, mac_tools
from hey_claude.audio import FRAME, SAMPLE_RATE, Microphone, Segmenter, loudness
from hey_claude.mac_tools import SCHEMAS, MacTools, ToolError
from hey_claude.speech import SentenceBuffer, clean_for_speech
from hey_claude.wake import extract_command


def no_music(query):
    return {}


@pytest.mark.parametrize(
    "heard, command",
    [
        ("Hey Claude, what time is it?", "what time is it?"),
        ("hey cloud open Safari", "open Safari"),
        ("Hey, Claude. Set a timer.", "Set a timer."),
        ("Okay Claude", ""),
        ("Hey Claude!", ""),
        ("So anyway. Hey Claude, pause", "pause"),
        ("The cloud is grey today", None),
        ("They claw at the door", None),
        ("Claude Monet painted lilies", None),
        ("Hey Siri, what time is it?", None),
        ("", None),
    ],
)
def test_wake_phrase(heard, command):
    assert extract_command(heard) == command


def frames(seconds, level):
    rng = np.random.default_rng(0)
    for _ in range(int(seconds * SAMPLE_RATE / FRAME)):
        yield rng.normal(0, level, FRAME).astype(np.float32)


def utterances(*parts):
    segmenter = Segmenter()
    out = []
    for seconds, level in parts:
        for frame in frames(seconds, level):
            result = segmenter.push(frame)
            if result is not None:
                out.append(len(result) / SAMPLE_RATE)
    return out


def test_segmenter_splits_on_silence():
    found = utterances((1, 0.001), (1, 0.1), (1, 0.001), (2, 0.1), (1, 0.001))
    assert found == [pytest.approx(2.1, abs=0.2), pytest.approx(3.1, abs=0.2)]


def test_segmenter_ignores_clicks_and_caps_length():
    assert utterances((1, 0.001), (0.06, 0.3), (1, 0.001)) == []
    assert utterances((1, 0.001), (16, 0.1))[0] == pytest.approx(15, abs=0.1)


def test_segmenter_adapts_to_steady_noise():
    segmenter = Segmenter()
    for frame in frames(60, 0.02):
        segmenter.push(frame)
    assert not segmenter.active


def test_sentences_are_released_as_they_finish():
    buffer = SentenceBuffer()
    assert buffer.add("It's 3.5 miles") == []
    assert buffer.add(" away. About an") == ["It's 3.5 miles away."]
    assert buffer.finish() == ["About an"]
    assert buffer.finish() == []


def test_clean_for_speech():
    assert clean_for_speech("**Hi** [there](https://x.com) `you`") == "Hi there you"


def test_every_tool_has_a_method():
    for schema in SCHEMAS:
        assert callable(getattr(MacTools, schema["name"]))


@pytest.mark.parametrize(
    "name, args",
    [
        ("open_url", {"url": "file:///etc/passwd"}),
        ("open_url", {"url": "javascript:alert(1)"}),
        ("set_timer", {"seconds": 0, "label": ""}),
        ("set_volume", {"percent": "50"}),
        ("set_volume", {}),
        ("control_media", {"app": "Finder", "action": "play"}),
        ("run_shortcut", {"name": "--help"}),
        ("announce", {}),
        ("search_spotify", {"query": "nothing matches"}),
        ("play_spotify", {"uri": "spotify:track:madeup"}),
    ],
)
def test_bad_tool_calls_are_rejected(monkeypatch, name, args):
    monkeypatch.setattr(mac_tools, "_run", lambda command: "Good Night")
    with pytest.raises(ToolError):
        MacTools(print, no_music).run(name, args)


def test_values_are_passed_as_arguments(monkeypatch):
    calls = []
    monkeypatch.setattr(mac_tools, "_run", lambda c: calls.append(c) or "")
    nasty = '"} & (do shell script "ls")'
    MacTools(print, no_music).run("add_reminder", {"text": nasty})
    assert calls == [["osascript", "-e", mac_tools._REMINDER, nasty]]


def test_timer_announces():
    import threading

    done = threading.Event()
    heard = []
    MacTools(lambda m: (heard.append(m), done.set()), no_music).run(
        "set_timer", {"seconds": 1, "label": "pasta"}
    )
    assert done.wait(5) and heard == ["Your pasta timer is done."]


def test_plays_only_what_was_found(monkeypatch):
    calls = []
    monkeypatch.setattr(mac_tools, "_run", lambda c: calls.append(c) or "Now playing")
    tools = MacTools(print, lambda query: {"spotify:track:abc": "Pink + White"})
    assert "Pink + White" in tools.run("search_spotify", {"query": "pink white"})
    assert tools.run("play_spotify", {"uri": "spotify:track:abc"}) == "Now playing"
    assert calls[0][-1] == "spotify:track:abc"


@pytest.mark.parametrize(
    "heard, command",
    [
        ("Claude, what time is it?", "what time is it?"),
        ("Claude open Safari", "open Safari"),
        ("Cloud, open Safari", "open Safari"),
        ("Claude.", ""),
        ("Right. Claude, pause", "pause"),
        ("Hey Claude, pause", "pause"),
        ("I asked Claude about it", None),
        ("Cloud storage is full", None),
        ("Claude Monet painted lilies", None),
        ("Claude's answer was good", None),
    ],
)
def test_name_alone_as_wake_phrase(heard, command):
    assert extract_command(heard, "claude") == command


def test_settings_ignore_bad_values():
    parsed = config.parse(
        '{"wake": "claude", "follow_up": 0, "chime": "yes", "voice": 5, "new": 1}'
    )
    assert parsed == config.Settings(wake="claude", follow_up=0.0)
    assert config.parse("not json") == config.parse("[]") == config.Settings()


def test_settings_are_reread_when_saved(monkeypatch, tmp_path):
    import os

    file = tmp_path / "settings.json"
    monkeypatch.setattr(config, "SETTINGS_FILE", file)
    assert config.current() == config.Settings()
    file.write_text('{"model": "claude-haiku-5-5"}')
    os.utime(file, ns=(10**9, 10**9))
    assert config.request_options() == {"model": "claude-haiku-5-5"}
    file.write_text('{"model": "claude-sonnet-5-6"}')
    os.utime(file, ns=(2 * 10**9, 2 * 10**9))
    assert config.request_options()["fallbacks"] == "default"


def test_loudness_follows_the_voice():
    quiet, normal, loud = (loudness(next(frames(1, x))) for x in (0.0005, 0.03, 0.3))
    assert quiet == 0 and 0.4 < normal < 0.8 and loud == 1


@pytest.mark.parametrize("ours", [True, False])
def test_wake_phrase_is_spotted_while_still_talking(ours):
    mic = Microphone(is_muted=lambda: False)
    for part in ((1, 0.001), (4, 0.1), (1, 0.001)):
        for frame in frames(*part):
            mic.frames.put(frame)
    mic.frames.qsize = lambda: 0  # as if the audio were arriving live
    heard, levels = [], []

    def spot(audio):
        heard.append(len(audio) / SAMPLE_RATE)
        return ours

    assert mic.listen(5, spot, levels.append) is not None
    assert heard[0] == pytest.approx(1.0, abs=0.05)
    assert len(heard) == (1 if ours else 3)
    assert bool(levels) == ours


def test_stop_skips_the_rest_of_the_answer(monkeypatch):
    from hey_claude import speech

    said = []
    monkeypatch.setattr(speech, "emit", lambda kind, text: said.append(text))
    speaker = speech.Speaker()
    speaker.enabled = False
    speaker.say("One.")
    speaker.wait()
    speaker.stop()
    speaker.say("Two.")
    speaker.stopped = False
    speaker.say("Three.")
    speaker.wait()
    assert said == ["One.", "Three."]
