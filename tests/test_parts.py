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
        ("set_timer", {"seconds": 0, "message": ""}),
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
        "set_timer", {"seconds": 1, "message": "Pasta time!"}
    )
    assert done.wait(5) and heard == ["Pasta time!"]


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


@pytest.fixture
def eleven(monkeypatch):
    """A Speaker that talks to a fake ElevenLabs, and notes what it would play."""
    import threading

    import fake_elevenlabs
    from hey_claude import config, elevenlabs, speech

    server = fake_elevenlabs.make()
    threading.Thread(target=server.serve_forever, daemon=True).start()
    monkeypatch.setattr(elevenlabs, "URL", f"http://127.0.0.1:{server.server_port}")
    mine = config.Settings(speaker="elevenlabs", eleven_voice="voice0001", rate=260.0)
    monkeypatch.setattr(config, "current", lambda: mine)
    monkeypatch.setattr(config, "keychain_key", lambda service: fake_elevenlabs.KEY)
    server.events, server.played = [], []
    monkeypatch.setattr(speech, "emit", lambda kind, text: server.events.append((kind, text)))

    def play(self, command, text=""):
        from pathlib import Path

        if command[0] == "afplay":
            server.file = Path(command[1])
            text = server.file.read_bytes()
        server.played.append((command[0], text))
        return True

    monkeypatch.setattr(speech.Speaker, "_play", play)
    server.speaker = speech.Speaker()
    server.speaker.enabled = True
    yield server
    server.shutdown()


def test_elevenlabs_speaks_in_order(eleven):
    eleven.speaker.say("One.")
    eleven.speaker.say("Two.")
    eleven.speaker.wait()
    assert eleven.played == [("afplay", b"sound")] * 2
    assert eleven.events == [("claude", "One."), ("claude", "Two.")]
    path, key, _ = eleven.requests[0]
    assert path.startswith("/v1/text-to-speech/voice0001/stream") and key.startswith("sk_")
    assert {body["text"] for _, _, body in eleven.requests} == {"One.", "Two."}
    assert eleven.requests[0][2]["voice_settings"] == {"speed": 1.2}
    assert not eleven.file.exists()


def test_mac_voice_takes_over_and_says_why_once(eleven):
    eleven.answer = (401, b'{"detail": {"status": "quota_exceeded"}}')
    for text in ("One.", "Two.", "Three."):
        eleven.speaker.say(text)
    eleven.speaker.wait()
    assert eleven.played == [("say", "One."), ("say", "Two."), ("say", "Three.")]
    problems = [text for kind, text in eleven.events if kind == "problem"]
    assert problems == ["Using the Mac voice for now: ElevenLabs is out of credits."]


def test_mac_voice_takes_over_when_offline(eleven, monkeypatch):
    from hey_claude import elevenlabs

    monkeypatch.setattr(elevenlabs, "URL", "http://127.0.0.1:9")
    eleven.speaker.say("Hello.")
    eleven.speaker.wait()
    assert eleven.played == [("say", "Hello.")]


@pytest.fixture(scope="module")
def pronounce():
    from hey_claude.builtin_voice import Pronouncer

    return Pronouncer()


def test_built_in_voice_says_every_word(pronounce):
    said = pronounce("Playing Bohemian Rhapsody by Zylofranz, from Nik's playlist.")
    assert len(said.split()) == 8 and "nˈɪks" in said and said.endswith(".")
    assert pronounce("Beyoncé (live) — “Halo”!").endswith("!")
    assert pronounce("👍 ") == ""


def test_built_in_voice_uses_only_sounds_it_knows(pronounce):
    # Kokoro's own list, from tokens.txt.
    known = set(";:,.!?—…\"()“” AIOQSTWYᵊabcdefhijklmnopqrstuvwxyzɑɐɒæβɔɕçɖðʤəɚɛɜɟɡɥɨɪʝɯ"
                "ɰŋɳɲɴøɸθœɹɾɻʁɽʂʃʈʧʊʋʌɣɤχʎʒʔˈˌː")
    text = (
        "The better bottle of water, button and all, isn't here; there are chairs, poor boys, "
        "joyful churches, loud bird songs, little fires, a tour & 25% off. Is 9:30 PM OK? "
        "Loch Ness, Llanelli, Señor Muñoz, naïve façade, uh-oh, GPT-5, NASA, 3.5 km."
    )
    assert not set(pronounce(text)) - known


