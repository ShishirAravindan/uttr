"""Exercise label selection and publication order in an isolated local Git repository."""

import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest

release = runpy.run_path("Tools/release.py")
decision = release["decision"]
next_tag = release["next_tag"]
name = release["release_name"]
check = release["check_history"]


def event(*labels, merged=True, action="closed", base="main"):
    return {"action": action, "pull_request": {
        "merged": merged, "base": {"ref": base}, "merge_commit_sha": "a" * 40,
        "labels": [{"name": label} for label in labels],
    }}


class ReleaseTests(unittest.TestCase):
    def test_requests(self):
        for payload in [event(), event("bug"), event("release:minor", merged=False),
                        event("release:patch", base="other"), event("release:major", action="labeled")]:
            self.assertIsNone(decision(payload, "base"))
        for bump in ["patch", "minor", "major"]:
            self.assertEqual(decision(event("bug", "release:" + bump), "base"), (bump, "a" * 40))
        for action in ["labeled", "closed"]:
            for labels in [("release:typo",), ("release:minor", "release:major")]:
                with self.assertRaises(ValueError):
                    decision(event(*labels, action=action), "base")
        self.assertEqual(decision({"inputs": {"bump": "minor"}}, "main"), ("minor", "main"))

    def test_versions_and_titles(self):
        for bump, expected in [("patch", "v1.2.4"), ("minor", "v1.3.0"), ("major", "v2.0.0")]:
            self.assertEqual(next_tag("v1.2.3", bump, ""), expected)
        self.assertEqual(next_tag("v1.2.3", "minor", "3.0.0"), "v3.0.0")
        for bad in ["1.2.3", "v0.9.9", "v1.04.0", "v2"]:
            with self.assertRaises(ValueError):
                next_tag("v1.2.3", "minor", bad)
        self.assertEqual(name("v1.0.0", "fix(ui)!: keep grants"), "uttr v1.0.0: Keep grants")
        self.assertEqual(name("v1.0.0", "fix:"), "uttr v1.0.0")
        self.assertEqual(name("v1.0.0", "One\nTwo"), "uttr v1.0.0: One Two")

    def test_two_merges_and_recovery(self):
        original = Path.cwd()
        with tempfile.TemporaryDirectory() as directory:
            try:
                os.chdir(directory)
                def git(*args):
                    return subprocess.check_output(["git", *args], text=True).strip()
                git("init", "-q")
                revisions = []
                for title in ["start", "first", "second"]:
                    git("-c", "user.name=Fixture", "-c", "user.email=test@example.com",
                        "-c", "commit.gpgSign=false", "commit", "--allow-empty", "-qm", title)
                    revisions.append(git("rev-parse", "HEAD"))
                start, first, second = revisions
                git("tag", "v0.7.0", start)
                check("v0.7.0", first)
                git("tag", "v0.8.0", first)
                with self.assertRaises(ValueError):
                    check("v0.7.0", second)  # Tag exists but publication failed.
                check("v0.8.0", second)
                git("tag", "v0.8.1", second)
                for duplicate in [first, second]:
                    with self.assertRaises(ValueError):
                        check("v0.8.1", duplicate)
            finally:
                os.chdir(original)


if __name__ == "__main__":
    unittest.main()
