"""The conversation with Claude, through the user's own copy of Claude Code.

This needs no API key. It runs the `claude` program exactly as Anthropic ships it, with
whatever sign-in the user has set up there. Hey Claude never sees or handles that sign-in.

Claude Code gets no file access and no commands here: only web search, and the same short
list of Mac tools as in mac_tools.py, which it reaches through a small local server.
"""

import json
import os
import queue
import random
import re
import secrets
import shutil
import subprocess
import threading
import time
from collections import deque
from collections.abc import Callable
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from socketserver import TCPServer

from . import config
from .brain import FALLBACK_LINES, MAX_STEPS, system_prompt
from .events import emit
from .mac_tools import SCHEMAS, MacTools, ToolError
from .speech import SentenceBuffer
from .spotify import link_to_uri

FOLDER = config.HOME / "claude-code"
GIVE_UP_AFTER = 90  # seconds without a sign of life
LINES = FALLBACK_LINES | {
    "sign_in": [
        "Claude Code isn't signed in. Open Terminal, type claude, and sign in there.",
    ],
    "busy": [
        "Claude Code says you've hit a usage limit. Try me again later.",
        "You've reached a limit on your Claude plan for now.",
    ],
    "missing": ["I can't find Claude Code on this Mac. There's a link in settings."],
}
MUSIC = (
    "To play particular music, first use WebSearch with allowed_domains set to "
    '["open.spotify.com"], then call play_spotify with the best link it returned.'
)
NO_MUSIC_SEARCH = (
    "Web search is turned off, so you can't look up particular music on Spotify."
)
_SPOTIFY_LINK = re.compile(r"https://open\.spotify\.com/[\w/-]+")


def find_claude() -> str | None:
    """Where Claude Code is. Apps get a shorter PATH than Terminal does."""
    home = Path.home()
    places = [home / ".local/bin", "/opt/homebrew/bin", "/usr/local/bin",
              home / ".claude/local", home / ".npm-global/bin"]  # fmt: skip
    path = os.pathsep.join([os.environ.get("PATH", ""), *map(str, places)])
    return shutil.which("claude", path=path)


def allowed_tools() -> list[dict]:
    """The Mac tools. Claude Code's own web search takes the place of search_spotify."""
    shortcuts = config.current().shortcuts
    return [
        s for s in SCHEMAS
        if s["name"] != "search_spotify"
        and (shortcuts or not s["name"].endswith(("_shortcut", "_shortcuts")))
    ]  # fmt: skip


class ToolServer(ThreadingHTTPServer):
    """Offers the Mac tools to Claude Code, over MCP. Only it knows the password."""

    daemon_threads = True

    def __init__(self, run: Callable[[str, dict], dict]):
        super().__init__(("127.0.0.1", 0), _ToolRequest)
        self.run_tool = run
        self.password = secrets.token_urlsafe(32)
        threading.Thread(target=self.serve_forever, daemon=True).start()

    def server_bind(self) -> None:
        # Skip looking up this computer's name, which macOS asks permission for.
        TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address

    @property
    def settings(self) -> dict:
        return {
            "mcpServers": {
                "mac": {
                    "type": "http",
                    "url": f"http://127.0.0.1:{self.server_port}/mcp",
                    "headers": {"Authorization": f"Bearer {self.password}"},
                    "alwaysLoad": True,
                }
            }
        }


class _ToolRequest(BaseHTTPRequestHandler):
    server: ToolServer

    def log_message(self, *_) -> None:
        pass

    def _send(self, status: int, body: dict | None = None) -> None:
        data = json.dumps(body).encode() if body is not None else b""
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        self._send(405)

    do_DELETE = do_GET

    def do_POST(self) -> None:
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        given = self.headers.get("Authorization") or ""
        if not secrets.compare_digest(
            given.encode(), f"Bearer {self.server.password}".encode()
        ):
            return self._send(403)
        try:
            request = json.loads(body)
            method, params = request["method"], request.get("params") or {}
        except (ValueError, KeyError, TypeError, AttributeError):
            return self._send(400)
        if "id" not in request:
            return self._send(202)  # a notification
        reply = {"jsonrpc": "2.0", "id": request["id"]}
        if method == "initialize":
            reply["result"] = {
                "protocolVersion": params.get("protocolVersion", "2025-06-18"),
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "hey-claude", "version": "1"},
            }
        elif method == "ping":
            reply["result"] = {}
        elif method == "tools/list":
            reply["result"] = {
                "tools": [
                    {
                        "name": tool["name"],
                        "description": tool["description"],
                        "inputSchema": tool["input_schema"],
                    }
                    for tool in allowed_tools()
                ]
            }
        elif method == "tools/call":
            reply["result"] = self.server.run_tool(
                str(params.get("name")), params.get("arguments") or {}
            )
        else:
            reply["error"] = {"code": -32601, "message": "Unknown method"}
        self._send(200, reply)


