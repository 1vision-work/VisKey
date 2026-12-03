#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Tests scripts/sparkle_appcast.py (the appcast written by scripts/release_macos_signed.sh)."""

import os
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts"))
import sparkle_appcast as sa  # noqa: E402

SP = "{%s}" % sa.SPARKLE_NS


class AppcastTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.feed = os.path.join(self.dir.name, "appcast.xml")

    def tearDown(self):
        self.dir.cleanup()

    def add(self, version, build, **kw):
        args = ["--in", self.feed, "--out", self.feed, "--version", version, "--build", str(build),
                "--url", "https://example.invalid/VisKey-%s-macOS.zip" % version,
                "--ed-signature", "c2ln", "--length", "123", "--min-os", "11.0",
                "--notes-url", "https://github.com/1vision-work/VisKey/releases/tag/v%s" % version,
                "--pub-date", "Thu, 03 Dec 2026 00:00:00 GMT"]
        for k, v in kw.items():
            args += ["--" + k.replace("_", "-"), v]
        return sa.main(args)

    def items(self):
        return ET.parse(self.feed).getroot().find("channel").findall("item")

    def test_new_feed_and_fields(self):
        self.add("1.1.0-beta.6", 70)
        (item,) = self.items()
        self.assertEqual(item.findtext(SP + "version"), "70")
        self.assertEqual(item.findtext(SP + "shortVersionString"), "1.1.0-beta.6")
        self.assertEqual(item.findtext(SP + "channel"), "beta")
        self.assertEqual(item.findtext(SP + "minimumSystemVersion"), "11.0")
        self.assertIn("releases/tag/v1.1.0-beta.6", item.findtext(SP + "fullReleaseNotesLink"))
        enc = item.find("enclosure")
        self.assertEqual(enc.get(SP + "edSignature"), "c2ln")
        self.assertEqual(enc.get("length"), "123")

    def test_published_feed_without_items(self):
        # The feed on the 'appcast' branch starts as a channel with no items.
        with open(self.feed, "w", encoding="utf-8") as f:
            f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                    '<rss version="2.0" xmlns:sparkle="%s" xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
                    '  <channel>\n    <title>VisKey</title>\n    <description>VisKey macOS updates</description>\n'
                    '  </channel>\n</rss>\n' % sa.SPARKLE_NS)
        self.add("1.1.0-beta.6", 70)
        root = ET.parse(self.feed).getroot()
        self.assertEqual(root.find("channel").findtext("description"), "VisKey macOS updates")
        self.assertEqual([i.findtext(SP + "version") for i in self.items()], ["70"])

    def test_previous_feed_signature_is_dropped(self):
        # The published feed carries sign_update's embedded signature; the new feed is re-signed.
        self.add("1.1.0-beta.6", 70)
        with open(self.feed, "a", encoding="utf-8") as f:
            f.write("<!-- sparkle-signatures:\nedSignature: c2ln\nlength: 1\n-->\n")
        self.add("1.1.0-beta.7", 71)
        with open(self.feed, encoding="utf-8") as f:
            self.assertNotIn("sparkle-signatures", f.read())
        self.assertEqual([i.findtext(SP + "version") for i in self.items()], ["71", "70"])

    def test_stable_has_no_channel_and_order_newest_first(self):
        self.add("1.1.0-beta.6", 70)
        self.add("1.1.0", 80)
        items = self.items()
        self.assertEqual([i.findtext(SP + "version") for i in items], ["80", "70"])
        self.assertIsNone(items[0].find(SP + "channel"))

    def test_replace_same_version(self):
        self.add("1.1.0-beta.6", 70)
        self.add("1.1.0-beta.6", 71)
        self.assertEqual([i.findtext(SP + "version") for i in self.items()], ["71"])

    def test_refuses_build_not_above_feed(self):
        self.add("1.1.0-beta.6", 70)
        with self.assertRaises(SystemExit):
            self.add("1.1.0-beta.7", 70)
        with self.assertRaises(SystemExit):
            self.add("1.1.0-beta.7", 12)

    def test_markdown_notes(self):
        notes = os.path.join(self.dir.name, "notes.md")
        with open(notes, "w", encoding="utf-8") as f:
            f.write("- Sửa lỗi gõ dấu\n")
        self.add("1.1.0", 80, notes=notes)
        desc = self.items()[0].find("description")
        self.assertEqual(desc.get(SP + "format"), "markdown")
        self.assertIn("Sửa lỗi", desc.text)

    def test_bad_inputs(self):
        with self.assertRaises(SystemExit):
            self.add("v1.1", 80)
        with self.assertRaises(SystemExit):
            self.add("1.1.0", "0")


if __name__ == "__main__":
    unittest.main()
