"""Runs one synthesis as a separate process and reads back what it reports.

A runner knows how to invoke one engine's command-line tool and how to turn its
output into timings. The server owns run folders, locking and cancellation.
"""

import json
import os
import platform
import re
import shutil
import subprocess
import sys
import threading
import wave
from pathlib import Path


class FluidAudioRunner:
    """`fluidaudiocli tts`, built by setup.sh or supplied with --cli."""

    engine = "fluidaudio"
    # Release builds of the CLI log timings to the unified log only, so read the
    # JSON that --metrics writes instead of parsing console output.
    METRIC_KEYS = {"load": "model_load_time_s", "synthesis": "inference_time_s", "audio": "audio_duration_s",
                   "rtfx": "realtime_speed", "total": "total_time_s", "wer": "wer"}

    def __init__(self, cli):
        self.cli = cli

    def status(self):
        path = Path(self.cli)
        ready = path.is_file() and os.access(str(path), os.X_OK)
        return {"cli": str(path), "ready": ready,
                "problem": None if ready else "fluidaudiocli not found at %s; run setup.sh or pass --cli" % self.cli}

    def version(self):
        """The FluidAudio release the CLI was built from, when setup.sh built it."""
        # The binary lives under <package>/.build/…; find the package that built it.
        package = next((p for p in Path(self.cli).resolve().parents if (p / "Package.swift").is_file()), None)
        if package and (package / ".git").exists():
            try:
                described = subprocess.run(["git", "-C", str(package), "describe", "--tags", "--always"],
                                           capture_output=True, text=True, timeout=5).stdout.strip()
                return described or None
            except (OSError, subprocess.SubprocessError):
                return None
        return None

    def env(self):
        return None

    def command(self, model, text, flags, out_dir):
        """Returns the command and the WAV it writes."""
        wav = out_dir / ("%s.wav" % model["id"])
        # Kokoro and PocketTTS also transcribe their output when --metrics is set,
        # which adds to wall time but not to the load and synthesis timings.
        command = [self.cli, "tts", "--backend", model["id"], "--text", text, "--output", str(wav)] + flags
        command += ["--metrics", str(out_dir / "metrics.json")]
        return command, wav

    def parse(self, out_dir, output, wav):
        """Returns (timings, raw metrics) for a finished run."""
        metrics = None
        path = out_dir / "metrics.json"
        if path.is_file():
            try:
                metrics = json.loads(path.read_text())
            except ValueError:
                metrics = None
        timings = {}
        for name, key in self.METRIC_KEYS.items():
            value = (metrics or {}).get(key)
            if isinstance(value, (int, float)):
                timings[name] = float(value)
        if "audio" not in timings:
            timings["audio"] = wav_seconds(wav)
        return timings, metrics


def wait_with_usage(process, timeout):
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


def wav_seconds(path):
    try:
        with wave.open(str(path), "rb") as audio:
            return audio.getnframes() / float(audio.getframerate())
    except (OSError, wave.Error, ZeroDivisionError):
        return None


def quote(part):
    return part if re.match(r"^[A-Za-z0-9_./:=\-]+$", part) else "'" + part.replace("'", "'\\''") + "'"


class MlxAudioRunner:
    """mlx-audio's Python generator, run through uv.

    uv builds the Python environment on first use and keeps it in its own cache
    (`uv cache clean mlx-audio` removes it). Model weights download on a voice's
    first run into the Hugging Face cache, never ahead of time.
    """

    engine = "mlx-audio"
    PACKAGE = "mlx-audio==0.6.9"
    PYTHON = "3.12"
    PROCESSING = re.compile(r"Processing time:\s*([0-9.]+)s")
    PEAK = re.compile(r"Peak memory usage:\s*([0-9.]+)GB")

    def __init__(self, uv=None):
        self.uv = uv or shutil.which("uv")

    def status(self):
        if platform.system() != "Darwin" or platform.machine() != "arm64":
            return {"ready": False, "problem": "mlx-audio needs an Apple silicon Mac"}
        if not self.uv:
            return {"ready": False, "problem": "uv not found on PATH; install it to use the mlx-audio voices"}
        return {"ready": True, "problem": None, "uv": self.uv}

    def version(self):
        return self.PACKAGE

    def env(self):
        # Progress bars are carriage-return noise in a saved log.
        return dict(os.environ, HF_HUB_DISABLE_PROGRESS_BARS="1", TQDM_DISABLE="1")

    def command(self, model, text, flags, out_dir):
        prefix = model["id"].replace(".", "-")
        command = [self.uv, "tool", "run", "--python", self.PYTHON, "--from", self.PACKAGE, "mlx_audio.tts.generate",
                   "--model", model["repo"], "--text", text, "--output_path", str(out_dir),
                   "--file_prefix", prefix, "--join_audio", "--audio_format", "wav", "--verbose"] + flags
        return command, out_dir / (prefix + ".wav")

    def parse(self, out_dir, output, wav):
        audio = wav_seconds(wav)
        processing = [float(v) for v in self.PROCESSING.findall(output)]
        timings = {"audio": audio}
        if processing:
            timings["synthesis"] = sum(processing)
            if audio:
                timings["rtfx"] = audio / timings["synthesis"]
        peaks = [float(v) for v in self.PEAK.findall(output)]
        metrics = {"mlx_peak_memory_gb": max(peaks)} if peaks else None
        return timings, metrics
