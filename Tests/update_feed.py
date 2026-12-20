"""Exercise the release note and appcast checks without a keychain or network."""

import os
from pathlib import Path
import runpy
from types import SimpleNamespace
import tempfile
import unittest
from unittest.mock import patch

notes = runpy.run_path("Tools/update-notes.py")
feed = runpy.run_path("Tools/create-appcast.py")


class FeedTests(unittest.TestCase):
    def test_titles(self):
        self.assertEqual(notes["titles"]([
            "Merge pull request #8 from owner/topic", "feat(app): add updates\n\nWhy",
            "docs: release process", "", "fix: keep grants (#7)", "",
            "fix: keep grants", "",
        ]), ["Add updates", "Keep grants"])
        with patch.dict(os.environ, UPDATE_NOTES="First\n\nSecond"):
            self.assertEqual(notes["changes"]("unused"), ["First", "Second"])

    def test_plain_text(self):
        html = feed["release_notes"]("A & B\n<img src='remote'>")
        self.assertIn("<li>A &amp; B</li>", html)
        self.assertNotIn("<img", html)
        with self.assertRaises(ValueError):
            feed["release_notes"]("  ")

    def test_ensure_feed_matches_archive(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            package = work / "package"
            package.mkdir()
            (package / "uttr.zip").write_bytes(b"fixture")
            (work / "notes").write_text("Hello")
            args = SimpleNamespace(package=package, notes=work / "notes", tools=work,
                                   key=work / "key", version="1.2.3", build=11, previous_build=10)
            expected = f"""<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
            <channel><item><sparkle:version>11</sparkle:version>
            <sparkle:shortVersionString>1.2.3</sparkle:shortVersionString>
            <description><![CDATA[{feed['release_notes']('Hello')}]]></description>
            <enclosure sparkle:edSignature="fixture" length="7" url="{feed['DOWNLOADS']}/v1.2.3/uttr.zip"/>
            </item></channel></rss>"""

            def tool(command, check):
                if command[0].name == "generate_appcast":
                    (command[-1] / "appcast.xml").write_text(xml)
                else:
                    self.assertEqual(command[-2:], [package / "uttr.zip", "fixture"])
                    self.assertTrue(check)

            with patch("subprocess.run", side_effect=tool):
                for xml in [expected.replace('length="7"', 'length="8"'),
                            expected.replace("1.2.3/uttr.zip", "latest/uttr.zip"),
                            expected.replace('sparkle:edSignature="fixture"', ''),
                            expected.replace(">11<", ">12<"), expected.replace("Hello", "Wrong")]:
                    with self.assertRaises(ValueError):
                        feed["generate"](args)
                    self.assertFalse((package / "appcast.xml").exists())
                xml = expected
                args.previous_build = 11
                with self.assertRaises(ValueError):
                    feed["generate"](args)
                args.previous_build = 10
                feed["generate"](args)
                self.assertEqual((package / "appcast.xml").read_text(), expected)


if __name__ == "__main__":
    unittest.main()
