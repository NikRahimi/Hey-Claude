"""Lifelike voices from ElevenLabs. Used only if the user picks them."""

import re
import tempfile
import threading
import time
from pathlib import Path

import httpx

from . import config

URL = "https://api.elevenlabs.io"
MODEL = "eleven_flash_v2_5"  # their fast model, made for conversation
RETRY_AFTER = 60  # seconds to use the Mac voice for, after a problem


class Unavailable(Exception):
    """Says, in words for the user, why ElevenLabs can't speak right now."""


def explain(status: int, body: str) -> str:
    if "quota" in body or "credit" in body:
        return "ElevenLabs is out of credits"
    if "missing_permissions" in body:
        return "the ElevenLabs key needs Text to Speech access"
    if status == 401:
        return "the ElevenLabs key isn't working"
    if status == 402:
        return "this ElevenLabs voice needs a paid plan"
    if status == 404:
        return "that ElevenLabs voice wasn't found"
    if status == 429:
        return "ElevenLabs is busy"
    return f"ElevenLabs returned error {status}"


def speed(rate: float) -> float:
    """Turn the words-per-minute setting into theirs, which goes from 0.7 to 1.2."""
    return min(1.2, max(0.7, round(rate / 180, 2))) if rate else 1.0


class ElevenLabs:
    def __init__(self):
        # (connect quickly or give up, so that the Mac voice can take over)
        self.client = httpx.Client(timeout=httpx.Timeout(10, connect=3))
        self.lock = threading.Lock()
        self.key: str | None = None
        self.resting_until = 0.0

    def fetch(self, text: str, before: str = "") -> Path:
        """Turn text into a sound file, which the caller deletes."""
        settings = config.current()
        with self.lock:
            if time.monotonic() < self.resting_until:
                raise Unavailable("")  # the reason was already given
            self.key = self.key or config.keychain_key("hey-claude-elevenlabs")
        try:
            if not self.key:
                raise Unavailable("no ElevenLabs key is saved")
            if not re.fullmatch(r"[A-Za-z0-9]{8,64}", settings.eleven_voice):
                raise Unavailable("no ElevenLabs voice is picked")
            body = {
                "text": text,
                "model_id": MODEL,
                "voice_settings": {"speed": speed(settings.rate)},
            }
            if before:  # keeps the tone steady from one sentence to the next
                body["previous_text"] = before
            try:
                response = self.client.post(
                    f"{URL}/v1/text-to-speech/{settings.eleven_voice}/stream",
                    params={"output_format": "mp3_44100_128"},
                    headers={"xi-api-key": self.key},
                    json=body,
                )
            except httpx.HTTPError:
                raise Unavailable("ElevenLabs couldn't be reached") from None
            if response.status_code != 200:
                raise Unavailable(explain(response.status_code, response.text))
        except Unavailable:
            with self.lock:
                already = time.monotonic() < self.resting_until
                self.resting_until = time.monotonic() + RETRY_AFTER
                self.key = None  # it may have been changed
            if already:
                raise Unavailable("") from None
            raise
        with tempfile.NamedTemporaryFile(
            prefix="hey-claude-", suffix=".mp3", delete=False
        ) as file:
            file.write(response.content)
        return Path(file.name)
