"""What Claude may do on this Mac.

This is a short fixed list on purpose: there is no shell access, no file
access and no way to send messages. Values from Claude are always passed as
separate arguments, never pasted into a script.
"""

import subprocess
import threading
from collections.abc import Callable
from pathlib import Path
from urllib.parse import quote, urlparse

_VOLUME = "on run argv\nset volume output volume (item 1 of argv as integer)\nend run"
_CHANGE_VOLUME = """on run argv
set wanted to (output volume of (get volume settings)) + (item 1 of argv as integer)
if wanted < 0 then set wanted to 0
if wanted > 100 then set wanted to 100
set volume output volume wanted
return wanted
end run"""
_MUTE = {
    "on": "set volume output muted true",
    "off": "set volume output muted false",
}
_DARK_MODE = {
    state: 'tell application "System Events" to tell appearance preferences '
    f"to set dark mode to {value}"
    for state, value in {"on": "true", "off": "false"}.items()
}
_QUIT = """on run argv
set appName to item 1 of argv
if application appName is not running then return "It wasn't open"
tell application appName to quit
return "Asked it to quit"
end run"""
_REMINDER = """on run argv
set minutesAway to item 2 of argv as integer
if minutesAway is 0 then
    tell application "Reminders" to make new reminder with properties {name:(item 1 of argv)}
else
    set dueAt to (current date) + minutesAway * minutes
    tell application "Reminders" to make new reminder with properties {name:(item 1 of argv), remind me date:dueAt}
end if
end run"""
# Pages of System Settings. tests/mac_check.sh checks that macOS has each of them.
SETTINGS_PAGES = {
    "Bluetooth": "com.apple.BluetoothSettings",
    "Wi-Fi": "com.apple.wifi-settings-extension",
    "Network": "com.apple.Network-Settings.extension",
    "Sound": "com.apple.Sound-Settings.extension",
    "Displays": "com.apple.Displays-Settings.extension",
    "Battery": "com.apple.Battery-Settings.extension",
    "Notifications": "com.apple.Notifications-Settings.extension",
    "Focus": "com.apple.Focus-Settings.extension",
    "Appearance": "com.apple.Appearance-Settings.extension",
    "Wallpaper": "com.apple.Wallpaper-Settings.extension",
    "Desktop & Dock": "com.apple.Desktop-Settings.extension",
    "Control Center": "com.apple.ControlCenter-Settings.extension",
    "Lock Screen": "com.apple.Lock-Screen-Settings.extension",
    "Keyboard": "com.apple.Keyboard-Settings.extension",
    "Trackpad": "com.apple.Trackpad-Settings.extension",
    "Mouse": "com.apple.Mouse-Settings.extension",
    "Printers": "com.apple.Print-Scan-Settings.extension",
    "Storage": "com.apple.settings.Storage",
    "Software Update": "com.apple.Software-Update-Settings.extension",
    "Privacy & Security": "com.apple.settings.PrivacySecurity.extension",
    "Accessibility": "com.apple.Accessibility-Settings.extension",
    "Screen Time": "com.apple.Screen-Time-Settings.extension",
}
_FOLDERS = ["Downloads", "Documents", "Desktop", "Pictures", "Movies", "Music"]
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
        "quit_app",
        "Quit a Mac app. Only when they ask for it. The app may still ask them about "
        "unsaved work.",
        name={"type": "string", "description": "App name, such as Safari"},
    ),
    _tool(
        "open_settings",
        "Open a page of System Settings. Use it for anything you can't switch "
        "yourself, such as Bluetooth, Wi-Fi, Focus or brightness (Displays), and tell "
        "them the switch is on that page.",
        page={"type": "string", "enum": list(SETTINGS_PAGES)},
    ),
    _tool(
        "open_folder",
        "Open one of the user's folders in Finder.",
        folder={"type": "string", "enum": _FOLDERS},
    ),
    _tool(
        "get_directions",
        "Show directions in Maps from where the user is.",
        destination={"type": "string", "description": "A place or an address"},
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
        "change_volume",
        "Make the Mac louder or quieter, when no exact volume was given.",
        by={"type": "integer", "description": "-100 to 100. A normal step is 15"},
    ),
    _tool(
        "mute",
        "Mute or unmute the Mac. While it's muted your replies can't be heard either.",
        state={"type": "string", "enum": ["on", "off"]},
    ),
    _tool(
        "dark_mode",
        "Turn the Mac's dark mode on or off.",
        state={"type": "string", "enum": ["on", "off"]},
    ),
    _tool("battery", "Check the battery level and whether it's charging."),
    _tool("sleep_screen", "Turn the screen off. Only when they ask for it."),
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
        "Add an item to the Reminders app, with an alert if they gave a time.",
        text={"type": "string"},
        minutes_from_now={
            "type": "integer",
            "description": "When to alert them, worked out from local_time. 0 for no alert",
        },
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

    def quit_app(self, name: str) -> str:
        return _run(["osascript", "-e", _QUIT, "--", name])

    def open_settings(self, page: str) -> str:
        _run(["open", f"x-apple.systempreferences:{SETTINGS_PAGES[page]}"])
        return f"Opened the {page} page"

    def open_folder(self, folder: str) -> str:
        _run(["open", str(Path.home() / folder)])
        return f"Opened {folder}"

    def get_directions(self, destination: str) -> str:
        _run(["open", f"maps://?daddr={quote(destination, safe='')}"])
        return "Opened Maps"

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

    def change_volume(self, by: int) -> str:
        by = max(-100, min(100, by))
        return f"Volume is {_run(['osascript', '-e', _CHANGE_VOLUME, '--', str(by)])}%"

    def mute(self, state: str) -> str:
        _run(["osascript", "-e", _MUTE[state]])
        return f"Mute is {state}"

    def dark_mode(self, state: str) -> str:
        _run(["osascript", "-e", _DARK_MODE[state]])
        return f"Dark mode is {state}"

    def battery(self) -> str:
        return _run(["pmset", "-g", "batt"])

    def sleep_screen(self) -> str:
        _run(["pmset", "displaysleepnow"])
        return "The screen is off"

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

    def add_reminder(self, text: str, minutes_from_now: int) -> str:
        if not 0 <= minutes_from_now <= 527_040:
            raise ToolError("A reminder must be within the next year")
        _run(["osascript", "-e", _REMINDER, "--", text, str(minutes_from_now)])
        return "Added with an alert" if minutes_from_now else "Added without an alert"

    def list_shortcuts(self) -> str:
        return _run(["shortcuts", "list"]) or "There are no shortcuts"

    def run_shortcut(self, name: str) -> str:
        if name not in _run(["shortcuts", "list"]).splitlines():
            raise ToolError("No shortcut has that exact name; call list_shortcuts")
        return _run(["shortcuts", "run", name]) or "Done"
