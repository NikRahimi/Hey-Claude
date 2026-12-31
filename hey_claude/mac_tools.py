"""What Claude may do on this Mac.

This is a short fixed list on purpose: there is no shell access, no file
access and no way to send messages. Values from Claude are always passed as
separate arguments, never pasted into a script.
"""

import subprocess
import threading
from collections.abc import Callable
from urllib.parse import urlparse

_VOLUME = "on run argv\nset volume output volume (item 1 of argv as integer)\nend run"
_REMINDER = """on run argv
tell application "Reminders" to make new reminder with properties {name:(item 1 of argv)}
end run"""
_PLAY_SPOTIFY = """on run argv
set wanted to item 1 of argv
if application "Spotify" is not running then
    tell application "Spotify" to launch
    delay 4
end if
tell application "Spotify"
    play track wanted
    delay 1.5
    try
        return "Now playing: " & (name of current track) & " by " & (artist of current track)
    end try
end tell
return "Started, but Spotify did not say what is playing"
end run"""
_MEDIA = {
    (app, action): f'tell application "{app}" to {command}'
    for app in ("Music", "Spotify")
    for action, command in {
        "play": "play",
        "pause": "pause",
        "next": "next track",
        "previous": "previous track",
    }.items()
}


def _tool(name: str, description: str, /, **properties: dict) -> dict:
    return {
        "name": name,
        "description": description,
        "input_schema": {
            "type": "object",
            "properties": properties,
            "required": list(properties),
            "additionalProperties": False,
        },
    }


SCHEMAS = [
    _tool(
        "open_app",
        "Open or switch to a Mac app.",
        name={"type": "string", "description": "App name, such as Safari"},
    ),
    _tool(
        "open_url",
        "Open a web page in the user's browser. Only when they ask to see a page.",
        url={"type": "string", "description": "Full http or https address"},
    ),
    _tool(
        "set_volume",
        "Set the Mac's output volume.",
        percent={"type": "integer", "description": "0 to 100"},
    ),
    _tool(
        "control_media",
        "Pause, resume or skip in Music or Spotify. Use the app that was used last in "
        "this conversation, otherwise Spotify. For particular music, use search_spotify.",
        app={"type": "string", "enum": ["Music", "Spotify"]},
        action={"type": "string", "enum": ["play", "pause", "next", "previous"]},
    ),
    _tool(
        "search_spotify",
        "Find a song, album, artist or public playlist on Spotify. Use it before "
        "play_spotify whenever the user asks for particular music. If they only "
        "describe a song, work out its title and artist first.",
        query={
            "type": "string",
            "description": "Title, artist and kind, such as: Blonde Frank Ocean album",
        },
    ),
    _tool(
        "play_spotify",
        "Play a search_spotify result in the Spotify app. Prefer the original "
        "recording over covers and remixes. It returns what is now playing; if that "
        "isn't what was asked for, tell the user.",
        uri={"type": "string", "description": "A uri from search_spotify"},
    ),
    _tool(
        "set_timer",
        "Start a timer that is announced aloud. It is lost if the assistant quits.",
        seconds={"type": "integer", "description": "Length, 1 to 86400"},
        message={
            "type": "string",
            "description": "What to say aloud when it ends. Write one short, fresh "
            "sentence that fits what it's for, such as: Pasta's ready, go drain it!",
        },
    ),
    _tool(
        "add_reminder",
        "Add an item to the Reminders app. It has no due date or alert.",
        text={"type": "string"},
    ),
    _tool(
        "list_shortcuts",
        "List the user's Shortcuts. Shortcuts can do things no other tool can, "
        "such as controlling HomeKit devices.",
    ),
    _tool(
        "run_shortcut",
        "Run one of the user's Shortcuts, by its exact name from list_shortcuts. "
        "Only when it clearly matches what the user asked for.",
        name={"type": "string"},
    ),
]


class ToolError(Exception):
    """A problem to report back to Claude."""


def _run(command: list[str]) -> str:
    try:
        done = subprocess.run(command, capture_output=True, text=True, timeout=30)
    except FileNotFoundError:
        raise ToolError(f"{command[0]} is not available; this needs macOS") from None
    except subprocess.TimeoutExpired:
        raise ToolError("It took too long and was stopped") from None
    if done.returncode != 0:
        raise ToolError(done.stderr.strip() or "It failed")
    return done.stdout.strip()


class MacTools:
    def __init__(
        self,
        announce: Callable[[str], None],
        find_music: Callable[[str], dict[str, str]],
    ):
        self.announce = announce
        self.find_music = find_music
        self.music: dict[str, str] = {}  # everything found so far

    def run(self, name: str, args: dict) -> str:
        schema = next((s for s in SCHEMAS if s["name"] == name), None)
        if schema is None:
            raise ToolError(f"Unknown tool {name}")
        properties = schema["input_schema"]["properties"]
        if set(args) != set(properties):
            raise ToolError(f"Expected exactly these inputs: {list(properties)}")
        for key, spec in properties.items():
            wanted = int if spec["type"] == "integer" else str
            if type(args[key]) is not wanted:
                raise ToolError(f"{key} must be a {spec['type']}")
            if "enum" in spec and args[key] not in spec["enum"]:
                raise ToolError(f"{key} must be one of {spec['enum']}")
        return getattr(self, name)(**args)

    def open_app(self, name: str) -> str:
        _run(["open", "-a", name])
        return f"Opened {name}"

    def open_url(self, url: str) -> str:
        parts = urlparse(url)
        if parts.scheme not in ("http", "https") or not parts.netloc:
            raise ToolError("Only http and https addresses can be opened")
        _run(["open", url])
        return "Opened"

    def set_volume(self, percent: int) -> str:
        percent = max(0, min(100, percent))
        _run(["osascript", "-e", _VOLUME, str(percent)])
        return f"Volume is {percent}%"

    def control_media(self, app: str, action: str) -> str:
        _run(["osascript", "-e", _MEDIA[app, action]])
        return "Done"

    def search_spotify(self, query: str) -> str:
        found = self.find_music(query)
        if not found:
            raise ToolError("Nothing was found on Spotify")
        self.music |= found
        return "\n".join(f"{uri} {title}" for uri, title in found.items())

    def play_spotify(self, uri: str) -> str:
        # Only play real results, never an ID that Claude half-remembers.
        if uri not in self.music:
            raise ToolError("Use a uri that search_spotify returned")
        return _run(["osascript", "-e", _PLAY_SPOTIFY, uri])

    def set_timer(self, seconds: int, message: str) -> str:
        if not 1 <= seconds <= 86_400:
            raise ToolError("A timer must be between 1 second and 24 hours")
        timer = threading.Timer(
            seconds, self.announce, [message.strip() or "Your timer is done."]
        )
        timer.daemon = True
        timer.start()
        return f"Timer started for {seconds} seconds"

    def add_reminder(self, text: str) -> str:
        _run(["osascript", "-e", _REMINDER, text])
        return "Added"

    def list_shortcuts(self) -> str:
        return _run(["shortcuts", "list"]) or "There are no shortcuts"

    def run_shortcut(self, name: str) -> str:
        if name not in _run(["shortcuts", "list"]).splitlines():
            raise ToolError("No shortcut has that exact name; call list_shortcuts")
        return _run(["shortcuts", "run", name]) or "Done"
