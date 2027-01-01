"""Reports what is happening, to a person in Terminal or to the Mac app."""

import json
import threading

for_app = False  # when True, print one JSON object per line
_lock = threading.Lock()


def emit(kind: str, text: str) -> None:
    """kind is status, level, you, claude, action, heard, follow_up,
    download, session or problem."""
    with _lock:
        if for_app:
            print(json.dumps({"kind": kind, "text": text}), flush=True)
        else:
            print(f"{kind}: {text}", flush=True)
