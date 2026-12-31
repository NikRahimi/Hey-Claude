"""Find the wake phrase in a transcript, allowing for common mishearings."""

import re

# Speech-to-text often writes "Claude" as one of these.
_NAME = r"(?:claude|claud|clawed|cloud|clod|claw|klaud|klaude|clyde|quad|clawd)"
_REST = r"[\s,.!?:;-]*"
_HEY_CLAUDE = re.compile(
    rf"\b(?:hey|hay|hi|ok|okay|a)[\s,.!]+{_NAME}\b{_REST}", re.IGNORECASE
)
# The name alone is easier to say by accident. It only counts at the start of a
# sentence, and "cloud" only with a pause after it.
_CLAUDE = re.compile(
    r"(?:^|(?<=[.!?]\s))\W*"
    r"(?:(?:claude|claud|clawed|klaud|klaude|clawd)\b(?!'s|\s+(?:monet|debussy))"
    rf"|(?:cloud|clod)(?=[,.!?]|$)){_REST}",
    re.IGNORECASE,
)


def extract_command(transcript: str, wake: str = "hey_claude") -> str | None:
    """Return the words after the wake phrase.

    None means the wake phrase was not said. An empty string means it was said
    with nothing after it.
    """
    match = _HEY_CLAUDE.search(transcript)
    if match is None and wake == "claude":
        match = _CLAUDE.search(transcript)
    if match is None:
        return None
    return transcript[match.end():].strip()
