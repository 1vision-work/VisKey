#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Adds (or replaces) one VisKey release in a Sparkle 2 appcast.

Used by scripts/release_macos_signed.sh; standard library only.

    sparkle_appcast.py --in appcast.xml --out appcast.xml --version 1.1.0-beta.6 --build 412 \
        --url https://github.com/.../VisKey-1.1.0-beta.6-macOS.zip \
        --ed-signature <base64> --length 1234567 --min-os 11.0 \
        --notes-url https://github.com/1vision-work/VisKey/releases/tag/v1.1.0-beta.6 [--notes notes.md]

- --in may be missing or empty: a new feed is started.
- An item with the same shortVersionString (display version) is replaced.
- Pre-release versions (with "-") get <sparkle:channel>beta</sparkle:channel>: only builds that allow
  the beta channel see them (VKSparkle.mm: pre-release builds, or the VKUpdateBetaChannel default).
- Refuses a build number that is not above every build already in the feed for another version:
  Sparkle orders updates by sparkle:version (CFBundleVersion), never by the display version.
- Items are kept newest build first.
"""

import argparse
import email.utils
import re
import sys
import xml.etree.ElementTree as ET

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"
ET.register_namespace("sparkle", SPARKLE_NS)
ET.register_namespace("dc", DC_NS)

FEED_TITLE = "VisKey"
FEED_LINK = "https://github.com/1vision-work/VisKey"
FEED_DESCRIPTION = "VisKey for macOS updates (Sparkle 2)"
VERSION_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$")


def sp(tag):
    return "{%s}%s" % (SPARKLE_NS, tag)


def new_feed():
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = FEED_TITLE
    ET.SubElement(channel, "link").text = FEED_LINK
    ET.SubElement(channel, "description").text = FEED_DESCRIPTION
    ET.SubElement(channel, "language").text = "vi"
    return ET.ElementTree(rss)


def load(path):
    if not path:
        return new_feed()
    try:
        with open(path, "rb") as f:
            data = f.read()
    except FileNotFoundError:
        return new_feed()
    if not data.strip():
        return new_feed()
    tree = ET.ElementTree(ET.fromstring(data))
    if tree.getroot().tag != "rss" or tree.getroot().find("channel") is None:
        raise SystemExit("error: %s is not an RSS appcast" % path)
    return tree


def item_build(item):
    v = item.findtext(sp("version")) or ""
    if not v:  # Sparkle 1 style: on the enclosure
        enc = item.find("enclosure")
        v = enc.get(sp("version"), "") if enc is not None else ""
    return v.strip()


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--in", dest="inp", help="existing appcast (missing/empty: new feed)")
    ap.add_argument("--out", required=True)
    ap.add_argument("--version", required=True, help="display version, e.g. 1.1.0-beta.6")
    ap.add_argument("--build", required=True, help="CFBundleVersion (integer)")
    ap.add_argument("--url", required=True, help="download URL of the .zip")
    ap.add_argument("--ed-signature", required=True)
    ap.add_argument("--length", required=True, type=int)
    ap.add_argument("--min-os", required=True)
    ap.add_argument("--notes-url", required=True, help="full release notes (GitHub release page)")
    ap.add_argument("--notes", help="optional Markdown file shown in Sparkle's update window")
    ap.add_argument("--pub-date", help="RFC 2822 date (default: now)")
    a = ap.parse_args(argv)

    if not VERSION_RE.match(a.version):
        raise SystemExit("error: version %r is not x.y.z[-prerelease]" % a.version)
    if not re.match(r"^[1-9][0-9]*$", a.build):
        raise SystemExit("error: build %r is not a positive integer" % a.build)
    if a.length <= 0 or not a.ed_signature:
        raise SystemExit("error: missing EdDSA signature / length")

    tree = load(a.inp)
    channel = tree.getroot().find("channel")
    build = int(a.build)

    for item in list(channel.findall("item")):
        b = item_build(item)
        short = (item.findtext(sp("shortVersionString")) or "").strip()
        if short == a.version:  # re-release of the same version (e.g. a rebuilt archive)
            if b != a.build:
                print("note: replacing item %s (build %s) with build %s" % (short, b, a.build), file=sys.stderr)
            channel.remove(item)
            continue
        if b.isdigit() and int(b) >= build:
            raise SystemExit("error: the feed already has %s with build %s >= %d: raise VISKEY_BUILD_NUMBER"
                             % (short or "?", b, build))

    item = ET.Element("item")
    ET.SubElement(item, "title").text = "VisKey %s" % a.version
    ET.SubElement(item, "pubDate").text = a.pub_date or email.utils.formatdate(usegmt=True)
    ET.SubElement(item, sp("version")).text = a.build
    ET.SubElement(item, sp("shortVersionString")).text = a.version
    ET.SubElement(item, sp("minimumSystemVersion")).text = a.min_os
    if "-" in a.version:
        ET.SubElement(item, sp("channel")).text = "beta"
    ET.SubElement(item, sp("fullReleaseNotesLink")).text = a.notes_url
    if a.notes:
        with open(a.notes, encoding="utf-8") as f:
            desc = ET.SubElement(item, "description", {sp("format"): "markdown"})
            desc.text = f.read().strip()
    ET.SubElement(item, "enclosure", {
        "url": a.url,
        "length": str(a.length),
        "type": "application/octet-stream",
        sp("edSignature"): a.ed_signature,
    })

    items = channel.findall("item")
    for it in items:
        channel.remove(it)
    items.append(item)
    items.sort(key=lambda it: int(item_build(it)) if item_build(it).isdigit() else -1, reverse=True)
    for it in items:
        channel.append(it)

    ET.indent(tree, space="  ")
    tree.write(a.out, encoding="utf-8", xml_declaration=True)
    with open(a.out, "a", encoding="utf-8") as f:
        f.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
