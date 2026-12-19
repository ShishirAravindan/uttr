#!/usr/bin/env python3
"""Create appcast.xml beside the verified uttr.zip from a plain-text change list."""

import argparse
import html
from pathlib import Path
import shutil
import subprocess
import tempfile
from xml.etree import ElementTree

SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
DOWNLOADS = "https://github.com/ShishirAravindan/uttr/releases/download"


def release_notes(text):
    changes = [line.strip() for line in text.splitlines() if line.strip()]
    if not changes:
        raise ValueError("Provide at least one user-facing change")
    items = "".join(f"<li>{html.escape(change)}</li>" for change in changes)
    return f"<h3>What’s new</h3><ul>{items}</ul>"


def generate(args):
    if args.package.resolve() in args.key.resolve().parents:
        raise ValueError("Keep signing material outside the uploaded package")
    archive = args.package / "uttr.zip"
    prefix = f"{DOWNLOADS}/v{args.version}/"
    notes = release_notes(args.notes.read_text(encoding="utf-8"))
    if args.build <= args.previous_build:
        raise ValueError("The build must be newer than the published build")

    # Give Sparkle only this archive. Prior XML and other ZIPs would affect
    # which versions are retained and whether release notes get regenerated.
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        shutil.copyfile(archive, work / archive.name)
        (work / "uttr.html").write_text(notes, encoding="utf-8")
        subprocess.run([
            args.tools / "generate_appcast", "--ed-key-file", args.key,
            "--download-url-prefix", prefix, "--maximum-deltas", "0",
            "--embed-release-notes", work,
        ], check=True)

        feed = work / "appcast.xml"
        item, = ElementTree.parse(feed).findall("./channel/item")
        enclosure, = item.findall("enclosure")
        if (item.findtext(SPARKLE + "shortVersionString") != args.version
                or item.findtext(SPARKLE + "version") != str(args.build)
                or item.findtext("description", "").strip() != notes
                or enclosure.get("url") != prefix + archive.name
                or enclosure.get("length") != str(archive.stat().st_size)):
            raise ValueError("Generated feed does not match the release")

        signature = enclosure.get(SPARKLE + "edSignature")
        if not signature:
            raise ValueError("Missing signature. Check the app’s embedded update key.")
        subprocess.run([
            args.tools / "sign_update", "--verify", "--ed-key-file", args.key,
            archive, signature,
        ], check=True)
        shutil.copyfile(feed, args.package / feed.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--package", type=Path, required=True, help="Directory containing uttr.zip")
    parser.add_argument("--notes", type=Path, required=True, help="One plain-text change per line")
    parser.add_argument("--tools", type=Path, required=True, help="Sparkle package bin directory")
    parser.add_argument("--key", type=Path, required=True, help="Temporary private key file outside the package")
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", type=int, required=True)
    parser.add_argument("--previous-build", type=int, required=True)
    generate(parser.parse_args())
