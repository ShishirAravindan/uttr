#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.9"
# dependencies = []
# ///
"""Local workbench for comparing FluidAudio TTS backends.

Serves a page on 127.0.0.1 that sends text to `fluidaudiocli tts` once per
selected model and plays the resulting WAV files. Standard library only, so it
runs under uv or the python3 that ships with the Xcode command-line tools.

    uv run Tools/tts-workbench/server.py [--cli PATH] [--port 8765]
    python3 Tools/tts-workbench/server.py [--cli PATH] [--port 8765]
"""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import uuid
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from catalog import (BENCHMARK_SUITE, CHUNKING, CHUNKING_BY_ID, MODELS, MODELS_BY_ID, BadRequest, build_args,
                     normalize_options)
from helper_client import HelperError, WarmHelper
from listening import ListeningStore
from reports import ReportStore, environment
from storage import delete_download, list_downloads
from runner import FluidAudioRunner, MlxAudioRunner, quote, wait_with_usage

HERE = Path(__file__).resolve().parent
RUNS = HERE / "runs"
WEB = HERE / "web"
REPORTS = HERE / "reports"
LISTENING = HERE / "listening"
DEFAULT_CLI = HERE / ".fluidaudio" / "FluidAudio" / ".build" / "release" / "fluidaudiocli"
MAX_TEXT = 5000
# The first run of a model downloads and compiles it, which can take minutes.
RUN_TIMEOUT = 1800
STATIC_NAME = re.compile(r"^[a-z0-9-]+\.(html|css|js)$")
RUN_ID = re.compile(r"^\d{8}-\d{6}-[0-9a-f]{6}$")


