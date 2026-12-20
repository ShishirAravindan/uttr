"""Plan releases using the merge event and the checked-out first-parent history."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys


BUMPS = ("major", "minor", "patch")
TAG = re.compile(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")


def decision(event, sha):
    if "pull_request" not in event:
        return (event.get("inputs") or {}).get("bump", "patch"), sha
    pr = event["pull_request"]
    closed = event["action"] == "closed"
    if pr["base"]["ref"] != "main" or (closed and not pr["merged"]):
        return None
    labels = [v["name"] for v in pr["labels"] if v["name"].lower().startswith("release:")]
    if not labels:
        return None
    if len(labels) != 1 or labels[0] not in {"release:" + bump for bump in BUMPS}:
        raise ValueError("Choose just one release label: release:patch, release:minor or release:major")
    if not closed:
        return None
    revision = pr["merge_commit_sha"]
    if not re.fullmatch("[a-f0-9]{40}", revision or ""):
        raise ValueError("Merged commit missing. Review the merge and dispatch manually.")
    return labels[0].split(":")[1], revision


def version(tag):
    match = TAG.fullmatch(tag)
    if not match:
        raise ValueError("Expected a vX.Y.Z release tag")
    return tuple(map(int, match.groups()))


def next_tag(previous, bump, override):
    parts = list(version(previous))
    if override:
        requested = override if override.startswith("v") else "v" + override
        if version(requested) <= tuple(parts):
            raise ValueError("The exact version must be newer than the published release")
        return requested
    index = BUMPS.index(bump)
    parts[index] += 1
    return "v" + ".".join(str(n if i <= index else 0) for i, n in enumerate(parts))


def release_name(tag, title):
    title = " ".join(title.split())
    title = re.sub(r"^[a-z]+(?:\([^)]*\))?!?:\s*", "", title).strip()
    return f"uttr {tag}" + (f": {title[0].upper() + title[1:]}" if title else "")


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def check_history(previous, revision):
    tags = [tag for tag in git("tag", "--list", "v*").splitlines() if TAG.fullmatch(tag)]
    if previous not in tags or max(tags, key=version) != previous:
        raise ValueError("Tags and published release disagree. Recover the partial release before retrying.")
    base = git("rev-parse", previous + "^{commit}")
    if base == revision or subprocess.call(["git", "merge-base", "--is-ancestor", base, revision]):
        raise ValueError("Duplicate or stale release. Check published versions before dispatching again.")


def output(**values):
    with open(os.environ["GITHUB_OUTPUT"], "a") as stream:
        for key, value in values.items():
            print(f"{key}={value}", file=stream)


def main():
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    if sys.argv[1] == "decide":
        request = decision(event, os.environ["GITHUB_SHA"])
        if request:
            output(bump=request[0], revision=request[1])
        return
    previous = os.environ["PREVIOUS"]
    check_history(previous, git("rev-parse", "HEAD"))
    if sys.argv[1] == "verify":
        return
    inputs = event.get("inputs") or {}
    tag = next_tag(previous, os.environ["BUMP"], inputs.get("version", ""))
    title = event.get("pull_request", {}).get("title") or inputs.get("title")
    if not title:
        # Anchor the fallback to the selected commit even if main has advanced.
        body = git("log", "--first-parent", "--merges", "--grep=^Merge pull request ",
                   "-1", "--format=%b", "HEAD")
        title = body.splitlines()[0] if body else ""
    output(tag=tag, version=tag[1:], name=release_name(tag, title))


if __name__ == "__main__":
    try:
        main()
    except ValueError as error:
        sys.exit(str(error))
