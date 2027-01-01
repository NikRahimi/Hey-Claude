"""Settings, shared with the Mac app through a small JSON file.

The app writes the file. This side only reads it, and picks up changes while
running.
"""

import json
import os
import subprocess
import sys
from dataclasses import dataclass, fields
from pathlib import Path

HOME = Path(
    os.environ.get("HEY_CLAUDE_HOME")
    or Path.home() / "Library/Application Support/Hey Claude"
)
SETTINGS_FILE = HOME / "settings.json"
# Start a fresh conversation after this many seconds of quiet.
FORGET_AFTER_SECONDS = 600


@dataclass(frozen=True)
class Settings:
    wake: str = "hey_claude"  # or "claude", which answers to both
    follow_up: float = 6.0  # seconds; 0 is off
    chime: bool = True
    speaker: str = "builtin"  # or "system" for the Mac's voice, or "elevenlabs"
    builtin_voice: str = "blend"  # one of VOICES in builtin_voice.py
    eleven_voice: str = "AaOhDHYJ1XLZk74lXhdE"  # an ElevenLabs voice id
    voice: str = ""  # a name from `say -v '?'`; empty is the Mac's default
    rate: float = 0.0  # words per minute; 0 is the voice's own speed
    whisper: str = "base.en"  # local speech-to-text model
    model: str = "claude-opus-5-6"
    effort: str = "low"
    tone: str = "friendly"  # or "playful" or "straight"
    name: str = ""  # what to call the user
    about: str = ""  # anything they want Claude to know
    web_search: bool = True
    shortcuts: bool = True


def parse(text: str) -> Settings:
    """Read settings, ignoring anything unknown or of the wrong type."""
    try:
        saved = json.loads(text)
    except ValueError:
        return Settings()
    if not isinstance(saved, dict):
        return Settings()
    good = {}
    for field in fields(Settings):
        value = saved.get(field.name)
        if field.type is float and type(value) is int:
            value = float(value)
        if type(value) is field.type:
            good[field.name] = value
    return Settings(**good)


_cached: tuple[int, Settings] = (-1, Settings())


def current() -> Settings:
    global _cached
    try:
        changed = SETTINGS_FILE.stat().st_mtime_ns
        if changed != _cached[0]:
            _cached = (changed, parse(SETTINGS_FILE.read_text("utf-8")))
    except OSError:
        return Settings()
    return _cached[1]


def request_options() -> dict:
    """The parts of an API request that depend on the chosen model."""
    model = current().model
    options = {"model": model}
    if "haiku" not in model:
        # If a safety check declines by mistake, another model answers.
        # Haiku has no such fallback.
        options["betas"] = ["server-side-fallback-2026-07-01"]
        options["fallbacks"] = "default"
    return options


def keychain_key(service: str = "hey-claude") -> str | None:
    """A key saved by the Mac app, if there is one."""
    if sys.platform != "darwin":
        return None
    found = subprocess.run(
        ["security", "find-generic-password", "-s", service, "-w"],
        capture_output=True,
        text=True,
    )
    return found.stdout.strip() or None
