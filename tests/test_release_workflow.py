#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Lint of the release jobs in .github/workflows/ci.yml and windows.yml.

The macOS .dmg/.zip on a GitHub release come only from publish.sh (scripts/release_macos_signed.sh:
Developer ID signed, notarized, and the .zip is the archive the Sparkle appcast signs). A CI release
job that uploaded the unsigned CI .dmg under the same name would replace the signed one, so:
  - a release job downloads only its own platform's artifacts (never all of them, never macOS);
  - its `files` patterns match its platform's files and no macOS release file;
  - it never overwrites a release file (overwrite_files: false);
  - only scripts/release_create.sh creates the release (atomically: `gh release create` fails if
    it exists), with the same title, notes and pre-release rule as publish.sh; the upload step sends
    no name/body/prerelease, so an existing release (stable or pre-release) keeps them;
  - publish.sh never clobbers, and the shared notes describe the signed macOS build.
No PyYAML on every runner: a small indentation-based reader for the subset these workflows use.
"""

import fnmatch
import shutil
import tempfile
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
    """Steps of a job as dicts: scalar keys, 'with'/'env' maps and `run: |` blocks (as text)."""
    out = []
    cur = None
    nested = None   # "with" / "env" while inside that map
    block = None    # key of the `|` block scalar being read
    for line in job_text.splitlines():
        indent = len(line) - len(line.lstrip(" "))
        if block is not None:
            if not line.strip() or indent >= 10:
                cur[block] += line[10:] + "\n"
                continue
            block = None
        m = re.match(r"^      - (.*)$", line)
        if m:
            cur = {"with": {}, "env": {}}
            out.append(cur)
            nested = None
            line = "        " + m.group(1)
        if cur is None or not line.strip() or line.strip().startswith("#"):
            continue
        m = re.match(r"^        ([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m:
            key, value = m.group(1), m.group(2).strip()
            nested = key if key in ("with", "env") else None
            if nested is None:
                if value == "|":
                    block, cur[key] = key, ""
                else:
                    cur[key] = value
            continue
        m = re.match(r"^          ([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m and nested:
            cur[nested][m.group(1)] = m.group(2).strip()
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

        guard = [st for st in release_steps if st.get("name", "").startswith("Check release files")]
        self.assertEqual(len(guard), 1, "%s: release job needs the no-macOS-files guard step" % filename)
        run = guard[0].get("run", "")
        for s in ("find dist", "-iname '*macos*'", "-iname '*.dmg'", "-iname '*.app'", "exit 1"):
            self.assertIn(s, run, "%s: guard step must fail on macOS files (%s)" % (filename, s))

        # The release is created only by scripts/release_create.sh, before the upload step.
        create = [st for st in release_steps if st.get("id") == "create"]
        self.assertEqual(len(create), 1, filename)
        self.assertEqual(create[0].get("run"), 'bash scripts/release_create.sh "$GITHUB_REF_NAME" "$GITHUB_REPOSITORY"')
        self.assertEqual(create[0]["env"].get("GH_TOKEN"), "${{ github.token }}")
        self.assertNotIn("if", create[0], filename)

        checkout = [st for st in release_steps if st.get("uses", "").startswith("actions/checkout@")]
        self.assertEqual(len(checkout), 1, filename)
        self.assertEqual(checkout[0]["with"].get("persist-credentials"), "false", filename)

        self.assertIn("    concurrency:\n      group: release-${{ github.ref_name }}\n      cancel-in-progress: false\n",
                      release, "%s: both release jobs must share one concurrency group per tag" % filename)

        publishers = [st for st in release_steps if st.get("uses", "").startswith("softprops/action-gh-release@")]
        self.assertEqual(len(publishers), 1, filename)
        self.assertLess(release_steps.index(guard[0]), release_steps.index(create[0]), filename)
        self.assertLess(release_steps.index(create[0]), release_steps.index(publishers[0]), filename)
        st = publishers[0]
        w = st["with"]
        self.assertNotIn("if", st, filename)
        self.assertEqual(w.get("overwrite_files"), "false", "%s: must never overwrite release files" % filename)
        for key in ("name", "body", "body_path", "prerelease", "generate_release_notes", "append_body",
                    "make_latest", "draft", "tag_name", "target_commitish"):
            self.assertNotIn(key, w, "%s: the upload step must keep the release's own %s" % (filename, key))
        patterns = [p.strip() for p in re.split(r"[\n,]", w.get("files", "")) if p.strip()]
        self.assertTrue(patterns, filename)
        for p in patterns:
            self.assertTrue(p.startswith("dist/"), (filename, p))
            for f in MACOS_FILES:
                self.assertFalse(fnmatch.fnmatchcase("dist/" + f, p), "%s: files %r matches %s" % (filename, p, f))
        for f in own_files:
            self.assertTrue(any(fnmatch.fnmatchcase("dist/" + f, p) for p in patterns), (filename, f, patterns))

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
        self.assertIn('git show "$TAG:scripts/release_notes.sh" | bash -s --', src)
        # Same title and pre-release rule as scripts/release_create.sh.
        self.assertIn('--title \\"VisKey $VERSION\\"', src)
        self.assertIn('[[ "$VERSION" == *-* ]] && PRERELEASE_FLAG="--prerelease"', src)
        self.assertIn('TAG="v$VERSION"', src)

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
        for tag in ("1.0", "v1.0", "v1.2.3junk", "v1.2.3-beta 1", "v1.2.3/../x"):
            bad = subprocess.run(["bash", os.path.join(ROOT, "scripts", "release_notes.sh"), tag],
                                 capture_output=True, text=True)
            self.assertEqual(bad.returncode, 2, tag)


# Stub gh for scripts/release_create.sh: the release "exists" if $STATE/exists is there;
# `release create` is logged and creates it, unless $STATE/race (someone else created it first).
FAKE_GH = """#!/bin/bash
printf '%s\\n' "$*" >> "$STATE/log"
case "$1 $2" in
  "release view") [[ -e "$STATE/exists" ]] ;;
  "release create")
    for a in "$@"; do [[ "$prev" == --notes-file ]] && cp "$a" "$STATE/notes"; prev="$a"; done
    if [[ -e "$STATE/race" ]]; then touch "$STATE/exists"; echo "already exists" >&2; exit 1; fi
    [[ -e "$STATE/fail" ]] && exit 1
    touch "$STATE/exists" ;;
  *) echo "unexpected gh $*" >&2; exit 3 ;;
