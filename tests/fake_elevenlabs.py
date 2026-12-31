"""A stand-in for ElevenLabs. Run it alone for the screenshots: PORT"""

import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

KEY = "sk_test0000000000000000000000"
NAMES = ["Sarah - Warm, Reassuring", "George - Warm Storyteller", "River - Relaxed, Neutral"]


class Fake(BaseHTTPRequestHandler):
    def reply(self, status, body, kind="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.headers["xi-api-key"] != KEY:
            return self.reply(401, b'{"detail": {"status": "invalid_api_key"}}')
        voices = [
            {"voice_id": f"voice000{i}", "name": name, "preview_url": None, "labels": {}}
            for i, name in enumerate(NAMES)
        ]
        self.reply(200, json.dumps({"voices": voices, "has_more": False}).encode())

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.requests.append((self.path, self.headers["xi-api-key"], body))
        status, sound = self.server.answer
        self.reply(status, sound, "audio/mpeg")

    def log_message(self, *args):
        pass


def make(port=0):
    server = ThreadingHTTPServer(("127.0.0.1", port), Fake)
    server.requests, server.answer = [], (200, b"sound")
    return server


if __name__ == "__main__":
    make(int(sys.argv[1])).serve_forever()
