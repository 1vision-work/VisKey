#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Types a corpus like a person into the focused field of an app in the Tart VM and reads it back
through the clipboard (Cmd-A, Cmd-C, pbpaste: no Accessibility, so Chromium/Electron apps keep
their accessibility tree off exactly as on a user's machine).

  python3 human_type.py --vm vk-orca --corpus corpus_chat.tsv --profiles human,fast,burst --seed 1 \
      [--click X,Y] [--config modern] [--reps 2] [--vnc vnc://:pw@127.0.0.1:port] [--setup]

--vnc types through the VM's virtual keyboard (`tart run --vnc-experimental`, see vnc_keys.py): only
then is a held key down for the guest's window server. VKDrive's keys (CGEventPost in the guest) are
never "held", so the lost-replacement bug (VisKey's text arriving as an autorepeat of a held A) does
not show without --vnc. --setup opens the app first with run_matrix.py's profile for --app.
Profile `asis` plays the corpus keys as written ({KD:c}/{KU:c} included), 30 ms apart.

Timing model per profile: a lognormal gap between key presses, a hold time per key (a press that
comes before the previous key is released is keyboard rollover, posted as separate down/up events
with {KD:c}/{KU:c}), longer pauses after spaces/punctuation and now and then a "thinking" pause.
Results: results/human_<app>_<profile>.jsonl (id, keys, expected, sim, got).
"""
import argparse, json, os, random, subprocess, time, unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
VKSIM = os.path.join(HERE, '..', '..', 'build_vmtest', 'vksim')

PROFILES = {
    #         median gap ms, sigma, hold ms range, pause after space ms range, think-pause chance
    'human': (150, 0.45, (70, 120), (120, 450), 0.05),
    'fast':  (75, 0.40, (70, 110), (60, 200), 0.03),
    'burst': (35, 0.35, (45, 90), (30, 90), 0.0),
    'asis':  None,   # the corpus keys as written
}
UNSHIFTED = set('abcdefghijklmnopqrstuvwxyz0123456789 -=[]\\;\',./`')


def schedule(keys, prof, rng):
    """keys -> token string with explicit down/up events and sleeps (ms)."""
    if PROFILES[prof] is None:
        return keys
    med, sigma, hold, pause, think = PROFILES[prof]
    events, t, up_at = [], 0.0, {}
    for i, ch in enumerate(keys):
        if i:
            gap = med * rng.lognormvariate(0, sigma)
            prev = keys[i - 1]
            if prev in ' ,.?!':
                gap += rng.uniform(*pause)
            if rng.random() < think:
                gap += rng.uniform(500, 1500)
            t += max(gap, 8)
        if ch in UNSHIFTED:
            # A key cannot go down again before it is released (a double letter, or the same letter two
            # keys later in a fast burst): its earlier release moves to just before this press.
            if ch in up_at and events[up_at[ch]][0] >= t:
                _, kind, tok = events[up_at[ch]]
                events[up_at[ch]] = (t - 2, kind, tok)   # the press before was >= 8 ms earlier
            events.append((t, 0, '{KD:%s}' % ch))
            up_at[ch] = len(events)
            events.append((t + rng.uniform(*hold), 1, '{KU:%s}' % ch))
        else:  # shifted characters: typed whole (real Shift press, see vkTypeChar)
            events.append((t, 0, ch))
    events.sort()
    out, now = [], 0.0
    for at, _, tok in events:
        if at - now >= 1:
            out.append('{SLEEP:%d}' % round(at - now))
            now = at
        out.append(tok)
    return ''.join(out)


def vm(vmname, cmd, timeout=600):
    r = subprocess.run(['tart', 'exec', vmname, 'sh', '-c', cmd], capture_output=True, timeout=timeout)
    return r.stdout.decode('utf-8', 'replace')


def q(s):
    return "'" + s.replace("'", "'\\''") + "'"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--vm', default='vk-orca')
    ap.add_argument('--app', default='orca')
    ap.add_argument('--corpus', default=os.path.join(HERE, 'corpus_chat.tsv'))
    ap.add_argument('--profiles', default='human,fast,burst')
    ap.add_argument('--config', default='modern', help='vksim options, e.g. modern or norestore+modern')
    ap.add_argument('--click', default='', help='X,Y (points) clicked before every case to focus the field')
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--reps', type=int, default=1)
    ap.add_argument('--only', default='')
    ap.add_argument('--vnc', default='', help='vnc:// URL of `tart run --vnc-experimental`: type on the virtual keyboard')
    ap.add_argument('--setup', action='store_true', help="open --app with run_matrix.py's setup first")
    a = ap.parse_args()
    keyboard = None
    if a.vnc:
        from vnc_keys import VNCKeys
        keyboard = VNCKeys(a.vnc)
    if a.setup:
        from run_matrix import APPS
        prof = APPS[a.app]
        vm(a.vm, prof['setup'])
        if prof.get('bundle'):
            vm(a.vm, f'open -W ~/vk/VKDrive.app --args activate {prof["bundle"]}; sleep 1')
    cases = []
    for l in open(a.corpus, encoding='utf-8'):
        if l.startswith('#') or not l.strip():
            continue
        i, k, e, t = l.rstrip('\n').split('\t')
        if a.only and i not in a.only.split(','):
            continue
        cases.append(dict(id=i, keys=k, expected=e, tag=t))
    sim_in = ''.join(f"{c['id']}\t{c['keys']}\n" for c in cases)
    sim_out = subprocess.run([VKSIM, 'telex'] + [o for o in a.config.split('+') if o], input=sim_in.encode(),
                             capture_output=True).stdout.decode()
    sim = dict(l.split('\t', 1) for l in sim_out.splitlines())
    rng = random.Random(a.seed)
    D = 'open -W ~/vk/VKDrive.app --args'
    os.makedirs(os.path.join(HERE, 'results'), exist_ok=True)
    for prof in a.profiles.split(','):
        path = os.path.join(HERE, 'results', f'human_{a.app}_{prof}{"_vnc" if keyboard else ""}.jsonl')
        ok = n = 0
        with open(path, 'w', encoding='utf-8') as f:
            for rep in range(a.reps):
                for c in cases:
                    toks = schedule(c['keys'], prof, rng)
                    click = f'{D} clickat {a.click.replace(",", " ")}; sleep 0.5; ' if a.click else ''
                    if keyboard:
                        vm(a.vm, f'{click}{D} type 80 {q("{CMD+a}{BS}")}; sleep 0.4')
                        keyboard.play(toks, 30 if prof == 'asis' else 0)
                        vm(a.vm, f'sleep 0.8; printf x | pbcopy; {D} type 60 {q("{CMD+a}{CMD+c}")}; sleep 0.5')
                    else:
                        play = f'{D} type 30 {q(toks)}' if prof == 'asis' else f'{D} type 0 {q(toks)}'
                        vm(a.vm, f'{click}{D} type 80 {q("{CMD+a}{BS}")}; sleep 0.4; {play}; sleep 0.8; '
                                 f'printf x | pbcopy; {D} type 60 {q("{CMD+a}{CMD+c}")}; sleep 0.5')
                    got = unicodedata.normalize('NFC', vm(a.vm, 'LANG=en_US.UTF-8 pbpaste').rstrip('\n'))
                    if got == 'x':
                        got = None
                    good = got == c['expected']
                    ok += good
                    n += 1
                    # im / delay / variant: analyze.py reads these files with the run_matrix.py results
                    rec = dict(app=a.app, im='telex', delay=30 if prof == 'asis' else PROFILES[prof][0],
                               variant=f'human-{prof}{"-vnc" if keyboard else ""}', profile=prof, rep=rep, id=c['id'],
                               keys=c['keys'], expected=c['expected'], sim=sim.get(c['id'], ''), got=got or '', tokens=toks)
                    f.write(json.dumps(rec, ensure_ascii=False) + '\n')
                    if not good:
                        print(f'  {prof} {c["id"]}: got {got!r}\n{"":>{len(prof)+len(c["id"])+4}}want {c["expected"]!r}', flush=True)
        print(f'{a.app} {prof}: {ok}/{n} exact -> {path}', flush=True)


if __name__ == '__main__':
    main()