class Workbench:
    def __init__(self, runners, helper=None):
        self.runners = {runner.engine: runner for runner in runners}
        self.helper = helper or WarmHelper()
        self.lock = threading.Lock()  # one synthesis at a time keeps timings comparable
        self.current = None
        self.current_run = None
        self.reports = ReportStore(REPORTS)
        self.listening = ListeningStore(LISTENING)
        self._environment = None

    def environment(self):
        if self._environment is None:
            self._environment = environment(self.runners.values())
        return self._environment

    def status(self):
        return self.runners["fluidaudio"].status()

    def synthesize(self, request):
        model = MODELS_BY_ID.get(request.get("model"))
        if model is None:
            raise BadRequest("Unknown model")
        text = request.get("text")
        if not isinstance(text, str) or not text.strip():
            raise BadRequest("Enter some text")
        if len(text) > MAX_TEXT:
            raise BadRequest("Text is limited to %d characters" % MAX_TEXT)
        options = request.get("options") or {}
        if not isinstance(options, dict):
            raise BadRequest("Options must be an object")
        flags = build_args(model, options)
        runner = self.runners[model["engine"]]
        status = runner.status()
        if not status["ready"]:
            raise BadRequest(status["problem"])

        run_id = time.strftime("%Y%m%d-%H%M%S-") + uuid.uuid4().hex[:6]
        out_dir = RUNS / run_id
        out_dir.mkdir(parents=True)
        command, wav = runner.command(model, text, flags, out_dir)

        with self.lock:
            started = time.monotonic()
            process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                       text=True, cwd=str(out_dir), env=runner.env())
            self.current = process
            self.current_run = run_id
            try:
                output, peak_bytes, timed_out = wait_with_usage(process, RUN_TIMEOUT)
            finally:
                self.current = None
                self.current_run = None
            wall = time.monotonic() - started
            if timed_out:
                output += "\n[workbench] timed out after %d s" % RUN_TIMEOUT

        (out_dir / "command.txt").write_text(" ".join(quote(part) for part in command) + "\n")
        (out_dir / "output.log").write_text(output)
        timings, metrics = runner.parse(out_dir, output, wav)
        ok = process.returncode == 0 and wav.is_file() and wav.stat().st_size > 44
        keep = request.get("keepAudio", True) is not False
        if not keep:
            # Benchmark samples only need their numbers.
            shutil.rmtree(str(out_dir), ignore_errors=True)
        return {
            "ok": ok,
            "model": model["id"],
            "run": run_id,
            "audio": "/runs/%s/%s" % (run_id, wav.name) if ok and keep else None,
            "wall": round(wall, 3),
            "peakMemory": peak_bytes,
            "timings": timings,
            "metrics": metrics,
            "exitCode": process.returncode,
            "log": output[-6000:],
            "command": " ".join(quote(part) for part in [Path(command[0]).name] + command[1:]),
        }

    def warm(self, request):
        """One synthesis through the helper, which keeps the model loaded between
        requests. Load time is reported only on the request that loaded it."""
        model = MODELS_BY_ID.get(request.get("model"))
        if model is None or not model.get("warm"):
            raise BadRequest("The helper doesn't run that model")
        text = request.get("text")
        if not isinstance(text, str) or not text.strip() or len(text) > MAX_TEXT:
            raise BadRequest("Enter up to %d characters of text" % MAX_TEXT)
        options = normalize_options(model, request.get("options") or {})
        keep = request.get("keepAudio", True) is not False
        run_id = time.strftime("%Y%m%d-%H%M%S-") + uuid.uuid4().hex[:6]
        payload = {"op": "synthesize", "model": model["id"], "options": options, "chunks": [text]}
        chunking = request.get("chunking")
        if chunking is not None:
            if chunking not in CHUNKING_BY_ID:
                raise BadRequest("Unknown chunking strategy")
            payload = dict(payload, chunks=[], text=text, chunking=CHUNKING_BY_ID[chunking]["spec"])
        fresh = request.get("fresh") is True   # unload first, so this request measures the load
        if keep:
            (RUNS / run_id).mkdir(parents=True)
            payload["output"] = str(RUNS / run_id / ("%s.wav" % model["id"]))
        with self.lock:
            self.current = self.helper
            self.current_run = run_id
            started = time.monotonic()
            try:
                if fresh:
                    self.helper.request({"op": "unload"}, RUN_TIMEOUT)
                response = self.helper.request(payload, RUN_TIMEOUT)
            except HelperError as error:
                response = {"ok": False, "error": str(error)}
            finally:
                self.current = None
                self.current_run = None
            wall = time.monotonic() - started
        if not response.get("ok"):
            return {"ok": False, "model": model["id"], "error": response.get("error", "The helper failed"), "wall": round(wall, 3)}
        chunks = response.get("chunks", [])
        synthesis = sum(c.get("synthSeconds", 0) for c in chunks)
        audio = sum(c.get("audioSeconds", 0) for c in chunks)
        return {
            "ok": True, "model": model["id"], "run": run_id if keep else None,
            "audio": "/runs/%s/%s.wav" % (run_id, model["id"]) if keep else None,
            "wall": round(wall, 3),
            "peakMemory": response.get("peakFootprintBytes"),
            "timings": {"load": response.get("loadSeconds"), "synthesis": synthesis, "audio": audio,
                        "rtfx": audio / synthesis if synthesis else None},
            "chunks": chunks,
        }

    def delete(self, run_ids):
        """Deletes the given runs' folders, or every run when run_ids is None."""
        if run_ids is None:
            run_ids = [p.name for p in RUNS.iterdir() if p.is_dir()] if RUNS.is_dir() else []
        elif not isinstance(run_ids, list):
            raise BadRequest("runs must be a list")
        deleted = []
        for run_id in run_ids:
            if not isinstance(run_id, str) or not RUN_ID.match(run_id) or run_id == self.current_run:
                continue
            folder = RUNS / run_id
            if folder.is_dir():
                shutil.rmtree(str(folder), ignore_errors=True)
                deleted.append(run_id)
        return {"deleted": deleted}

    def cancel(self):
        current = self.current
        if isinstance(current, WarmHelper):
            current.stop()   # the next warm request starts and loads afresh
            return True
        if current and current.poll() is None:
            current.terminate()
            return True
        return False


