#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Lint of the release jobs in .github/workflows/ci.yml and windows.yml.

The macOS .dmg/.zip on a GitHub release come only from publish.sh (scripts/release_macos_signed.sh:
Developer ID signed, notarized, and the .zip is the archive the Sparkle appcast signs). A CI release
job that uploaded the unsigned CI .dmg under the same name would replace the signed one, so:
  - a release job downloads only its own platform's artifacts (never all of them, never macOS);
  - its `files` patterns match its platform's files and no macOS release file;
  - it never overwrites a release file (overwrite_files: false) and writes notes only on create;
  - publish.sh never clobbers, and the shared notes describe the signed macOS build.
No PyYAML on every runner: a small indentation-based reader for the subset these workflows use.
"""

import fnmatch
import os
import re
import subprocess
import unittest

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
WORKFLOWS = os.path.join(ROOT, ".github", "workflows")

MACOS_FILES = ["VisKey-1.1.0-beta.6-macOS.dmg", "VisKey-1.1.0-beta.6-macOS.zip", "VisKey.app"]
LINUX_FILES = ["ibus-viskey_1.1.0~beta.6_all.deb"]
WINDOWS_FILES = ["VisKey-1.1.0-beta.6-Windows-x64-portable.zip",
                 "VisKey-1.1.0-beta.6-Windows-arm64-portable.zip",
                 "VisKey-1.1.0-beta.6-Windows-Setup.exe"]


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def jobs(text):
    """{job id: job text} for the top-level `jobs:` map."""
    body = text[text.index("\njobs:\n") + len("\njobs:\n"):]
    out, cur, lines = {}, None, []
    for line in body.splitlines():
        m = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", line)
        if m:
            if cur:
                out[cur] = "\n".join(lines)
            cur, lines = m.group(1), []
        elif cur:
            lines.append(line)
    if cur:
        out[cur] = "\n".join(lines)
    return out


def steps(job_text):
    """Steps of a job as dicts: top-level keys plus a 'with' dict (scalars only)."""
    out = []
    cur = None
    in_with = False
    for line in job_text.splitlines():
        m = re.match(r"^      - (.*)$", line)
        if m:
            cur = {"with": {}}
            out.append(cur)
            in_with = False
            line = "        " + m.group(1)
        if cur is None or not line.strip() or line.strip().startswith("#"):
            continue
        m = re.match(r"^        ([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m:
            in_with = m.group(1) == "with"
            if not in_with:
                cur[m.group(1)] = m.group(2).strip()
            continue
        m = re.match(r"^          ([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m and in_with:
            cur["with"][m.group(1)] = m.group(2).strip()
    return out


def artifact_names(value):
    """Possible artifact names of an upload-artifact `name:` (literal or a ${{ a && 'x' || 'y' }})."""
    if "${{" in value:
        return re.findall(r"'([^']+)'", value)
    return [value.strip("'\"")]


class ReleaseJobTest(unittest.TestCase):
    def check_workflow(self, filename, own_files, own_artifact_prefix):
        text = read(os.path.join(WORKFLOWS, filename))
        all_jobs = jobs(text)
        self.assertIn("release", all_jobs, filename)
        release = all_jobs["release"]
        self.assertIn("startsWith(github.ref, 'refs/tags/v')", release)
        release_steps = steps(release)

        uploads = {}
        for job_id, job_text in all_jobs.items():
            for st in steps(job_text):
                if st.get("uses", "").startswith("actions/upload-artifact@"):
                    for name in artifact_names(st["with"]["name"]):
                        uploads[name] = st["with"]["path"]
        self.assertTrue(uploads, filename)

        downloads = [st for st in release_steps if st.get("uses", "").startswith("actions/download-artifact@")]
        self.assertTrue(downloads, filename)
        fetched = set()
        for st in downloads:
            sel = st["with"].get("name") or st["with"].get("pattern")
            self.assertTrue(sel, "%s: a download without name/pattern takes every artifact, macOS too" % filename)
            fetched |= {n for n in uploads if fnmatch.fnmatchcase(n, sel)}
        self.assertTrue(fetched, filename)
        for name in fetched:
            self.assertTrue(name.startswith(own_artifact_prefix), (filename, name))
            self.assertNotIn("macos", name.lower(), (filename, name))
            path = uploads[name].lower()
            self.assertFalse("macos" in path or ".dmg" in path or ".app" in path,
                             "%s: artifact %s holds macOS files (%s)" % (filename, name, uploads[name]))

        self.assertTrue(any("macos" in st.get("run", "") + st.get("name", "").lower() for st in release_steps),
                        "%s: release job needs the no-macOS-files guard step" % filename)
        self.assertNotIn("\n          body: |", release, "%s: notes come from scripts/release_notes.sh" % filename)

        publishers = [st for st in release_steps if st.get("uses", "").startswith("softprops/action-gh-release@")]
        self.assertEqual(len(publishers), 2, filename)
        for st in publishers:
            w = st["with"]
            self.assertEqual(w.get("overwrite_files"), "false", "%s: must never overwrite release files" % filename)
            patterns = [p.strip() for p in re.split(r"[\n,]", w.get("files", "")) if p.strip()]
            self.assertTrue(patterns, filename)
            for p in patterns:
                self.assertTrue(p.startswith("dist/"), (filename, p))
                for f in MACOS_FILES:
                    self.assertFalse(fnmatch.fnmatchcase("dist/" + f, p), "%s: files %r matches %s" % (filename, p, f))
            for f in own_files:
                self.assertTrue(any(fnmatch.fnmatchcase("dist/" + f, p) for p in patterns), (filename, f, patterns))
            if "body_path" in w or "body" in w:
                self.assertIn("exists == 'false'", st.get("if", ""), "%s: notes only when creating" % filename)
            else:
                self.assertIn("exists == 'true'", st.get("if", ""), filename)

    def test_ci_release_job_only_publishes_linux_files(self):
        self.check_workflow("ci.yml", LINUX_FILES, "viskey-linux")

    def test_windows_release_job_only_publishes_windows_files(self):
        self.check_workflow("windows.yml", WINDOWS_FILES, "viskey-windows")

    def test_macos_ci_dmg_is_only_a_workflow_artifact(self):
        # The parser itself: it must see the macOS .dmg artifact, or the checks above prove nothing.
        ci = jobs(read(os.path.join(WORKFLOWS, "ci.yml")))
        paths = [st["with"]["path"] for st in steps(ci["macos"])
                 if st.get("uses", "").startswith("actions/upload-artifact@")]
        self.assertIn("VisKey-*-macOS.dmg", paths)


class PublishAndNotesTest(unittest.TestCase):
    def test_publish_sh_never_clobbers(self):
        src = read(os.path.join(ROOT, "scripts", "release_macos_signed.sh"))
        self.assertNotIn("--clobber", src)
        self.assertIn("--notes-file", src)
        self.assertIn("scripts/release_notes.sh", src)

    def test_release_notes(self):
        out = subprocess.run(["bash", os.path.join(ROOT, "scripts", "release_notes.sh"), "v1.1.0-beta.6"],
                             check=True, capture_output=True, text=True).stdout
        self.assertIn("VisKey v1.1.0-beta.6", out)
        for s in ("notarize", "Developer ID", "Sparkle", "Accessibility",          # macOS: signed build
                  "not code-signed", "chưa được ký", "SmartScreen",              # Windows: unsigned
                  "ibus-viskey_*_all.deb", "CODE_SIGNING_POLICY.md", "PRIVACY.md"):
            self.assertIn(s, out)
        for s in ("ad-hoc", "this release is not signed", "right-click VisKey.app -> Open"):
            self.assertNotIn(s, out)
        bad = subprocess.run(["bash", os.path.join(ROOT, "scripts", "release_notes.sh"), "1.0"],
                             capture_output=True, text=True)
        self.assertNotEqual(bad.returncode, 0)


if __name__ == "__main__":
    unittest.main()
