"""Saved blind head-to-head sessions, the raw material for the leaderboard."""

import json
import time
import uuid
from pathlib import Path

from catalog import BadRequest
from reports import REPORT_ID

MAX_SESSION_BYTES = 500_000


class ListeningStore:
    def __init__(self, folder):
        self.folder = Path(folder)

    def save(self, session):
        if not isinstance(session, dict) or not isinstance(session.get("contenders"), list) \
                or not isinstance(session.get("matches"), list):
            raise BadRequest("A session needs contenders and matches")
        session_id = time.strftime("%Y%m%d-%H%M%S-") + uuid.uuid4().hex[:6]
        session = dict(session, id=session_id, savedAt=time.strftime("%Y-%m-%dT%H:%M:%S%z"))
        data = json.dumps(session, indent=2)
        if len(data) > MAX_SESSION_BYTES:
            raise BadRequest("Session is too large")
        self.folder.mkdir(exist_ok=True)
        (self.folder / (session_id + ".json")).write_text(data)
        return {"id": session_id}

    def list(self):
        """Every session, oldest first, so ratings replay in the order they happened."""
        sessions = []
        if self.folder.is_dir():
            for path in sorted(self.folder.glob("*.json")):
                try:
                    sessions.append(json.loads(path.read_text()))
                except (OSError, ValueError):
                    continue
        return sessions

    def delete(self, session_id=None, everything=False):
        if everything:
            removed = [p.stem for p in self.folder.glob("*.json")] if self.folder.is_dir() else []
            for name in removed:
                (self.folder / (name + ".json")).unlink()
            return {"deleted": removed}
        if not isinstance(session_id, str) or not REPORT_ID.match(session_id):
            raise BadRequest("Unknown session")
        path = self.folder / (session_id + ".json")
        if not path.is_file():
            raise BadRequest("Unknown session")
        path.unlink()
        return {"deleted": [session_id]}