def make_handler(workbench):
    class Handler(SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(HERE), **kwargs)

        def end_headers(self):
            # Revalidate page assets so a git pull shows up on reload.
            if self.path.startswith("/web/"):
                self.send_header("Cache-Control", "no-cache")
            super().end_headers()

        def log_message(self, fmt, *args):
            sys.stderr.write("[workbench] " + (fmt % args) + "\n")

        def do_GET(self):
            path = self.path.split("?", 1)[0]
            try:
                if path == "/api/listening":
                    return self._json(workbench.listening.list())
                if path == "/api/storage":
                    return self._json(list_downloads())
                if path == "/api/environment":
                    return self._json(workbench.environment())
                if path == "/api/reports":
                    return self._json(workbench.reports.list())
                if path.startswith("/api/reports/"):
                    report_id = path[len("/api/reports/"):]
                    report = workbench.reports.load(report_id)
                    download = "download=1" in self.path.partition("?")[2]
                    return self._json(report, filename=("tts-benchmark-%s.json" % report_id) if download else None)
            except BadRequest as error:
                return self._json({"ok": False, "error": str(error)}, HTTPStatus.NOT_FOUND)
            if path == "/api/config":
                return self._json({"models": MODELS, "status": workbench.status(), "maxText": MAX_TEXT,
                                   "engines": {name: r.status() for name, r in workbench.runners.items()},
                                   "helper": workbench.helper.status(), "chunking": CHUNKING,
                                   "benchmarkSuite": BENCHMARK_SUITE})
            page = "index.html" if path in ("/", "/index.html") else path.lstrip("/")
            if STATIC_NAME.match(page) and (WEB / page).is_file():
                self.path = "/web/" + page
                return super().do_GET()
            if path.startswith("/runs/") and ".." not in path and path.endswith(".wav"):
                return super().do_GET()
            self.send_error(HTTPStatus.NOT_FOUND)

        def do_HEAD(self):
            self.send_error(HTTPStatus.METHOD_NOT_ALLOWED)

        def do_POST(self):
            path = self.path.split("?", 1)[0]
            try:
                length = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(length) or b"{}")
                if path == "/api/synthesize":
                    return self._json(workbench.synthesize(body))
                if path == "/api/warm":
                    return self._json(workbench.warm(body))
                if path == "/api/delete":
                    return self._json(workbench.delete(body.get("runs")))
                if path == "/api/clear":
                    return self._json(workbench.delete(None))
                if path == "/api/reports":
                    return self._json(workbench.reports.save(body.get("report"), workbench.environment()))
                if path == "/api/listening":
                    return self._json(workbench.listening.save(body.get("session")))
                if path == "/api/listening/delete":
                    return self._json(workbench.listening.delete(body.get("id"), everything=body.get("all") is True))
                if path == "/api/storage/delete":
                    if workbench.current is not None:
                        raise BadRequest("Wait for the current run to finish before deleting a model")
                    return self._json(delete_download(body.get("model")))
                if path == "/api/reports/delete":
                    return self._json(workbench.reports.delete(body.get("id")))
                if path == "/api/cancel":
                    return self._json({"cancelled": workbench.cancel()})
                self.send_error(HTTPStatus.NOT_FOUND)
            except BadRequest as error:
                self._json({"ok": False, "error": str(error)}, HTTPStatus.BAD_REQUEST)
            except ValueError:
                self._json({"ok": False, "error": "Invalid JSON"}, HTTPStatus.BAD_REQUEST)

        def _json(self, payload, status=HTTPStatus.OK, filename=None):
            data = json.dumps(payload, indent=2 if filename else None).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            if filename:
                self.send_header("Content-Disposition", 'attachment; filename="%s"' % filename)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cli", default=os.environ.get("FLUIDAUDIO_CLI") or shutil.which("fluidaudiocli") or str(DEFAULT_CLI),
                        help="path to fluidaudiocli (default: setup.sh's build)")
    parser.add_argument("--helper", default=os.environ.get("TTS_HELPER"),
                        help="path to the warm helper (default: setup.sh's build)")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()

    RUNS.mkdir(exist_ok=True)
    workbench = Workbench([FluidAudioRunner(args.cli), MlxAudioRunner()], WarmHelper(args.helper))
    status = workbench.status()
    if not status["ready"]:
        print("fluidaudiocli not found at %s. Run Tools/tts-workbench/setup.sh or pass --cli." % args.cli)
    server = ThreadingHTTPServer(("127.0.0.1", args.port), make_handler(workbench))
    print("TTS workbench on http://127.0.0.1:%d (CLI: %s)" % (args.port, args.cli))
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        workbench.cancel()
        workbench.helper.stop()


if __name__ == "__main__":
    main()
