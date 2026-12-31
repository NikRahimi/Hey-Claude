"""Run with: python -m hey_claude"""

import argparse
import os
import sys
import threading
import time
from functools import partial

import anthropic

from . import config, events, spotify
from .brain import Brain
from .events import emit
from .mac_tools import MacTools
from .speech import Speaker
from .wake import extract_command


def run_text(brain: Brain, speaker: Speaker) -> None:
    print("Type a request. Ctrl+C to quit.")
    while True:
        text = input("> ").strip()
        if text:
            brain.ask(text)
            speaker.wait()


def run_voice(speaker: Speaker, brain: Brain | None) -> None:
    """The main loop. Without a brain, it only reports what it hears."""
    from .audio import Microphone
    from .transcribe import Transcriber

    emit("status", "loading")
    transcribe = Transcriber()

    with Microphone(is_muted=lambda: speaker.busy) as mic:
        emit("status", "listening")
        started, warned = time.monotonic(), False
        while True:
            audio = mic.listen(timeout=5)
            settings = config.current()
            if settings.whisper != transcribe.name:
                emit("status", "loading")
                transcribe = Transcriber()
                mic.flush()
                emit("status", "listening")
                continue
            if audio is None:
                # macOS sends pure silence when microphone access is off.
                if not warned and mic.peak == 0 and time.monotonic() - started > 5:
                    warned = True
                    emit(
                        "problem",
                        "The microphone is silent. Check System Settings > "
                        "Privacy & Security > Microphone.",
                    )
                continue
            transcript = transcribe(audio)
            command = extract_command(transcript, settings.wake)
            if brain is None:
                emit("heard", f"{'WAKE ' if command is not None else ''}{transcript}")
                continue
            if command is None:
                continue
            if not command:
                speaker.chime()
                mic.flush()
                emit("status", "hearing")
                command = hear(mic, transcribe, 8)
            while command:
                emit("you", command)
                emit("status", "thinking")
                brain.ask(command)
                speaker.wait()
                time.sleep(0.2)
                mic.flush()
                emit("status", "hearing")
                command = hear(mic, transcribe, config.current().follow_up)
            emit("status", "listening")


def hear(mic, transcribe, seconds: float) -> str:
    """One request, with or without the wake phrase. Empty if none came."""
    if seconds <= 0:
        return ""
    audio = mic.listen(timeout=seconds)
    if audio is None:
        return ""
    transcript = transcribe(audio)
    command = extract_command(transcript, config.current().wake)
    return transcript if command is None else command


def quit_with_app() -> None:
    """The app holds our input open. When it goes away, so do we."""
    sys.stdin.buffer.read()
    os._exit(0)


def main() -> None:
    parser = argparse.ArgumentParser(prog="hey_claude")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--text", action="store_true", help="type instead of talking")
    mode.add_argument(
        "--listen-test",
        action="store_true",
        help="only print what is heard; never contacts Claude",
    )
    mode.add_argument("--app", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()

    if args.app:
        events.for_app = True
        threading.Thread(target=quit_with_app, daemon=True).start()

    speaker = Speaker()
    try:
        if args.listen_test:
            run_voice(speaker, None)
            return
        # Without a key, the SDK looks for ANTHROPIC_API_KEY or `ant auth login`.
        key = None
        if not os.environ.get("ANTHROPIC_API_KEY"):
            key = config.keychain_key()
        client = anthropic.Anthropic(api_key=key, timeout=60.0)
        tools = MacTools(speaker.say, find_music=partial(spotify.search, client))
        brain = Brain(client, tools, speaker.say)
        if args.text:
            run_text(brain, speaker)
        else:
            run_voice(speaker, brain)
    except (KeyboardInterrupt, EOFError):
        print("\nBye.")


if __name__ == "__main__":
    main()
