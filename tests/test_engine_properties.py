#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Property test for Backspace inside a word (Python engine), twin of test_engine_properties.cpp:
type a word, delete back to a prefix of what is on screen, then type something else — the result
must equal typing that prefix's keys + the new keys from scratch.

Words: the Telex words of tests/data/typing_regression.tsv, run in each configuration of CONFIGS
(defaults, auto-restore off, modern orthography, and both: the configuration of the installs that
reported garbage typing).
Escaped words (doubled tone/modifier key) stay literal by design and are skipped, as are
deletions that move the tone (hoàng -> hòa). A word frozen because auto-restore is off ("nayfl" ->
"nàyl") is not an escape: deleting into it must behave like typing the remaining keys afresh."""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "core"))
from viskey_engine import EngineConfig, VisKeyEngine  # noqa: E402

ESCAPE = re.compile(r"ss|ff|rr|xx|jj|zz|ww|aaa|eee|ooo|ddd", re.I)
CONTINUATIONS = ["p", "n", "t", "a", "o", "s", "f", "j", "c", "w"]
CONFIGS = {  # name -> (auto_restore_english, modern_orthography)
    "default": (True, False),
    "norestore": (False, False),
    "modern": (True, True),
    "norestore+modern": (False, True),
}
CONFIG = EngineConfig()


def engine():
    return VisKeyEngine(EngineConfig(auto_restore_english=CONFIG.auto_restore_english,
                                     modern_orthography=CONFIG.modern_orthography))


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
    return apply(engine(), "", keys)


def run(words, name):
    trials = failures = 0
    for w in words:
        e = engine()
        full = apply(e, "", w)
        if e.word_is_escaped():
            continue  # escaped with a doubled key in this configuration ("betwee" -> "betwe"): literal by design
        for a in range(1, len(w)):
            prefix = w[:a]
            shown = fresh(prefix)
            if len(shown) >= len(full) or not full.startswith(shown):
                continue
            for cont in CONTINUATIONS:
                e = engine()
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
                        print(f"  [{name}] {w} -> delete to {shown!r} + {cont!r}: got {screen!r}, "
                              f"fresh typing gives {want!r}")
    return trials, failures


def main():
    words = set()
    with open(os.path.join(HERE, "data", "typing_regression.tsv"), encoding="utf-8") as f:
        for line in f:
            if line.startswith("#") or not line.strip():
                continue
            method, keys, _ = line.rstrip("\n").split("\t")
            if method.startswith("telex") and "\\" not in keys:
                words.update(keys.split())
    words = sorted(w for w in words if w.isalpha() and w.isascii() and not ESCAPE.search(w))
    total_trials = total_failures = 0
    for name, (restore, modern) in CONFIGS.items():
        CONFIG.auto_restore_english, CONFIG.modern_orthography = restore, modern
        trials, failures = run(words, name)
        print(f"  {name:18s} {trials - failures}/{trials} trials passed")
        if trials < 500:
            print(f"too few trials ({trials}) for {name}")
            return 1
        total_trials += trials
        total_failures += failures
    if total_failures:
        print(f"PYTHON ENGINE PROPERTY TEST: {total_failures}/{total_trials} backspace trials FAILED")
        return 1
    print(f"ALL {total_trials} BACKSPACE-THEN-TYPE PROPERTY TRIALS PASSED (Python, {len(CONFIGS)} configs)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
