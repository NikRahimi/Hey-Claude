"""Settings. Override any of them with an environment variable."""

import os

MODEL = os.environ.get("HEY_CLAUDE_MODEL", "claude-opus-5-6")
# low = fastest replies. medium or high = more careful, slower.
EFFORT = os.environ.get("HEY_CLAUDE_EFFORT", "low")
# Local speech-to-text model. tiny.en is faster, small.en is more accurate.
WHISPER_MODEL = os.environ.get("HEY_CLAUDE_WHISPER", "base.en")
# A voice name from `say -v '?'`. Empty means the Mac's own default voice.
VOICE = os.environ.get("HEY_CLAUDE_VOICE", "")
# After a reply, keep listening this long without needing "Hey Claude" again.
FOLLOW_UP_SECONDS = float(os.environ.get("HEY_CLAUDE_FOLLOW_UP", "6"))
# Start a fresh conversation after this much silence.
FORGET_AFTER_SECONDS = float(os.environ.get("HEY_CLAUDE_FORGET_AFTER", "600"))
