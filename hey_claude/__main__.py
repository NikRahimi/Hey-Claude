"""Run with: python -m hey_claude"""

import argparse
import time
from functools import partial

import anthropic

from . import config, spotify
from .brain import Brain
from .mac_tools import MacTools
from .speech import Speaker
from .wake import extract_command


def run_text(brain: Brain, speaker: Speaker) -> None:
    print("Type a request. Ctrl+C to quit.")
    while True:
        text = input("You: ").strip()
        if text:
            brain.ask(text)
            speaker.wait()


def run_voice(speaker: Speaker, brain: Brain | None) -> None:
    """The main loop. Without a brain, it only prints what it hears."""
    from .audio import Microphone
    from .transcribe import Transcriber

    print("Loading speech recognition (downloads once, about 150 MB)...")
    transcribe = Transcriber()

    with Microphone(is_muted=lambda: speaker.busy) as mic:
        print('Listening. Say "Hey Claude". Ctrl+C to quit.', flush=True)
        started, warned = time.monotonic(), False
        while True:
            audio = mic.listen(timeout=5)
            if audio is None:
                # macOS sends pure silence when microphone access is off.
                if not warned and mic.peak == 0 and time.monotonic() - started > 5:
                    warned = True
                    print(
                        "The microphone is silent. Allow your terminal app in "
                        "System Settings > Privacy & Security > Microphone, "
                        "then quit and reopen it."
                    )
                continue
            transcript = transcribe(audio)
            command = extract_command(transcript)
            if brain is None:
                mark = "WAKE " if command is not None else "     "
                print(f"{mark}{transcript!r}", flush=True)
                continue
            if command is None:
                continue
            if not command:
                speaker.chime()
                mic.flush()
                command = hear(mic, transcribe, 8)
            while command:
                print(f"You: {command}", flush=True)
                brain.ask(command)
                speaker.wait()
                time.sleep(0.2)
                mic.flush()
                command = hear(mic, transcribe, config.FOLLOW_UP_SECONDS)


def hear(mic, transcribe, seconds: float) -> str:
    """One request, with or without the wake phrase. Empty if none came."""
    if seconds <= 0:
        return ""
    audio = mic.listen(timeout=seconds)
    if audio is None:
        return ""
    transcript = transcribe(audio)
    command = extract_command(transcript)
    return transcript if command is None else command


def main() -> None:
    parser = argparse.ArgumentParser(prog="hey_claude")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--text", action="store_true", help="type instead of talking")
    mode.add_argument(
        "--listen-test",
        action="store_true",
        help="only print what is heard; never contacts Claude",
    )
    args = parser.parse_args()

    speaker = Speaker()
    try:
        if args.listen_test:
            run_voice(speaker, None)
            return
        client = anthropic.Anthropic(timeout=60.0)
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
