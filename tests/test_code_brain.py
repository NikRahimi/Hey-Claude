"""Tests the Claude Code option. The last ones run the real program, if it's installed."""

import json
import os
import subprocess
import time
import urllib.error
import urllib.request

import pytest

import fake_claude
from hey_claude import code_brain, config
from hey_claude.mac_tools import ToolError

SONG = "0" * 22


class Tools:
    def __init__(self):
        self.ran, self.music = [], {}

    def run(self, name, args):
        self.ran.append((name, args))
        if args.get("percent") == 99:
            raise ToolError("Too loud")
        return "It worked"


@pytest.fixture
def setup(monkeypatch, tmp_path):
    """Makes a CodeBrain. Without the program, unless a test asks for it."""
    monkeypatch.setattr(code_brain, "FOLDER", tmp_path / "claude-code")
    events, made = [], []
    monkeypatch.setattr(code_brain, "emit", lambda kind, text: events.append((kind, text)))

    def make(program=None, **settings):
        mine = config.Settings(**settings)
        monkeypatch.setattr(config, "current", lambda: mine)
        monkeypatch.setattr(code_brain, "find_claude", lambda: program)
        said = []
        brain = code_brain.CodeBrain(Tools(), said.append)
        made.append(brain)
        brain.said, brain.events = said, events
        return brain

    yield make
    for brain in made:
        brain.close()


def call(server, method, params=None, password=None, **extra):
    request = urllib.request.Request(
        f"http://127.0.0.1:{server.server_port}/mcp",
        json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params} | extra).encode(),
        {"Authorization": f"Bearer {password or server.password}"},
    )
    with urllib.request.urlopen(request, timeout=5) as response:
        return json.loads(response.read())["result"]


def test_tool_server_needs_its_password(setup):
    brain = setup()
    with pytest.raises(urllib.error.HTTPError, match="403"):
        call(brain.server, "tools/call", {"name": "open_app", "arguments": {"name": "x"}}, "wrong")
    assert brain.tools.ran == []


def test_tool_server_follows_settings(setup):
    brain = setup(shortcuts=False)
    names = {tool["name"] for tool in call(brain.server, "tools/list")["tools"]}
    assert "set_volume" in names and "play_spotify" in names
    assert not names & {"run_shortcut", "list_shortcuts", "search_spotify"}
    result = call(brain.server, "tools/call", {"name": "run_shortcut", "arguments": {"name": "x"}})
    assert result["isError"] and brain.tools.ran == []


def test_only_music_that_was_found_can_play(setup):
    brain = setup()
    brain._note_music(f'Links: [{{"url": "https://open.spotify.com/intl-de/track/{SONG}"}}]')
    assert list(brain.tools.music) == [f"spotify:track:{SONG}"]
    link = f"https://open.spotify.com/track/{SONG}"
    call(brain.server, "tools/call", {"name": "play_spotify", "arguments": {"uri": link}})
    assert brain.tools.ran == [("play_spotify", {"uri": f"spotify:track:{SONG}"})]


def test_says_when_claude_code_is_missing(setup):
    brain = setup()
    brain.ask("Hi")
    assert brain.said == code_brain.LINES["missing"]


def test_only_safe_tools_are_offered(setup):
    command = setup(web_search=False)._command("claude")
    assert command[command.index("--tools") + 1] == ""
    allowed = command[command.index("--allowedTools") + 1].split(",")
    assert all(name.startswith("mcp__mac__") for name in allowed)


# --- With the real Claude Code ---

CLAUDE = code_brain.find_claude()
real = pytest.mark.skipif(not CLAUDE, reason="Claude Code isn't installed")


def last_text(body):
    """The newest message, with what Claude Code adds around it."""
    newest = next(i for i, m in reversed(list(enumerate(body["messages"]))) if m["role"] == "assistant") \
        if any(m["role"] == "assistant" for m in body["messages"]) else -1
    return json.dumps(body["messages"][newest + 1:])


@pytest.fixture
def talk(setup, monkeypatch, tmp_path):
    def answer(body):
        text = last_text(body)
        if "volume" in text and "tool_result" not in text:
            return 200, ["Let me see. ", ("mcp__mac__set_volume", {"percent": 30})]
        if "tool_result" in text:
            return 200, ["That's quieter. Enjoy!" if "It worked" in text else "Hmm."]
        if "signed out" in text:
            return 401, "invalid x-api-key"
        return 200, ["Hello there. Nice to hear you."]

    server = fake_claude.start(answer)
    for name in list(os.environ):  # in case the tests run inside Claude Code
        if name.startswith(("CLAUDE", "ANTHROPIC")):
            monkeypatch.delenv(name)
    monkeypatch.setenv("ANTHROPIC_BASE_URL", f"http://127.0.0.1:{server.server_port}")
    monkeypatch.setenv("ANTHROPIC_API_KEY", "sk-ant-test-000")
    monkeypatch.setenv("CLAUDE_CONFIG_DIR", str(tmp_path / "config"))
    monkeypatch.setenv("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "1")
    monkeypatch.setenv("CLAUDE_CODE_MAX_RETRIES", "0")
    yield lambda **settings: (setup(CLAUDE, **settings), server)
    server.shutdown()


@real
def test_real_conversation(talk):
    brain, server = talk(name="Sam")
    time.sleep(3)
    start = time.monotonic()
    brain.ask("Hi")
    print("first answer after", round(time.monotonic() - start, 2), "s")
    assert brain.said == ["Hello there.", "Nice to hear you."]
    brain.said.clear()
    start = time.monotonic()
    brain.ask("Turn the volume down")
    print("with a tool", round(time.monotonic() - start, 2), "s")
    assert brain.said == ["Let me see.", "That's quieter.", "Enjoy!"]
    assert brain.tools.ran == [("set_volume", {"percent": 30})]
    assert ("action", "set volume 30") in brain.events

    # The app opens the same conversation in Terminal, as a copy.
    session = [text for kind, text in brain.events if kind == "session"][-1]
    count = len(server.requests)
    subprocess.run(
        [CLAUDE, "-p", "--resume", session, "--fork-session", "Carry on"],
        cwd=code_brain.FOLDER, check=True, capture_output=True, timeout=60,
    )  # fmt: skip
    assert "Turn the volume down" in json.dumps(server.requests[count]["messages"])

    body = server.requests[count - 1]
    assert "Hi" in json.dumps(body["messages"])  # it remembers
    system = json.dumps(body["system"])
    assert "voice assistant running on the user's Mac" in system and "Sam" in system
    tools = {tool["name"] for tool in body["tools"]}
    expected = {f"mcp__mac__{t['name']}" for t in code_brain.allowed_tools()} | {"WebSearch"}
    assert tools - {"DeferredToolPlaceholder"} == expected
    assert body["model"] == config.Settings().model


@real
def test_real_new_conversation_after_opening_it(talk):
    brain, server = talk()
    brain.ask("Hi")
    first = brain.process
    brain.start_over()
    while brain.process in (first, None):
        time.sleep(0.05)
    brain.ask("Hi again")
    messages = json.dumps(server.requests[-1]["messages"])
    assert "Hi again" in messages and "\\nHi\"" not in messages


@real
def test_real_signed_out_then_back(talk):
    brain, server = talk()
    brain.ask("signed out")
    assert brain.said == code_brain.LINES["sign_in"]
    brain.said.clear()
    brain.ask("Hi")
    assert brain.said == ["Hello there.", "Nice to hear you."]
