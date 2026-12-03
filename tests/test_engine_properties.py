#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Property test for Backspace inside a word (Python engine), twin of test_engine_properties.cpp:
type a word, delete back to a prefix of what is on screen, then type something else — the result
must equal typing that prefix's keys + the new keys from scratch.

Words: the Telex words of tests/data/typing_regression.tsv.
Escaped words (doubled tone/modifier key) stay literal by design and are skipped, as are
deletions that move the tone (hoàng -> hòa)."""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "core"))
from viskey_engine import VisKeyEngine  # noqa: E402

ESCAPE = re.compile(r"ss|ff|rr|xx|jj|zz|ww|aaa|eee|ooo|ddd", re.I)
CONTINUATIONS = ["p", "n", "t", "a", "o", "s", "f", "j", "c", "w"]


def apply(engine, screen, keys):
    for c in keys:
        r = engine.process_backspace() if c == "\b" else engine.process_key(c)
        if r.handled:
            if r.backspaces:
                screen = screen[: max(0, len(screen) - r.backspaces)]
            screen += r.commit_text
        elif c == "\b":
            screen = screen[:-1]
        else:
            screen += c
    return screen


def fresh(keys):
    return apply(VisKeyEngine(), "", keys)


def main():
    words = set()
    with open(os.path.join(HERE, "data", "typing_regression.tsv"), encoding="utf-8") as f:
        for line in f:
            if line.startswith("#") or not line.strip():
                continue
            method, keys, _ = line.rstrip("\n").split("\t")
            if method == "telex" and "\\" not in keys:
                words.update(keys.split())
    words = sorted(w for w in words if w.isalpha() and w.isascii() and not ESCAPE.search(w))
    trials = failures = 0
    for w in words:
        full = fresh(w)
        for a in range(1, len(w)):
            prefix = w[:a]
            shown = fresh(prefix)
            if len(shown) >= len(full) or not full.startswith(shown):
                continue
            for cont in CONTINUATIONS:
                e = VisKeyEngine()
                screen = apply(e, "", w)
                screen = apply(e, screen, "\b" * (len(full) - len(shown)))
                if screen != shown:
                    continue
                screen = apply(e, screen, cont)
                want = fresh(prefix + cont)
                trials += 1
                if screen != want:
                    failures += 1
                    if failures <= 20:
                        print(f"  {w} -> delete to {shown!r} + {cont!r}: got {screen!r}, fresh typing gives {want!r}")
    if trials < 500:
        print(f"too few trials ({trials})")
        return 1
    if failures:
        print(f"PYTHON ENGINE PROPERTY TEST: {failures}/{trials} backspace trials FAILED")
        return 1
    print(f"ALL {trials} BACKSPACE-THEN-TYPE PROPERTY TRIALS PASSED (Python)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
