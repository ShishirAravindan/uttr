"""Saved benchmark reports and the machine they were measured on."""

import json
import os
import platform
import re
import subprocess
import time
import uuid
from pathlib import Path

from catalog import BadRequest

REPORT_ID = re.compile(r"^\d{8}-\d{6}-[0-9a-f]{6}$")
MAX_REPORT_BYTES = 2_000_000


def _run(*command):
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=5).stdout.strip() or None
    except (OSError, subprocess.SubprocessError):
        return None


def _model_name():
    """The marketing name, such as "MacBook Air", which hw.model doesn't give."""
    profile = _run("system_profiler", "SPHardwareDataType") or ""
    match = re.search(r"Model Name:\s*(.+)", profile)
    return match.group(1).strip() if match else None


def environment(runners):
    """Describes this Mac and the engines, so reports say what they measured."""
    env = {"python": platform.python_version(), "engines": {}}
    if platform.system() == "Darwin":
        memsize = _run("sysctl", "-n", "hw.memsize")
        env.update({
            "machine": _run("sysctl", "-n", "hw.model"),
            "machineName": _model_name(),
            "chip": _run("sysctl", "-n", "machdep.cpu.brand_string"),
            "memoryBytes": int(memsize) if memsize and memsize.isdigit() else None,
            "os": "macOS %s (%s)" % (_run("sw_vers", "-productVersion"), _run("sw_vers", "-buildVersion")),
        })
    else:
        pages, page_size = os.sysconf("SC_PHYS_PAGES"), os.sysconf("SC_PAGE_SIZE")
        env.update({"machine": platform.machine(), "chip": platform.processor() or platform.machine(),
                    "memoryBytes": pages * page_size, "os": platform.platform()})
    for runner in runners:
        env["engines"][runner.engine] = runner.version()
    return env


class ReportStore:
    def __init__(self, folder):
        self.folder = Path(folder)

    def save(self, report, env):
        if not isinstance(report, dict) or not isinstance(report.get("rows"), list):
            raise BadRequest("A report needs rows")
        report_id = time.strftime("%Y%m%d-%H%M%S-") + uuid.uuid4().hex[:6]
        report = dict(report, id=report_id, savedAt=time.strftime("%Y-%m-%dT%H:%M:%S%z"), environment=env)
        data = json.dumps(report, indent=2)
        if len(data) > MAX_REPORT_BYTES:
            raise BadRequest("Report is too large")
        self.folder.mkdir(exist_ok=True)
        (self.folder / (report_id + ".json")).write_text(data)
        return {"id": report_id}

    def list(self):
        summaries = []
        if not self.folder.is_dir():
            return summaries
        for path in sorted(self.folder.glob("*.json"), reverse=True):
            try:
                report = json.loads(path.read_text())
            except (OSError, ValueError):
                continue
            rows = report.get("rows", [])
            summaries.append({
                "id": report.get("id", path.stem),
                "savedAt": report.get("savedAt"),
                "suite": (report.get("suite") or {}).get("id"),
                "models": sorted({(r.get("model") or {}).get("name") for r in rows} - {None}),
                "texts": len({(r.get("text") or {}).get("id") for r in rows}),
                "repeats": (report.get("procedure") or {}).get("repeats"),
                "runner": (report.get("procedure") or {}).get("runner", "cold"),
            })
        return summaries

    def path(self, report_id):
        if not isinstance(report_id, str) or not REPORT_ID.match(report_id):
            raise BadRequest("Unknown report")
        path = self.folder / (report_id + ".json")
        if not path.is_file():
            raise BadRequest("Unknown report")
        return path

    def load(self, report_id):
        return json.loads(self.path(report_id).read_text())

    def delete(self, report_id):
        self.path(report_id).unlink()
        return {"deleted": report_id}
