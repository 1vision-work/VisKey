#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Keeps the three Linux packages in step (.github/workflows/packaging.yml runs these).

  test_linux_packaging.py depends
      The release .deb (scripts/build_linux_deb.sh) and the PPA package (debian/control) have the
      same Depends.
  test_linux_packaging.py compare <tree A> <tree B>
      Two installed package trees have the same files, directories, symlinks, modes and bytes.
      usr/share/doc and usr/share/licenses are skipped: each packaging puts the licence in its own
      place (Debian copyright file, Arch /usr/share/licenses). Top-level dot files (pacman's
      .PKGINFO, .BUILDINFO, .MTREE) are skipped too.
"""

import os
import re
import stat
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
SKIP = ("usr/share/doc", "usr/share/licenses")


def depends():
    with open(os.path.join(ROOT, "scripts", "build_linux_deb.sh"), encoding="utf-8") as f:
        deb = re.search(r"^Depends: (.*)$", f.read(), re.M).group(1).strip()
    with open(os.path.join(ROOT, "debian", "control"), encoding="utf-8") as f:
        ctl = re.search(r"^Depends: (.*)$", f.read(), re.M).group(1).strip()
    ctl = ctl.replace("${misc:Depends}, ", "")
    if deb != ctl:
        print(f"Depends differ:\n  scripts/build_linux_deb.sh: {deb}\n  debian/control:             {ctl}")
        return 1
    print(f"Depends match: {deb}")
    return 0


def tree(root):
    out = {}
    for dirpath, dirnames, filenames in os.walk(root):
        for name in dirnames + filenames:
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, root)
            # .PKGINFO, .BUILDINFO, .MTREE: pacman metadata at the top of an Arch package.
            if rel.startswith(SKIP) or (os.sep not in rel and name.startswith(".")):
                continue
            st = os.lstat(full)
            mode = stat.filemode(st.st_mode)
            if stat.S_ISLNK(st.st_mode):
                out[rel] = (mode, os.readlink(full))
            elif stat.S_ISREG(st.st_mode):
                with open(full, "rb") as f:
                    out[rel] = (mode, f.read())
            else:
                out[rel] = (mode, None)
    # Parents of skipped paths (usr/share) exist in both; empty ones left over are not compared.
    return out


def compare(a, b):
    ta, tb = tree(a), tree(b)
    problems = []
    for rel in sorted(set(ta) | set(tb)):
        if rel not in tb:
            problems.append(f"only in {a}: {rel}")
        elif rel not in ta:
            problems.append(f"only in {b}: {rel}")
        elif ta[rel][0] != tb[rel][0]:
            problems.append(f"mode differs: {rel}: {ta[rel][0]} vs {tb[rel][0]}")
        elif ta[rel][1] != tb[rel][1]:
            problems.append(f"content differs: {rel}")
    for p in problems:
        print(p)
    if problems:
        return 1
    print(f"{len(ta)} paths identical ({a} == {b})")
    return 0


def main(argv):
    if argv[1:2] == ["depends"]:
        return depends()
    if argv[1:2] == ["compare"] and len(argv) == 4:
        return compare(argv[2], argv[3])
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
