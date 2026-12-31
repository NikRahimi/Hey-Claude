"""Find "Hey Claude" in a transcript, allowing for common mishearings."""

import re

# Speech-to-text often writes "Claude" as one of these.
_NAME = r"(?:claude|claud|clawed|cloud|clod|claw|klaud|klaude|clyde|quad|clawd)"
_WAKE = re.compile(
    rf"\b(?:hey|hay|hi|ok|okay|a)[\s,.!]+{_NAME}\b[\s,.!?:;-]*", re.IGNORECASE
)


def extract_command(transcript: str) -> str | None:
    """Return the words after the wake phrase.

    None means the wake phrase was not said. An empty string means it was said
    with nothing after it.
    """
    match = _WAKE.search(transcript)
    if match is None:
        return None
    return transcript[match.end():].strip()
