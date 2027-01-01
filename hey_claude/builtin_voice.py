"""Claude's built-in voice. It runs on this Mac, with no account and no internet.

The voices are from Kokoro (https://huggingface.co/hexgrad/Kokoro-82M, Apache 2.0) and
are downloaded once: python -m hey_claude.builtin_voice
"""

import ctypes
import hashlib
import re
import shutil
import tarfile
import tempfile
import threading
import unicodedata
import wave
from pathlib import Path

import httpx
import numpy as np

from . import config

NAME = "kokoro-int8-multi-lang-v1_0"
URL = f"https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/{NAME}.tar.bz2"
SHA256 = "986f8279096a8feeba7debbb229c9d878cb52caed46ad53279b2a0557bf121d7"
FILES = {"model.int8.onnx", "voices.bin", "tokens.txt", "lexicon-gb-en.txt"}
FOLDER = config.HOME / "voice" / NAME

SPEAKERS = 54  # in voices.bin
# Must match BuiltInVoice in app/SettingsView.swift. The blend is half George and half
# Michael, who is American. It replaces a voice that isn't offered here.
VOICES = {"blend": 19, "george": 26, "fable": 25, "daniel": 24, "lewis": 27, "emma": 21}
BLEND, GEORGE, MICHAEL = 19, 26, 16


class Unavailable(Exception):
    """Says, in words for the user, why this voice can't speak right now."""


def speed(rate: float) -> float:
    """Turn the words-per-minute setting into a multiple of the normal speed."""
    return min(1.4, max(0.7, round(rate / 180, 2))) if rate else 1.0


# --- The download ---


def is_installed() -> bool:
    return all((FOLDER / name).is_file() for name in FILES)


def install() -> None:
    """Download the voices, check them, and put them in place in one go."""
    if is_installed():
        return
    FOLDER.parent.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="new-", dir=FOLDER.parent))
    try:
        archive = work / "archive"
        digest = hashlib.sha256()
        with httpx.stream("GET", URL, follow_redirects=True, timeout=30) as response:
            response.raise_for_status()
            with archive.open("wb") as file:
                for chunk in response.iter_bytes(1 << 20):
                    digest.update(chunk)
                    file.write(chunk)
        if digest.hexdigest() != SHA256:
            raise OSError("the voice download was damaged")
        ready = work / "ready"
        ready.mkdir()
        unpack(archive, ready)
        blend(ready / "voices.bin")
        if FOLDER.exists():
            shutil.rmtree(FOLDER)
        ready.rename(FOLDER)
    finally:
        shutil.rmtree(work, ignore_errors=True)


def unpack(archive: Path, into: Path) -> None:
    """Take only the files we need, by name, wherever the archive says to put them."""
    with tarfile.open(archive, "r|bz2") as tar:
        for member in tar:
            name = member.name.rsplit("/", 1)[-1]
            if member.isfile() and name in FILES and member.name.count("/") == 1:
                with (into / name).open("wb") as file:
                    shutil.copyfileobj(tar.extractfile(member), file)
    if missing := FILES - {path.name for path in into.iterdir()}:
        raise OSError(f"the voice download is missing {', '.join(sorted(missing))}")


def blend(file: Path) -> None:
    voices = np.fromfile(file, np.float32).reshape(SPEAKERS, -1)
    voices[BLEND] = (voices[GEORGE] + voices[MICHAEL]) / 2
    voices.tofile(file)


# --- From words to sounds ---

_PAUSE = re.compile(r"([,.;:!?…]+(?=\s|$)|\s[—–-]+\s|—)")
_TITLES = re.compile(r"\b(Dr|Mr|Mrs|Ms|St|Prof|vs)\.(?=\s)")
_MONEY = re.compile(r"([$£€])(\d[\d,]*)(?:\.(\d\d))?(?!\d)(\s(?:thousand|million|billion|trillion))?")
_CURRENCY = {"$": "dollar", "£": "pound", "€": "euro"}
# eSpeak's symbols on the left, and the ones Kokoro learned on the right, in order.
_SYMBOLS = [
    ("ʔˌn\u0329", "tn"), ("ʔn\u0329", "tn"), ("ʔn", "tn"), ("ʔ", "t"),
    ("a^ɪ", "I"), ("a^ʊ", "W"), ("d^ʒ", "ʤ"), ("e^ɪ", "A"), ("t^ʃ", "ʧ"),
    ("ɔ^ɪ", "Y"), ("ə^l", "ᵊl"), ("e^ə", "ɛː"), ("i^ə", "ɪə"), ("iə", "ɪə"),
    ("ə^ʊ", "Q"), ("o^ʊ", "Q"), ("^", ""), ("e", "A"), ("ʲo", "jo"), ("ʲə", "jə"),
    ("ʲ", ""), ("ɚ", "əɹ"), ("r", "ɹ"), ("x", "k"), ("ç", "k"), ("ɐ", "ə"),
    ("ɬ", "l"), ("\u0303", ""), ("\u0329", ""),
]  # fmt: skip


def tidy(text: str) -> str:
    """Write out what would be read wrongly, and drop what can't be read."""

    def money(match: re.Match) -> str:
        sign, whole, cents, scale = match.groups()
        unit = _CURRENCY[sign] + ("" if whole == "1" and not scale else "s")
        return f"{whole}{scale or ''} {unit}" + (f" {int(cents)}" if cents and int(cents) else "")

    text = _MONEY.sub(money, text)
    text = _TITLES.sub(r"\1", text)
    text = re.sub(r"°\s?[FC]?\b|°", " degrees", text)
    return "".join(c for c in text if unicodedata.category(c) not in ("So", "Sk", "Cf"))


