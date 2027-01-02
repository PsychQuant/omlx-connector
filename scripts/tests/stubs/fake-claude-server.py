#!/usr/bin/env python3
"""Enough of oMLX for `omlx launch claude` and Claude Code: one model, and "OK" as every answer.

usage: fake-claude-server.py <log file> [key]. Prints its port on 127.0.0.1. Each request is one
line in the log. With a key, all but /health answers 401 without it. The log never holds a key.
"""
import json
import socket; socket.getfqdn = lambda name="": name   # asks the DNS otherwise, for seconds on some Macs
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOG, KEY = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else ""
ANSWER = {"id": "msg_1", "type": "message", "role": "assistant", "model": "m", "stop_reason": "end_turn",
          "stop_sequence": None, "content": [{"type": "text", "text": "OK"}],
          "usage": {"input_tokens": 1, "output_tokens": 1}}
EVENTS = [
    {"type": "message_start", "message": {**ANSWER, "content": [], "stop_reason": None}},
    {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}},
    {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": "OK"}},
    {"type": "content_block_stop", "index": 0},
    {"type": "message_delta", "delta": {"stop_reason": "end_turn"}, "usage": {"output_tokens": 1}},
    {"type": "message_stop"},
]


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def send(self, body, status=200, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)

    def may_pass(self):
        allowed = not KEY or self.path == "/health" or self.headers.get("Authorization") == f"Bearer {KEY}"
        with open(LOG, "a") as log:
            log.write(f"{self.command} {self.path} {200 if allowed else 401}\n")
        if not allowed:
            self.send({"error": {"message": "API key required"}}, 401)
        return allowed

    def do_HEAD(self):
        self.send({})

    def do_GET(self):
        if not self.may_pass():
            return
        if self.path.startswith("/v1/models/status"):
            self.send({"models": [{"id": "m", "loaded": True, "model_type": "llm", "max_context_window": 131072}]})
        elif self.path.startswith("/v1/models"):
            self.send({"data": [{"id": "m", "type": "model"}], "has_more": False})
        else:
            self.send({"status": "ok"})

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        if not self.may_pass():
            return
        if "count_tokens" in self.path:
            self.send({"input_tokens": 1})
        elif request.get("stream"):
            text = "".join(f"event: {event['type']}\ndata: {json.dumps(event)}\n\n" for event in EVENTS)
            self.send(text.encode(), kind="text/event-stream")
        else:
            self.send(ANSWER)


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
