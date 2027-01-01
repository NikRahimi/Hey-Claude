"""A stand-in for the Claude API, to test the real Claude Code without an account."""

import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from socketserver import TCPServer


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


class Fake(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        self.send_error(404)

    do_HEAD = do_GET

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])) or b"{}")
        if "/messages" not in self.path or "count_tokens" in self.path:
            return self.send_error(404)
        self.server.requests.append(body)
        status, blocks = self.server.answer(body)
        if status != 200:
            kind = {401: "authentication_error", 429: "rate_limit_error"}.get(status, "api_error")
            data = json.dumps({"type": "error", "error": {"type": kind, "message": blocks}}).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("x-should-retry", "false")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            return self.wfile.write(data)
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        usage = {"input_tokens": 1, "output_tokens": 1}
        self.event("message_start", message={
            "id": "msg_1", "type": "message", "role": "assistant", "model": body["model"],
            "content": [], "stop_reason": None, "stop_sequence": None, "usage": usage})
        for index, block in enumerate(blocks):
            if isinstance(block, str):
                self.event("content_block_start", index=index, content_block={"type": "text", "text": ""})
                for i in range(0, len(block), 7):
                    self.event("content_block_delta", index=index,
                               delta={"type": "text_delta", "text": block[i:i + 7]})
            else:
                name, value = block
                self.event("content_block_start", index=index, content_block={
                    "type": "tool_use", "id": f"toolu_{len(self.server.requests)}", "name": name, "input": {}})
                self.event("content_block_delta", index=index,
                           delta={"type": "input_json_delta", "partial_json": json.dumps(value)})
            self.event("content_block_stop", index=index)
        tool = any(not isinstance(b, str) for b in blocks)
        self.event("message_delta", usage=usage, delta={
            "stop_reason": "tool_use" if tool else "end_turn", "stop_sequence": None})
        self.event("message_stop")

    def event(self, kind, **data):
        self.wfile.write(f"event: {kind}\ndata: {json.dumps({'type': kind} | data)}\n\n".encode())
        self.wfile.flush()


def start(answer):
    server = Server(("127.0.0.1", 0), Fake)
    server.requests, server.answer = [], answer
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server
