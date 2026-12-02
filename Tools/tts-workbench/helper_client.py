"""Talks to the Swift helper, which keeps one model loaded between requests."""

import json
import os
import queue
import subprocess
import threading
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_HELPER = HERE / "helper" / ".build" / "release" / "tts-helper"


class HelperError(Exception):
    pass


class WarmHelper:
    def __init__(self, path=None):
        self.path = Path(path or DEFAULT_HELPER)
        self.process = None
        self.lines = None
        self.next_id = 0

    def status(self):
        ready = self.path.is_file() and os.access(str(self.path), os.X_OK)
        return {"ready": ready, "helper": str(self.path),
                "problem": None if ready else "The warm helper isn't built; run setup.sh on a Mac (macOS 15+)"}

    def _start(self):
        log = open(str(HERE / "helper.log"), "a")
        self.process = subprocess.Popen([str(self.path)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=log, text=True, bufsize=1)
        self.lines = queue.Queue()
        stdout, lines = self.process.stdout, self.lines

        def read():
            for line in stdout:
                lines.put(line)
            lines.put(None)   # the helper exited
        threading.Thread(target=read, daemon=True).start()

    def request(self, payload, timeout):
        if not self.status()["ready"]:
            raise HelperError(self.status()["problem"])
        if self.process is None or self.process.poll() is not None:
            self._start()
        self.next_id += 1
        payload = dict(payload, id=self.next_id)
        try:
            self.process.stdin.write(json.dumps(payload) + "\n")
            self.process.stdin.flush()
        except (BrokenPipeError, OSError):
            self.stop()
            raise HelperError("The helper stopped; see helper.log")
        while True:
            try:
                line = self.lines.get(timeout=timeout)
            except queue.Empty:
                self.stop()
                raise HelperError("The helper didn't answer within %d s" % timeout)
            if line is None:
                self.stop()
                raise HelperError("The helper exited; see helper.log")
            try:
                response = json.loads(line)
            except ValueError:
                continue   # not a response line
            if response.get("id") == self.next_id:
                return response

    def stop(self):
        """Ends the helper; the next request starts a fresh one."""
        if self.process and self.process.poll() is None:
            self.process.kill()
            self.process.wait()
        self.process = None