esac
"""


class ReleaseCreateTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        os.mkdir(os.path.join(self.dir, "bin"))
        gh = os.path.join(self.dir, "bin", "gh")
        with open(gh, "w") as f:
            f.write(FAKE_GH)
        os.chmod(gh, 0o755)
        self.state = os.path.join(self.dir, "state")
        os.mkdir(self.state)

    def tearDown(self):
        shutil.rmtree(self.dir)

    def run_create(self, tag, *flags):
        for flag in flags:
            open(os.path.join(self.state, flag), "w").close()
        env = dict(os.environ, STATE=self.state, PATH=os.path.join(self.dir, "bin") + os.pathsep + os.environ["PATH"])
        r = subprocess.run(["bash", os.path.join(ROOT, "scripts", "release_create.sh"), tag, "o/r"],
                           env=env, capture_output=True, text=True)
        log_path = os.path.join(self.state, "log")
        log = read(log_path).splitlines() if os.path.exists(log_path) else []
        return r, [l for l in log if l.startswith("release create")]

    def test_stable_tag_is_not_a_prerelease(self):
        r, creates = self.run_create("v1.2.0")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(len(creates), 1)
        self.assertIn("--title VisKey 1.2.0 ", creates[0])
        self.assertIn("--generate-notes", creates[0])
        self.assertIn("--verify-tag", creates[0])
        self.assertNotIn("--prerelease", creates[0])
        self.assertIn("VisKey v1.2.0 - ", read(os.path.join(self.state, "notes")))

    def test_suffixed_tag_is_a_prerelease(self):
        r, creates = self.run_create("v1.2.0-beta.7")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(len(creates), 1)
        self.assertIn("--title VisKey 1.2.0-beta.7 ", creates[0])
        self.assertTrue(creates[0].endswith(" --prerelease"), creates[0])

    def test_existing_release_is_left_alone(self):
        for tag in ("v1.2.0", "v1.2.0-beta.7"):
            r, creates = self.run_create(tag, "exists")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(creates, [])

    def test_release_created_meanwhile_keeps_its_notes(self):
        r, creates = self.run_create("v1.2.0", "race")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(len(creates), 1)
        self.assertIn("created meanwhile", r.stdout)

    def test_create_failure_fails_the_job(self):
        r, _ = self.run_create("v1.2.0", "fail")
        self.assertEqual(r.returncode, 1)


if __name__ == "__main__":
    unittest.main()
