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
import wave
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
RUNS = HERE / "runs"
DEFAULT_CLI = HERE / ".fluidaudio" / "FluidAudio" / ".build" / "release" / "fluidaudiocli"
MAX_TEXT = 5000
# The first run of a model downloads and compiles it, which can take minutes.
RUN_TIMEOUT = 1800

KOKORO_VOICES = [
    "af_heart", "af_alloy", "af_aoede", "af_bella", "af_jessica", "af_kore",
    "af_nicole", "af_nova", "af_river", "af_sarah", "af_sky", "am_adam",
    "am_echo", "am_eric", "am_fenrir", "am_liam", "am_michael", "am_onyx",
    "am_puck", "am_santa", "bf_alice", "bf_emma", "bf_isabella", "bf_lily",
    "bm_daniel", "bm_fable", "bm_george", "bm_lewis",
]
# 21 English-trained voices plus five recorded in their own language (PocketTTS.md).
POCKET_VOICES = [
    "alba", "anna", "azelma", "bill_boerst", "caro_davy", "charles", "cosette", "eponine", "eve",
    "fantine", "george", "jane", "javert", "jean", "marius", "mary", "michael", "paul",
    "peter_yearsley", "stuart_bell", "vera", "estelle", "lola", "juergen", "rafael", "giovanni",
]
SEED = {"flag": "--seed", "label": "Seed", "type": "int", "min": 0, "max": 2**31 - 1}

# Each option maps to one CLI flag. Only the options listed for a model are
# shown for it and passed to it. Values come from FluidAudio v0.18.5's
# `fluidaudiocli tts --help` and its TTS sources.
MODELS = [
    {
        "id": "kokoro-ane", "name": "Kokoro 82M",
        "note": "What uttr uses today. Synthesizes each chunk at once (no streaming).",
        "options": [
            {"flag": "--voice", "label": "Voice", "type": "choice", "choices": KOKORO_VOICES, "default": "af_heart", "sweep": True},
            {"flag": "--kokoro-version", "label": "Architecture", "type": "choice",
             "choices": ["legacy", "v3"], "default": "legacy", "hint": "v3 needs macOS 15+"},
        ],
    },
    {
        "id": "chatterbox-nano", "name": "Chatterbox Nano 110M", "badge": "beta",
        "note": "Distilled Chatterbox, English. Inline tags such as [laugh], [chuckle], [sigh]. macOS 15+, ~711 MB.",
        "options": [
            dict(SEED, default=42),
            {"flag": "--extended-output", "label": "~30 s output (extra ~280 MB download)", "type": "flag", "default": False},
        ],
    },
    {
        "id": "pocket", "name": "PocketTTS",
        "note": "Streaming autoregressive model; the CLI writes the whole file, so streaming latency isn't visible here.",
        "options": [
            {"flag": "--voice", "label": "Voice", "type": "choice", "choices": POCKET_VOICES, "default": "alba", "sweep": True,
             "hint": "estelle, lola, juergen, rafael and giovanni suit their own language pack"},
            {"flag": "--language", "label": "Language pack", "type": "choice", "default": "english",
             "choices": ["english", "french_24l", "german", "german_24l", "italian", "italian_24l",
                         "portuguese", "portuguese_24l", "spanish", "spanish_24l"]},
            {"flag": "--temperature", "label": "Temperature", "type": "float", "min": 0.0, "max": 2.0,
             "step": 0.05, "default": 0.7},
            dict(SEED, default=None, hint="blank = random"),
        ],
    },
    {
        "id": "pocket-small", "name": "PocketTTS small / Phonon 31M",
        "note": "Small Pocket models on the Neural Engine. macOS 15+.",
        "options": [
            {"flag": "--model", "label": "Model", "type": "choice", "default": "phonon",
             "choices": ["phonon", "18m", "7m", "2m", "18m-refl", "7m-refl", "2m-refl"]},
            {"flag": "--voice", "label": "Voices", "type": "text", "default": "", "sweep": True,
             "hint": "blank = model default; comma-separate to try several (Phonon: en_us_Easton …)"},
            {"flag": "--temperature", "label": "Temperature", "type": "float", "min": 0.0, "max": 2.0,
             "step": 0.05, "default": None, "hint": "blank = model default"},
            dict(SEED, default=None, hint="blank = random"),
        ],
    },
    {
        "id": "supertonic3", "name": "Supertonic-3",
        "note": "Tiny and very fast, 31 languages, 44.1 kHz. OpenRAIL-M licence.",
        "options": [
            {"flag": "--voice", "label": "Voice", "type": "choice", "default": "M1", "sweep": True,
             "choices": ["M1", "M2", "M3", "M4", "M5", "F1", "F2", "F3", "F4", "F5"]},
            {"flag": "--lang", "label": "Language", "type": "text", "default": "en", "hint": "ISO-639-1"},
            {"flag": "--speed", "label": "Duration multiplier", "type": "float", "min": 0.5, "max": 2.0,
             "step": 0.05, "default": 1.05},
            {"flag": "--total-steps", "label": "Denoising steps", "type": "int", "min": 1, "max": 64, "default": 8},
        ],
    },
    {
        "id": "paradee", "name": "Paradee 8M", "badge": "beta",
        "note": "Kokoro distilled to 11 MB. The voice's language reads the text.",
        "options": [
            {"flag": "--voice", "label": "Voice", "type": "choice", "default": "af_heart", "sweep": True,
             "choices": ["af_heart", "bf_isabella", "am_puck", "bm_fable", "hf_alpha", "hm_omega", "ff_siwis", "em_alex"]},
            {"flag": "--speed", "label": "Speech rate", "type": "float", "min": 0.5, "max": 2.0, "step": 0.05, "default": 1.0},
            {"flag": "--variant", "label": "Weights", "type": "choice", "choices": ["int8", "fp32"], "default": "int8"},
            dict(SEED, default=0),
        ],
    },
    {
        "id": "neutts", "name": "NeuTTS-2E", "badge": "beta",
        "note": "Emotional speech with four speakers. macOS 15+.",
        "options": [
            {"flag": "--voice", "label": "Speaker", "type": "choice", "default": "emily", "sweep": True,
             "choices": ["emily", "paul", "sophie", "steven"]},
            {"flag": "--emotion", "label": "Emotion", "type": "choice", "default": "neutral", "sweep": True,
             "choices": ["neutral", "happy", "sad", "angry", "fearful", "disgusted", "surprised"]},
            dict(SEED, default=1234),
        ],
    },
    {
        "id": "chatterbox", "name": "Chatterbox Multilingual 520M", "badge": "slow",
        "note": "18 languages, ~2.3 GB, about 1× real time on recent Macs.",
        "options": [
            {"flag": "--lang", "label": "Language", "type": "text", "default": "en", "hint": "e.g. en, de, fr, es"},
            dict(SEED, default=42),
        ],
    },
]
MODELS_BY_ID = {m["id"]: m for m in MODELS}
RUN_ID = re.compile(r"^\d{8}-\d{6}-[0-9a-f]{6}$")
SAFE_TEXT_OPTION = re.compile(r"^[A-Za-z0-9_.\-]{0,64}$")
# Release builds of the CLI log timings to the unified log only, so read the
# JSON that --metrics writes instead of parsing console output.
METRIC_KEYS = {"load": "model_load_time_s", "synthesis": "inference_time_s", "audio": "audio_duration_s",
               "rtfx": "realtime_speed", "total": "total_time_s", "wer": "wer"}