class CodeBrain:
    def __init__(self, tools: MacTools, say: Callable[[str], None]):
        self.tools = tools
        self.say = say
        self.server = ToolServer(self._run_tool)
        self.lock = threading.RLock()  # held while answering or restarting
        self.process: subprocess.Popen | None = None
        self.lines: queue.Queue[dict | None] = queue.Queue()
        self.settings = config.current()
        # Replies outlast the conversation, so that openings don't repeat.
        self.recent: deque[str] = deque(maxlen=6)
        self.fresh = True
        self.forget: threading.Timer | None = None
        # Started early, so the first answer doesn't wait for Claude Code to load.
        threading.Thread(target=self._restart, daemon=True).start()

    def close(self) -> None:
        with self.lock:
            if self.forget:
                self.forget.cancel()
            self._stop()
            self.server.shutdown()
            self.server.server_close()

    def start_over(self) -> None:
        """Begin a new conversation, because the user took over this one."""
        threading.Thread(target=self._restart, daemon=True).start()

    def fallback(self, kind: str) -> None:
        self.say(random.choice(LINES[kind]))

    def ask(self, text: str) -> None:
        """Answer one request, speaking each sentence as it arrives."""
        with self.lock:
            if self.forget:
                self.forget.cancel()
            running = self.process and self.process.poll() is None
            # A conversation can't continue with a different model or tools.
            if not running or self.settings != config.current():
                self._restart()
            if not self.process:
                self.fallback("missing")
                return
            finished = False
            try:
                finished = self._answer(text)
            except (OSError, queue.Empty):
                emit("problem", "Claude Code stopped answering.")
                self.fallback("error")
            if not finished:
                self._restart()  # don't build on half an answer
            # Later, start afresh in the background, ready for the next request.
            self.forget = threading.Timer(config.FORGET_AFTER_SECONDS, self._restart)
            self.forget.daemon = True
            self.forget.start()

    # --- The program ---

    def _command(self, claude: str) -> list[str]:
        settings = self.settings
        names = [f"mcp__mac__{tool['name']}" for tool in allowed_tools()]
        web = ["WebSearch"] if settings.web_search else []
        return [
            claude, "-p",
            "--input-format", "stream-json", "--output-format", "stream-json",
            "--verbose", "--include-partial-messages",
            "--system-prompt-file", str(FOLDER / "prompt.txt"),
            "--mcp-config", str(FOLDER / "tools.json"), "--strict-mcp-config",
            # Nothing but web search and our tools, and never a question about them.
            "--tools", ",".join(web), "--allowedTools", ",".join(names + web),
            "--permission-mode", "dontAsk",
            # The user's own Claude Code setup is for coding, so leave it out.
            "--setting-sources", "", "--disable-slash-commands", "--no-chrome",
            "--model", settings.model, "--effort", settings.effort,
            "--max-turns", str(MAX_STEPS),
        ]  # fmt: skip

    def _restart(self) -> None:
        with self.lock:
            self._stop()
            self.settings = config.current()
            claude = find_claude()
            if not claude:
                return
            FOLDER.mkdir(parents=True, exist_ok=True)
            music = MUSIC if self.settings.web_search else NO_MUSIC_SEARCH
            _write_private(
                FOLDER / "prompt.txt", f"{system_prompt(self.settings)}\n\n{music}"
            )
            _write_private(FOLDER / "tools.json", json.dumps(self.server.settings))
            # An installation through npm needs to find Node next to it.
            path = os.pathsep.join([str(Path(claude).parent), os.environ.get("PATH", "")])
            extra = {
                "PATH": path,
                "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1",
                "CLAUDE_CODE_DISABLE_CLAUDE_MDS": "1",
                "CLAUDE_CODE_DISABLE_ARTIFACT": "1",
            }
            try:
                self.process = subprocess.Popen(
                    self._command(claude),
                    stdin=subprocess.PIPE,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    text=True,
                    encoding="utf-8",
                    cwd=FOLDER,
                    env=os.environ | extra,
                )
            except OSError as error:
                emit("problem", f"Couldn't start Claude Code: {error}")
                return
            self.fresh = True
            self.lines = queue.Queue()
            threading.Thread(
                target=_read, args=[self.process, self.lines], daemon=True
            ).start()

    def _stop(self) -> None:
        if self.process:
            self.process.terminate()
            try:
                self.process.wait(5)
            except subprocess.TimeoutExpired:
                self.process.kill()
            self.process = None

    # --- One answer ---

    def _answer(self, text: str) -> bool:
        now = datetime.now().strftime("%A %d %B %Y, %H:%M")
        if self.fresh and self.recent:
            said = "\n".join(self.recent)
            text = f"<your_recent_replies>{said}</your_recent_replies>\n{text}"
        self.fresh = False
        content = f"<local_time>{now}</local_time>\n{text}"
        message = {"type": "user", "message": {"role": "user", "content": content}}
        self.process.stdin.write(json.dumps(message) + "\n")
        self.process.stdin.flush()

        buffer, spoken, problem = SentenceBuffer(), "", ""
        while True:
            event = self.lines.get(timeout=GIVE_UP_AFTER)
            if event is None:
                raise OSError("it quit")
            kind = event.get("type")
            if kind == "stream_event":
                event = event["event"]
                if event["type"] == "content_block_delta":
                    delta = event["delta"].get("text", "")
                    spoken += delta
                    for sentence in buffer.add(delta):
                        self.say(sentence)
                elif event["type"] == "content_block_stop":
                    for sentence in buffer.finish():
                        self.say(sentence)
            elif kind == "assistant":
                problem = event.get("error") or problem
                for block in event["message"]["content"]:
                    if block["type"] == "tool_use" and block["name"] == "WebSearch":
                        emit("action", f"web search {block['input'].get('query', '')}")
            elif kind == "user":
                self._note_music(json.dumps(event["message"]["content"]))
            elif kind == "result":
                # Claude Code saves the conversation, so the app can open it there.
                emit("session", event.get("session_id", ""))
                return self._finish(event, problem, spoken)

    def _finish(self, result: dict, problem: str, spoken: str) -> bool:
        if result.get("subtype") == "error_max_turns":
            self.fallback("too_long")
        elif result.get("stop_reason") == "refusal":
            self.fallback("refused")
        elif problem in ("authentication_failed", "oauth_org_not_allowed"):
            self.fallback("sign_in")
        elif problem in ("rate_limit", "billing_error"):
            self.fallback("busy")
        elif problem or result.get("is_error"):
            details = result.get("result") or ", ".join(result.get("errors") or [])
            emit("problem", f"Claude Code: {details or problem}"[:300])
            self.fallback("error")
        elif problem == "" and spoken:
            self.recent.append(spoken[:200])
            return True
        else:
            self.fallback("cut_off")
        return False

    def _note_music(self, results: str) -> None:
        """Remember Spotify links from a real search: only those may be played."""
        for link in _SPOTIFY_LINK.findall(results):
            if uri := link_to_uri(link):
                self.tools.music.setdefault(uri, link)

    def _run_tool(self, name: str, args: dict) -> dict:
        details = ", ".join(str(v) for v in args.values())
        emit("action", f"{name.replace('_', ' ')} {details}".strip())
        try:
            if name not in {tool["name"] for tool in allowed_tools()}:
                raise ToolError("Turned off in settings")
            if name == "play_spotify" and "uri" in args:
                args = args | {"uri": link_to_uri(str(args["uri"])) or args["uri"]}
            text, failed = self.tools.run(name, args), False
        except ToolError as error:
            text, failed = str(error), True
        return {"content": [{"type": "text", "text": text}], "isError": failed}


def _write_private(file: Path, text: str) -> None:
    file.unlink(missing_ok=True)
    with open(os.open(file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", encoding="utf-8") as out:
        out.write(text)


def _read(process: subprocess.Popen, lines: queue.Queue) -> None:
    for line in process.stdout:
        try:
            lines.put(json.loads(line))
        except ValueError:
            pass
    lines.put(None)
