#!/usr/bin/env python3
"""Produce a shared, plain-text change list for GitHub and Sparkle."""

import os
import re
import subprocess
import sys


def changes(previous):
    override = os.getenv("UPDATE_NOTES", "").strip()
    if override:
        return [line.strip() for line in override.splitlines() if line.strip()]

    # A merge commit carries the PR title in the first line of its body.
    log = subprocess.check_output([
        "git", "log", "--first-parent", "--format=%s%x00%b%x00", f"{previous}..HEAD"
    ], text=True).split("\0")
    return titles(log)


def titles(log):
    items = []
    for subject, body in zip(log[::2], log[1::2]):
        title = subject.strip()
        if title.startswith("Merge pull request ") and body.strip():
            title = body.strip().splitlines()[0]
        if re.match(r"^(?:test|docs|ci|chore|build|refactor|style)(?:\([^)]*\))?!?:", title):
            continue
        title = re.sub(r"^\w+(?:\([^)]*\))?!?:\s*", "", title)
        title = re.sub(r" \(#\d+\)$", "", title).strip()
        if title:
            items.append(title[0].upper() + title[1:])
    return list(dict.fromkeys(items)) or ["Maintenance improvements."]


if __name__ == "__main__":
    print(*changes(sys.argv[1]), sep="\n")