class BadRequest(Exception):
    pass


def build_args(model, raw_options):
    """Turns validated options into CLI flags; anything not in the catalog is ignored."""
    args = []
    for option in model["options"]:
        value = raw_options.get(option["flag"], option.get("default"))
        kind = option["type"]
        if kind == "flag":
            if value is True:
                args.append(option["flag"])
            continue
        if value is None or value == "":
            continue
        if kind == "choice":
            if value not in option["choices"]:
                raise BadRequest("%s: unsupported value %r" % (option["label"], value))
        elif kind in ("int", "float"):
            try:
                number = int(value) if kind == "int" else float(value)
            except (TypeError, ValueError):
                raise BadRequest("%s must be a number" % option["label"])
            if not option["min"] <= number <= option["max"]:
                raise BadRequest("%s must be between %s and %s" % (option["label"], option["min"], option["max"]))
            value = number
        elif kind == "text":
            if not isinstance(value, str) or not SAFE_TEXT_OPTION.match(value):
                raise BadRequest("%s may only use letters, digits, '.', '_' and '-'" % option["label"])
        args += [option["flag"], str(value)]
    return args


class Workbench:
    def __init__(self, cli):
        self.cli = cli
        self.lock = threading.Lock()  # one synthesis at a time keeps timings comparable
        self.current = None
        self.current_run = None

    def status(self):
        path = Path(self.cli)
        return {"cli": str(path), "ready": path.is_file() and os.access(str(path), os.X_OK)}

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
        if not self.status()["ready"]:
            raise BadRequest("fluidaudiocli not found at %s; run setup.sh or pass --cli" % self.cli)

        run_id = time.strftime("%Y%m%d-%H%M%S-") + uuid.uuid4().hex[:6]
        out_dir = RUNS / run_id
        out_dir.mkdir(parents=True)
        wav = out_dir / ("%s.wav" % model["id"])
        command = [self.cli, "tts", "--backend", model["id"], "--text", text, "--output", str(wav)] + flags
        # Kokoro and PocketTTS also transcribe their output when --metrics is set,
        # which adds to wall time but not to the load and synthesis timings.
        metrics_path = out_dir / "metrics.json"
        command += ["--metrics", str(metrics_path)]

        with self.lock:
            started = time.monotonic()
            process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                       text=True, cwd=str(out_dir))
            self.current = process
            self.current_run = run_id
            try:
                output, peak_bytes, timed_out = _wait_with_usage(process, RUN_TIMEOUT)
            finally:
                self.current = None
                self.current_run = None
            wall = time.monotonic() - started
            if timed_out:
                output += "\n[workbench] timed out after %d s" % RUN_TIMEOUT

        (out_dir / "command.txt").write_text(" ".join(_quote(part) for part in command) + "\n")
        (out_dir / "output.log").write_text(output)
        metrics = None
        if metrics_path.is_file():
            try:
                metrics = json.loads(metrics_path.read_text())
            except ValueError:
                metrics = None
        timings = {}
        for name, key in METRIC_KEYS.items():
            value = (metrics or {}).get(key)
            if isinstance(value, (int, float)):
                timings[name] = float(value)
        if "audio" not in timings:
            timings["audio"] = _wav_seconds(wav)
        ok = process.returncode == 0 and wav.is_file() and wav.stat().st_size > 44
        return {
            "ok": ok,
            "model": model["id"],
            "run": run_id,
            "audio": "/runs/%s/%s" % (run_id, wav.name) if ok else None,
            "wall": round(wall, 3),
            "peakMemory": peak_bytes,
            "timings": timings,
            "metrics": metrics,
            "exitCode": process.returncode,
            "log": output[-6000:],
            "command": " ".join(_quote(part) for part in command[1:]),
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
        process = self.current
        if process and process.poll() is None:
            process.terminate()
            return True
        return False


def _wait_with_usage(process, timeout):
    """Collects output and reaps the process with wait4, which reports that
    process's own peak resident memory (RUSAGE_CHILDREN only keeps a running
    maximum across every child)."""
    chunks = []
    reader = threading.Thread(target=lambda: chunks.append(process.stdout.read()), daemon=True)
    reader.start()
    timed_out = []
    timer = threading.Timer(timeout, lambda: (timed_out.append(True), process.kill()))
    timer.start()
    try:
        _, status, usage = os.wait4(process.pid, 0)
    finally:
        timer.cancel()
    process.returncode = os.waitstatus_to_exitcode(status) if hasattr(os, "waitstatus_to_exitcode") else (
        -os.WTERMSIG(status) if os.WIFSIGNALED(status) else os.WEXITSTATUS(status))
    reader.join(5)
    # ru_maxrss is bytes on macOS and kilobytes on Linux.
    peak = usage.ru_maxrss if sys.platform == "darwin" else usage.ru_maxrss * 1024
    return "".join(chunks), peak, bool(timed_out)


def _wav_seconds(path):
    try:
        with wave.open(str(path), "rb") as audio:
            return audio.getnframes() / float(audio.getframerate())
    except (OSError, wave.Error, ZeroDivisionError):
        return None


def _quote(part):
    return part if re.match(r"^[A-Za-z0-9_./:=\-]+$", part) else "'" + part.replace("'", "'\\''") + "'"


def make_handler(workbench):
    class Handler(SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(HERE), **kwargs)

        def log_message(self, fmt, *args):
            sys.stderr.write("[workbench] " + (fmt % args) + "\n")

        def do_GET(self):
            path = self.path.split("?", 1)[0]
            if path == "/api/config":
                return self._json({"models": MODELS, "status": workbench.status(), "maxText": MAX_TEXT})
            if path in ("/", "/index.html"):
                self.path = "/index.html"
                return super().do_GET()
            if path.startswith("/runs/") and ".." not in path and path.endswith(".wav"):
                return super().do_GET()
            self.send_error(HTTPStatus.NOT_FOUND)

        def do_POST(self):
            path = self.path.split("?", 1)[0]
            try:
                length = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(length) or b"{}")
                if path == "/api/synthesize":
                    return self._json(workbench.synthesize(body))
                if path == "/api/delete":
                    return self._json(workbench.delete(body.get("runs")))
                if path == "/api/clear":
                    return self._json(workbench.delete(None))
                if path == "/api/cancel":
                    return self._json({"cancelled": workbench.cancel()})
                self.send_error(HTTPStatus.NOT_FOUND)
            except BadRequest as error:
                self._json({"ok": False, "error": str(error)}, HTTPStatus.BAD_REQUEST)
            except ValueError:
                self._json({"ok": False, "error": "Invalid JSON"}, HTTPStatus.BAD_REQUEST)

        def _json(self, payload, status=HTTPStatus.OK):
            data = json.dumps(payload).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cli", default=os.environ.get("FLUIDAUDIO_CLI") or shutil.which("fluidaudiocli") or str(DEFAULT_CLI),
                        help="path to fluidaudiocli (default: setup.sh's build)")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()

    RUNS.mkdir(exist_ok=True)
    workbench = Workbench(args.cli)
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


if __name__ == "__main__":
    main()
