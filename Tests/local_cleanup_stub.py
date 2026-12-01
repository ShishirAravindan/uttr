"""Run the local cleanup checks against a disposable loopback server."""
import json
import os
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


redirected = []


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == "/sentinel":
            redirected.append(True)
            self.reply({})
            return
        assert self.path == "/v1/models"
        self.reply({"data": [{"id": "chat-model"}, {"id": "vectors", "type": "embedding"}]})

    def do_POST(self):
        if self.path == "/sentinel":
            redirected.append(True)
            self.reply({})
            return
        assert self.path == "/v1/chat/completions"
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert data["messages"][0]["content"].startswith("edit\n\n")
        assert data["messages"][1] == {"role": "user", "content": "sample"}
        model = data["model"]
        if model == "redirect":
            self.send_response(307)
            self.send_header("Location", f"http://127.0.0.1:{self.server.server_port}/sentinel")
            self.end_headers()
            return
        text = "" if model == "blank" else "Sample."
        reason = model if model in {"length", "content_filter", "tool_calls"} else "stop"
        self.reply({"choices": [{"message": {"content": text}, "finish_reason": reason}]})

    def reply(self, body):
        raw = json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
try:
    env = dict(os.environ, UTTR_TEST_SERVER=f"http://localhost:{server.server_port}/v1")
    subprocess.run([sys.argv[1]], env=env, check=True)
    assert not redirected, "Redirect was followed"
finally:
    server.shutdown()
