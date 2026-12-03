#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Summarises results/*.jsonl: per app/speed error rates and failure classes, and (--check) turns
them into a pass/fail verdict for CI.

Each case has: expected (correct Vietnamese), sim (engine-only replay via vksim, i.e. what VisKey
*should* put on screen), got (what the app actually contains).
  engine bug   : sim != expected
  adapter/app  : got != sim   (OS integration: injection, timing, app interference)

    python3 analyze.py                      # table of every run in results/
    python3 analyze.py -v                   # + every mismatch
    python3 analyze.py --check              # exit 1 if a run is below its threshold
    python3 analyze.py 'textedit_*' --check --min-faithful 100 --min-faithful-burst 95
"""
import argparse
import collections
import glob
import json
import os
import sys
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
TELEX_RAW = ('aa', 'aw', 'ee', 'oo', 'ow', 'uw', 'dd')


def lev(a, b):
    if a is None:
        a = ''
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def is_subseq(small, big):
    it = iter(big)
    return all(c in it for c in small)


def strip_marks(s):
    return ''.join(c for c in unicodedata.normalize('NFD', s) if unicodedata.category(c) != 'Mn')


def classify(sim, got):
    if got is None:
        return 'no-readback'
    if ' ' in got:
        return 'stray U+202F'
    if got == sim:
        return 'ok'
    if got.lower() == sim.lower():
        return 'case changed'
    if len(got) < len(sim) and is_subseq(got, sim):
        return 'lost chars'
    if len(got) > len(sim) and is_subseq(sim, got):
        return 'extra/duplicated chars'
    if strip_marks(got) == strip_marks(sim):
        return 'wrong diacritic/tone'
    gw, sw = got.split(' '), sim.split(' ')
    if len(gw) == len(sw):
        diffs = [(g, s) for g, s in zip(gw, sw) if g != s]
        if all(any(r in g.lower() for r in TELEX_RAW) or g.lower() == strip_marks(s).lower() for g, s in diffs):
            return 'raw keys leaked / not converted'
        return 'words mangled (reordered or substituted)'
    return 'garbled/other'


def substantive(sim, got):
    """True if got differs from sim beyond macOS cosmetics that also hit English text
    (capitalised first letter of the field, smart quotes)."""
    if got is None:
        return True
    g = got.replace('“', '"').replace('”', '"').replace('’', "'")
    if g[:1].lower() == sim[:1].lower():
        g = sim[:1] + g[1:]
    return g != sim


def load(pattern):
    rows = []
    for p in sorted(glob.glob(os.path.join(HERE, 'results', pattern))):
        with open(p, encoding='utf-8') as f:
            rows += [json.loads(line) for line in f]
    return rows


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('pattern', nargs='?', default='*.jsonl', help='glob inside results/')
    ap.add_argument('-v', '--verbose', action='store_true', help='list every mismatch')
    ap.add_argument('--check', action='store_true', help='exit 1 when a run is below its threshold')
    ap.add_argument('--min-faithful', type=float, default=100.0,
                    help='min %% of cases where app text == engine output, key delay > 0 (default 100)')
    ap.add_argument('--min-faithful-burst', type=float, default=95.0,
                    help='same for back-to-back keys, key delay 0 (default 95)')
    ap.add_argument('--max-engine-bugs', type=int, default=0,
                    help='max corpus cases where the engine itself is wrong (default 0)')
    ap.add_argument('--min-cases', type=int, default=5, help='a run with fewer readable cases fails')
    ap.add_argument('--informative', default='',
                    help='comma list of apps reported but not failing the check (known open issues)')
    args = ap.parse_args()

    all_rows = load(args.pattern)
    if not all_rows:
        print('no results for', args.pattern)
        return 1 if args.check else 0
    # Cases skipped by the driver (focus was not in the expected text field) are not typed at all;
    # they are left out of the rates, but a run with too few typed cases fails the check.
    groups = collections.OrderedDict()
    skipped = collections.Counter()
    for r in all_rows:
        key = (r['app'], r['im'], r['delay'], r.get('variant') or '')
        groups.setdefault(key, [])
        if r.get('skipped'):
            skipped[key] += 1
        else:
            groups[key].append(r)
    rows = [r for rs in groups.values() for r in rs]

    failures = []
    informative = {a for a in args.informative.split(',') if a}
    print('| app | IM | key delay | cases | correct vs expected | VisKey-faithful (got==engine) '
          '| CER vs engine | adapter/app failures by class |')
    print('|---|---|---|---|---|---|---|---|')
    for (app, im, d, var), rs in groups.items():
        n = len(rs)
        label = f'{app}{" (" + var + ")" if var else ""}'
        if n == 0:
            print(f'| {label} | {im} | {d} ms | 0 ({skipped[(app, im, d, var)]} skipped) | - | - | - | - |')
            if app not in informative:
                failures.append(f'{label} {d} ms: no case could be typed (focus never in the text field)')
            continue
        ok = sum(r['got'] == r['expected'] for r in rs)
        faithful = sum(r['got'] == r['sim'] for r in rs)
        chars = sum(len(r['sim']) for r in rs)
        err = sum(lev(r['got'], r['sim']) for r in rs)
        cls = collections.Counter(classify(r['sim'], r['got']) for r in rs if r['got'] != r['sim'])
        cs = ', '.join(f'{k}: {v}' for k, v in cls.most_common())
        if 'autocorrect-on' in var:
            cs += f' (substantive rewrites: {sum(substantive(r["sim"], r["got"]) for r in rs)})'
        sk = skipped[(app, im, d, var)]
        print(f'| {label} | {im} | {d} ms | {n}{f" (+{sk} skipped)" if sk else ""} | {ok} ({100 * ok / n:.0f}%) | {faithful} ({100 * faithful / n:.0f}%) '
              f'| {100 * err / max(chars, 1):.1f}% | {cs or "-"} |')
        if 'autocorrect-on' in var or app in informative:
            continue  # macOS rewrites text there by design / known open issue: informative only
        need = args.min_faithful_burst if d == 0 else args.min_faithful
        if n < min(args.min_cases, n + sk):   # small corpora (focus: 2 cases) pass when none was skipped
            failures.append(f'{label} {d} ms: only {n} readable cases')
        elif 100 * faithful / n < need:
            failures.append(f'{label} {d} ms: {100 * faithful / n:.1f}% faithful < {need}%')

    engine_bugs = {}
    for r in rows:
        if r['sim'] != r['expected']:
            engine_bugs[(r['im'], r['id'])] = r
    if args.verbose:
        print('\n## Mismatches vs engine (got != sim)')
        for (app, im, d, var), rs in groups.items():
            for r in rs:
                if r['got'] != r['sim']:
                    print(f"- {app} {im} {d}ms {r['id']}: keys `{r['keys']}` engine={r['sim']!r} got={r['got']!r} "
                          f"[{classify(r['sim'], r['got'])}]")
    if engine_bugs:
        print('\n## Engine bugs (sim != expected)')
        for r in engine_bugs.values():
            print(f"- {r['im']} {r['id']}: keys `{r['keys']}` engine={r['sim']!r} expected={r['expected']!r}")
    if len(engine_bugs) > args.max_engine_bugs:
        failures.append(f'{len(engine_bugs)} engine bug(s) > {args.max_engine_bugs}')

    if args.check:
        if failures:
            print('\nFAIL:\n  ' + '\n  '.join(failures))
            return 1
        print('\nPASS: every run meets its threshold')
    return 0


if __name__ == '__main__':
    sys.exit(main())
