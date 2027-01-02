"""Run with: python -m hey_claude"""

import argparse
import os
import queue
import random
import sys
import threading
import time
from collections.abc import Callable
from functools import partial

import anthropic

from . import config, events, spotify
from .brain import Brain
from .code_brain import CodeBrain
from .events import emit
from .mac_tools import MacTools
from .speech import Speaker
from .wake import extract_command


# Shown in the pill, never spoken, while it waits for a follow-up.
FOLLOW_UPS = ["Anything else?", "What's next?", "Need anything else?", "I'm listening…"]


def run_text(brain: Brain | CodeBrain, speaker: Speaker) -> None:
    print("Type a request. Ctrl+C to quit.")
    while True:
        text = input("> ").strip()
        if text:
            brain.ask(text)
            speaker.wait()


def emit_level(level: float) -> None:
    emit("level", str(level))


def run_voice(
    speaker: Speaker, brain: Brain | CodeBrain | None, typed: queue.Queue[str]
) -> None:
    """The main loop. Without a brain, it only reports what it hears."""
    from .audio import Microphone
    from .transcribe import Transcriber

    emit("status", "loading")
    transcribe = Transcriber()

    def interrupted() -> bool:
        return speaker.closed.is_set() or not typed.empty()

    with Microphone(lambda: speaker.busy, interrupted) as mic:
        emit("status", "listening")
        started, warned = time.monotonic(), False
        spotted = False

        def spot(audio) -> bool:
            """Notice the wake phrase before the sentence is finished."""
            nonlocal spotted
            wake = config.current().wake
            spotted = extract_command(transcribe(audio), wake) is not None
            if spotted:
                speaker.idle = False
                emit("status", "hearing")
            return spotted

        while True:
            speaker.idle = True
            if spotted or speaker.closed.is_set():
                spotted = False
                speaker.closed.clear()
                emit("status", "listening")
            audio = mic.listen(5, spot if brain else None, emit_level if brain else None)
            settings = config.current()
            if settings.whisper != transcribe.name:
                emit("status", "loading")
                transcribe = Transcriber()
                mic.flush()
                emit("status", "listening")
                continue
            command = take(typed)
            if audio is None and not command:
                # macOS sends pure silence when microphone access is off.
                if not warned and mic.peak == 0 and time.monotonic() - started > 5:
                    warned = True
                    emit(
                        "problem",
                        "The microphone is silent. Check System Settings > "
                        "Privacy & Security > Microphone.",
                    )
                continue
            if not command:
                transcript = transcribe(audio)
                command = extract_command(transcript, settings.wake)
                if speaker.closed.is_set():
                    continue  # closed while they were still talking
            if brain is None:
                emit("heard", f"{'WAKE ' if command is not None else ''}{transcript}")
                continue
            if command is None:
                continue
            speaker.idle = False
            speaker.stopped = False
            if not command:
                speaker.chime()
                mic.flush()
                emit("status", "hearing")
                command = hear(mic, transcribe, 8, typed)
            while command and not speaker.closed.is_set():
                emit("you", command)
                emit("status", "thinking")
                speaker.stopped = False
                speaker.first_words = None
                asked = time.monotonic()
                brain.ask(command)
                if speaker.first_words:  # kept in engine.log, to find slow parts
                    took = speaker.first_words - asked
                    print(f"Claude began after {took:.1f} s", file=sys.stderr, flush=True)
                speaker.wait()
                if speaker.closed.is_set():
                    break
                follow_up = config.current().follow_up
                if not follow_up:
                    command = take(typed)
                    continue
                time.sleep(0.2)
                mic.flush()
                emit("follow_up", random.choice(FOLLOW_UPS))
                command = hear(mic, transcribe, follow_up, typed)
            spotted = True  # back to waiting, at the top of the loop


def take(typed: queue.Queue[str]) -> str:
    """The oldest request typed in the pill. Empty if there is none."""
    try:
        return typed.get_nowait()
    except queue.Empty:
        return ""


def hear(mic, transcribe, seconds: float, typed: queue.Queue[str]) -> str:
    """One request, with or without the wake phrase. Empty if none came."""
    audio = mic.listen(seconds, on_level=emit_level)
    if audio is None:
        return take(typed)
    transcript = transcribe(audio)
    command = extract_command(transcript, config.current().wake)
    return transcript if command is None else command


def follow_app(
    speaker: Speaker, start_over: list[Callable[[], None]], typed: queue.Queue[str]
) -> None:
    """Take orders from the app. When it goes away, so do we."""
    for line in sys.stdin:
        if line.strip() == "stop":
            speaker.stop()
        elif line.strip() == "close":
            while take(typed):
                pass
            speaker.closed.set()
            speaker.stop()
        elif line.startswith("ask ") and line[4:].strip():
            typed.put(line[4:].strip())
            if not speaker.idle:
                speaker.stop()  # they've moved on from the answer being read
        elif line.strip() == "new":
            for brain_starts_over in start_over:
                brain_starts_over()
    speaker.stop()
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

    speaker = Speaker()
    start_over: list[Callable[[], None]] = []  # filled in once there is a brain
    typed: queue.Queue[str] = queue.Queue()
    if args.app:
        threading.Thread(
            target=follow_app, args=[speaker, start_over, typed], daemon=True
        ).start()
    try:
        if args.listen_test:
            run_voice(speaker, None, typed)
            return
        if config.current().brain == "code":
            # Claude Code finds music with its own web search.
            brain = CodeBrain(MacTools(speaker.say, find_music=lambda query: {}), speaker.say)
            start_over.append(brain.start_over)
            run_text(brain, speaker) if args.text else run_voice(speaker, brain, typed)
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
            run_voice(speaker, brain, typed)
    except (KeyboardInterrupt, EOFError):
        print("\nBye.")


if __name__ == "__main__":
    main()
