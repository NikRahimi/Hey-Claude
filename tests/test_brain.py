"""Runs the real SDK against a small local server that imitates the API."""

import json
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

import anthropic
import pytest

from hey_claude import config, spotify
from hey_claude.brain import Brain
from hey_claude.mac_tools import ToolError


def reply(blocks, stop_reason):
    """The API's streaming events for one message."""
    yield {
        "type": "message_start",
        "message": {
            "id": "msg_1", "type": "message", "role": "assistant", "content": [],
            "model": "test", "stop_reason": None, "stop_sequence": None,
            "usage": {"input_tokens": 1, "output_tokens": 1},
        },
    }
    for i, block in enumerate(blocks):
        if block["type"] == "text":
            start = {"type": "text", "text": ""}
            deltas = [
                {"type": "text_delta", "text": block["text"][j : j + 7]}
                for j in range(0, len(block["text"]), 7)
            ]
        elif block["type"] == "web_search_tool_result":
            start, deltas = block, []
        else:
            start = block | {"input": {}}
            deltas = [
                {"type": "input_json_delta", "partial_json": json.dumps(block["input"])}
            ]
        yield {"type": "content_block_start", "index": i, "content_block": start}
        for delta in deltas:
            yield {"type": "content_block_delta", "index": i, "delta": delta}
        yield {"type": "content_block_stop", "index": i}
    yield {
        "type": "message_delta",
        "delta": {"stop_reason": stop_reason, "stop_sequence": None},
        "usage": {"output_tokens": 5},
    }
    yield {"type": "message_stop"}


def text(value):
    return {"type": "text", "text": value}


@pytest.fixture
def api():
    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):
            body = self.rfile.read(int(self.headers["Content-Length"]))
            server.requests.append(json.loads(body))
            answer = server.replies.pop(0)
            if isinstance(answer, int):
                payload = json.dumps(
                    {"type": "error", "error": {"type": "x", "message": "no"}}
                ).encode()
                self.send_response(answer)
                self.send_header("Content-Type", "application/json")
            else:
                payload = "".join(
                    f"event: {e['type']}\ndata: {json.dumps(e)}\n\n"
                    for e in reply(*answer)
                ).encode()
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def log_message(self, *_):
            pass

    server = HTTPServer(("127.0.0.1", 0), Handler)
    server.requests, server.replies = [], []
    threading.Thread(target=server.serve_forever, daemon=True).start()
    yield server
    server.shutdown()
    server.server_close()


class FakeTools:
    def run(self, name, args):
        if args.get("name") == "Missing":
            raise ToolError("No such app")
        return "Opened"


def make_brain(api):
    said = []
    client = anthropic.Anthropic(
        api_key="test",
        base_url=f"http://127.0.0.1:{api.server_port}",
        max_retries=0,
    )
    return Brain(client, FakeTools(), said.append), said


def test_speaks_sentences_and_remembers(api):
    api.replies = [
        ([text("It is noon. Time for lunch!")], "end_turn"),
        ([text("Soup.")], "end_turn"),
    ]
    brain, said = make_brain(api)
    brain.ask("what time is it")
    brain.ask("what should I eat")
    assert said == ["It is noon.", "Time for lunch!", "Soup."]
    first, second = (r["messages"] for r in api.requests)
    assert second[0] == first[0]
    assert [m["role"] for m in second] == ["user", "assistant", "user"]


def test_runs_tools_and_reports_failures(api):
    def call(i, app):
        return {"type": "tool_use", "id": i, "name": "open_app", "input": {"name": app}}

    api.replies = [
        ([call("t1", "Safari"), call("t2", "Missing")], "tool_use"),
        ([text("Safari is open.")], "end_turn"),
    ]
    brain, said = make_brain(api)
    brain.ask("open safari and missing")
    assert said == ["Safari is open."]
    good, bad = api.requests[1]["messages"][-1]["content"]
    assert (good["tool_use_id"], good["content"]) == ("t1", "Opened")
    assert (bad["tool_use_id"], bad["is_error"]) == ("t2", True)


@pytest.mark.parametrize("failure", [401, 429, 500, ([text("x")], "refusal")])
def test_a_failed_turn_leaves_no_trace(api, failure):
    api.replies = [failure, ([text("Hello.")], "end_turn")]
    brain, said = make_brain(api)
    brain.ask("first")
    assert said and brain.messages == []
    brain.ask("second")
    assert said[-1] == "Hello."
    assert len(api.requests[1]["messages"]) == 1


def test_forgets_after_a_long_gap(api):
    api.replies = [([text("One.")], "end_turn"), ([text("Two.")], "end_turn")]
    brain, _ = make_brain(api)
    brain.ask("first")
    brain.last_used -= 10_000
    brain.ask("second")
    assert len(api.requests[1]["messages"]) == 1


def search_result(content):
    return {
        "type": "web_search_tool_result",
        "tool_use_id": "srvtoolu_1",
        "content": content,
    }


def test_spotify_search_returns_playable_uris(api):
    song, album = "3xKsf9qdS1CyvXSMEid6g8", "3mH6qwIy9crq0I9YQbOuDf"

    def hit(title, path):
        return {
            "type": "web_search_result",
            "title": title,
            "url": f"https://open.spotify.com/{path}",
            "encrypted_content": "x",
            "page_age": None,
        }

    hits = [
        hit("Pink + White", f"track/{song}"),
        hit("Duplicate", f"intl-de/track/{song}?play=true"),
        hit("Blonde", f"album/{album}"),
        hit("A podcast", f"show/{album}"),
    ]
    api.replies = [([search_result(hits), text("Ignored.")], "end_turn")]
    brain, _ = make_brain(api)
    assert spotify.search(brain.client, "pink white") == {
        f"spotify:track:{song}": "Pink + White",
        f"spotify:album:{album}": "Blonde",
    }
    assert api.requests[0]["tools"][0]["allowed_domains"] == ["open.spotify.com"]


def test_spotify_search_error_finds_nothing(api):
    error = {"type": "web_search_tool_result_error", "error_code": "unavailable"}
    api.replies = [([search_result(error)], "end_turn")]
    brain, _ = make_brain(api)
    assert spotify.search(brain.client, "x") == {}


def test_changed_settings_apply_to_a_fresh_conversation(api, monkeypatch):
    api.replies = [([text("One.")], "end_turn"), ([text("Two.")], "end_turn")]
    brain, _ = make_brain(api)
    brain.ask("first")
    changed = config.Settings(web_search=False, shortcuts=False, effort="high")
    monkeypatch.setattr(config, "current", lambda: changed)
    brain.ask("second")
    before, after = api.requests
    names = {t["name"] for t in before["tools"]} - {t["name"] for t in after["tools"]}
    assert names == {"web_search", "list_shortcuts", "run_shortcut"}
    assert after["output_config"] == {"effort": "high"}
    assert len(after["messages"]) == 1


def test_replies_are_personal_and_avoid_repeats(api, monkeypatch):
    mine = config.Settings(name="Sam", about="I bake bread.", tone="playful")
    monkeypatch.setattr(config, "current", lambda: mine)
    api.replies = [([text("Morning, Sam!")], "end_turn"), ([text("Two.")], "end_turn")]
    brain, _ = make_brain(api)
    brain.ask("hello")
    brain.last_used -= 10_000
    brain.ask("hello again")
    first, second = api.requests
    assert "Sam" in first["system"] and "I bake bread." in first["system"]
    assert "playful" in first["system"]
    assert "your_recent_replies" not in first["messages"][0]["content"]
    assert "Morning, Sam!" in second["messages"][0]["content"]