class Pronouncer:
    """Sounds out any word, so names are never skipped. Uses the eSpeak NG library."""

    def __init__(self):
        import espeakng_loader

        self.library = ctypes.CDLL(espeakng_loader.get_library_path())
        self.library.espeak_TextToPhonemes.restype = ctypes.c_char_p
        self.library.espeak_TextToPhonemes.argtypes = [
            ctypes.POINTER(ctypes.c_char_p), ctypes.c_int, ctypes.c_int,
        ]  # fmt: skip
        data = str(espeakng_loader.get_data_path()).encode()
        no_exit = 0x8000  # report problems instead of ending the whole program
        if self.library.espeak_Initialize(2, 0, data, no_exit) < 0:
            raise OSError("eSpeak couldn't start")
        if self.library.espeak_SetVoiceByName(b"gmw/en") != 0:  # British English
            raise OSError("eSpeak has no British English")

    def __call__(self, text: str) -> str:
        sounds = ""
        for piece in _PAUSE.split(tidy(text)):
            if _PAUSE.fullmatch(piece):
                mark = piece.strip()[0]
                sounds = sounds.rstrip() + ("," if mark in "—–-" else mark) + " "
            elif piece.strip(" \t\"'()[]“”‘’"):
                sounds += self._sound_out(piece)
        return sounds.strip()

    def _sound_out(self, words: str) -> str:
        utf8, ipa_joined_by_caret = 1, (ord("^") << 8) | 0x82
        rest, heard = ctypes.c_char_p(words.encode()), []
        while rest.value:
            part = self.library.espeak_TextToPhonemes(
                ctypes.byref(rest), utf8, ipa_joined_by_caret
            )
            heard.append((part or b"").decode())
        sounds = re.sub("(\\S)\u0329", r"ᵊ\1", " ".join(heard))
        for theirs, ours in _SYMBOLS:
            sounds = sounds.replace(theirs, ours)
        return sounds


# --- Speaking ---


class BuiltInVoice:
    def __init__(self):
        self.lock = threading.Lock()  # it makes one sentence at a time
        self.model = None
        self.downloading = False
        self.reported = ""

    def prepare(self) -> None:
        """Load the voice early, so the first answer isn't held up."""
        try:
            with self.lock:
                self._load()
        except Unavailable:
            pass  # it's reported if the voice is needed

    def fetch(self, text: str, before: str = "") -> Path:
        """Turn text into a sound file, which the caller deletes."""
        settings = config.current()
        try:
            with self.lock:
                self._load()
                samples, rate = self._make(text, settings)
        except Unavailable as problem:
            already, self.reported = self.reported == str(problem), str(problem)
            raise Unavailable("" if already else str(problem)) from None
        self.reported = ""
        with tempfile.NamedTemporaryFile(
            prefix="hey-claude-", suffix=".wav", delete=False
        ) as file:
            with wave.open(file, "wb") as sound:
                sound.setparams((1, 2, rate, 0, "NONE", ""))
                sound.writeframes((samples * 32767).astype("<i2").tobytes())
        return Path(file.name)

    def _make(self, text: str, settings: config.Settings) -> tuple[np.ndarray, int]:
        import sherpa_onnx

        options = sherpa_onnx.GenerationConfig()
        options.sid = VOICES.get(settings.builtin_voice, BLEND)
        options.speed = speed(settings.rate)
        sounds = [c for c in self.pronounce(text) if c in self.known]
        options.phoneme_codepoints = [[ord(c) for c in sounds]]
        if not any(c.isalpha() for c in sounds):
            return np.zeros(1, np.float32), 24000
        made = self.model.generate("", options)
        samples = np.asarray(made.samples, np.float32)
        if not samples.size:
            raise Unavailable("the built-in voice couldn't say that")
        # Even out the volume, without distorting the loudest moments.
        average, peak = np.sqrt(np.mean(samples**2)), np.abs(samples).max()
        return samples * min(0.1 / max(average, 1e-4), 0.95 / max(peak, 1e-4)), made.sample_rate

    def _load(self) -> None:
        if self.model:
            return
        if not is_installed():
            if not self.downloading:
                self.downloading = True
                threading.Thread(target=self._download, daemon=True).start()
            raise Unavailable("the built-in voice is still downloading")
        try:
            import sherpa_onnx

            self.pronounce = Pronouncer()
            tokens = (FOLDER / "tokens.txt").read_text("utf-8")
            self.known = {line[0] for line in tokens.splitlines() if line}
            kokoro = sherpa_onnx.OfflineTtsKokoroModelConfig(
                model=str(FOLDER / "model.int8.onnx"),
                voices=str(FOLDER / "voices.bin"),
                tokens=str(FOLDER / "tokens.txt"),
                lexicon=str(FOLDER / "lexicon-gb-en.txt"),
            )
            self.model = sherpa_onnx.OfflineTts(
                sherpa_onnx.OfflineTtsConfig(
                    model=sherpa_onnx.OfflineTtsModelConfig(kokoro=kokoro, num_threads=4)
                )
            )
        except (ImportError, OSError, RuntimeError, ValueError) as error:
            raise Unavailable(f"the built-in voice couldn't start ({error})") from None

    def _download(self) -> None:
        try:
            install()
        except (OSError, httpx.HTTPError, tarfile.TarError):
            pass  # the next sentence tries again
        finally:
            self.downloading = False


if __name__ == "__main__":
    install()