@pytest.mark.parametrize(
    "written, spoken",
    [
        ("It costs $4.50.", "It costs 4 dollars 50."),
        ("$1 or £1,200", "1 dollar or 1,200 pounds"),
        ("about $3.5 billion", "about $3.5 billion"),
        ("€2 million", "2 million euros"),
        ("Dr. Smith vs. Mr. Lee", "Dr Smith vs Mr Lee"),
        ("It's 38°F, or 3 °C.", "It's 38 degrees, or 3 degrees."),
        ("Done! 🎉", "Done! "),
    ],
)
def test_built_in_voice_reads_signs(written, spoken):
    from hey_claude.builtin_voice import tidy

    assert tidy(written) == spoken


def make_archive(path, names):
    import io
    import tarfile

    with tarfile.open(path, "w:bz2") as tar:
        for name in names:
            data = bytes(54 * 4 * 2) if name.endswith("voices.bin") else b"x"
            info = tarfile.TarInfo(name)
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
    return path.read_bytes()


@pytest.mark.parametrize("problem", [None, "damaged", "missing"])
def test_voice_download(tmp_path, monkeypatch, problem):
    import contextlib
    import hashlib

    import httpx
    from hey_claude import builtin_voice as b

    names = [f"kokoro/{name}" for name in b.FILES] + ["kokoro/other", "kokoro/deep/tokens.txt"]
    if problem == "missing":
        names.remove("kokoro/tokens.txt")
    data = make_archive(tmp_path / "a", names)

    @contextlib.contextmanager
    def stream(*_, **__):
        yield httpx.Response(200, content=data, request=httpx.Request("GET", b.URL))

    monkeypatch.setattr(b.httpx, "stream", stream)
    monkeypatch.setattr(b, "FOLDER", tmp_path / "voice" / "kokoro")
    if problem != "damaged":
        monkeypatch.setattr(b, "SHA256", hashlib.sha256(data).hexdigest())
    if problem:
        with pytest.raises(OSError, match=problem):
            b.install()
        assert not b.is_installed()
    else:
        b.install()
        assert b.is_installed()
        assert {p.name for p in b.FOLDER.iterdir()} == b.FILES
    assert len(list((tmp_path / "voice").iterdir())) == (0 if problem else 1)


def test_blend_is_half_of_each(tmp_path):
    import numpy as np
    from hey_claude import builtin_voice as b

    voices = np.arange(b.SPEAKERS * 3, dtype=np.float32).reshape(b.SPEAKERS, 3)
    voices.tofile(tmp_path / "v")
    b.blend(tmp_path / "v")
    after = np.fromfile(tmp_path / "v", np.float32).reshape(b.SPEAKERS, 3)
    assert (after[b.BLEND] == (voices[26] + voices[16]) / 2).all()
    assert (np.delete(after, b.BLEND, 0) == np.delete(voices, b.BLEND, 0)).all()


def test_mac_voice_fills_in_while_the_voice_downloads(eleven, monkeypatch, tmp_path):
    from hey_claude import builtin_voice, config

    mine = config.Settings()  # the built-in voice is the default
    monkeypatch.setattr(config, "current", lambda: mine)
    monkeypatch.setattr(builtin_voice, "FOLDER", tmp_path / "none")
    monkeypatch.setattr(builtin_voice, "install", lambda: None)
    for text in ("One.", "Two."):
        eleven.speaker.say(text)
    eleven.speaker.wait()
    assert eleven.played == [("say", "One."), ("say", "Two.")]
    problems = [text for kind, text in eleven.events if kind == "problem"]
    assert problems == ["Using the Mac voice for now: the built-in voice is still downloading."]


def test_app_and_engine_agree_on_voices():
    import re
    from pathlib import Path

    from hey_claude import builtin_voice, config

    app = Path(__file__).parents[1] / "app"
    listed = re.findall(r'BuiltInVoice\(id: "(\w+)"', (app / "SettingsView.swift").read_text("utf-8"))
    assert set(listed) == set(builtin_voice.VOICES)
    assert {p.stem for p in (app / "voices").glob("*.mp3")} == set(listed)
    assert config.Settings().builtin_voice in listed
