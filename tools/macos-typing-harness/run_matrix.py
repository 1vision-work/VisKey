#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
"""Host-side orchestrator: runs the typing corpus inside a Tart VM for app x speed combos.

  python3 run_matrix.py --vm viskey-test --apps textedit,safari --delays 80,30,0 --im telex
Results: results/<app>_<im>_<delay>.jsonl  (id, tag, keys, expected, sim, got)
Requires in the VM: ~/vk/VKDrive.app (build_vkdrive.sh), /Applications/VisKey.app, TCC grants
(grant_tcc.sh). See README.md.
"""
import argparse, json, os, subprocess, sys, time, unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
VKSIM = os.path.join(ROOT, 'build_vmtest', 'vksim')

# app profile: setup shell (in VM), clear keys, prefix keys, readback extractor
APPS = {
    'textedit': dict(setup='killall TextEdit 2>/dev/null; sleep 1; open -a TextEdit; sleep 3', bundle='com.apple.TextEdit',
                     clear='{CLEAR}', prefix='', role='AXTextArea'),
    # Safari again without reopening the page, e.g. right after typing into the password field
    'safari-afterpw': dict(setup='open -W ~/vk/VKDrive.app --args focus AXTextArea; sleep 1', bundle='com.apple.Safari',
                           clear='{CLEAR}', prefix='', role='AXTextArea'),
    'safari': dict(setup='open -a Safari ~/vk/page.html; sleep 4; open -W ~/vk/VKDrive.app --args activate com.apple.Safari; '
                         'open -W ~/vk/VKDrive.app --args focus AXTextArea; sleep 1', bundle='com.apple.Safari', clear='{CLEAR}', prefix='', role='AXTextArea'),
    # corpus_focus.tsv: every case moves focus to the text input, so each starts back in the textarea
    'safari-focus': dict(setup='open -a Safari ~/vk/page.html; sleep 4; open -W ~/vk/VKDrive.app --args activate com.apple.Safari; '
                               'open -W ~/vk/VKDrive.app --args focus AXTextArea; sleep 1', bundle='com.apple.Safari',
                         clear='{CLEAR}', prefix='{AXFOCUS:AXTextArea}{SLEEP:300}', role='AXTextArea'),
    # contenteditable div (WebKit reports it as AXTextArea)
    'safari-ce': dict(setup='open -a Safari ~/vk/ce.html; sleep 4; open -W ~/vk/VKDrive.app --args activate com.apple.Safari; '
                            'open -W ~/vk/VKDrive.app --args focus AXTextArea; sleep 1', bundle='com.apple.Safari',
                      clear='{CLEAR}', prefix='', role='AXTextArea'),
    # hidden-input editor (Docs-like): the focused textarea is emptied after every input; read the title
    'safari-hidden': dict(setup='open -a Safari ~/vk/hidden.html; sleep 4; open -W ~/vk/VKDrive.app --args activate com.apple.Safari; '
                                'open -W ~/vk/VKDrive.app --args focus AXTextArea; sleep 1', bundle='com.apple.Safari',
                          clear='{CLEAR}', prefix='', role='AXTextArea', readfile='@title', extract='hxtitle'),
    'safari-url': dict(setup='open -a Safari ~/vk/page.html; sleep 4', bundle='com.apple.Safari',
                       clear='{CLEAR}', prefix='{ESC}{CMD+l}', single_line=True, role='AXTextField', skip_ids={'e08'}),
    'chrome': dict(setup='open -a "Google Chrome" ~/vk/page.html --args --no-first-run --no-default-browser-check; sleep 6; open -W ~/vk/VKDrive.app --args activate com.google.Chrome; '
                         'open -W ~/vk/VKDrive.app --args focus AXTextArea; sleep 1', bundle='com.google.Chrome', clear='{CLEAR}', prefix='',
                   role='AXTextArea'),
    'chrome-url': dict(setup='open -a "Google Chrome" ~/vk/page.html --args --no-first-run --no-default-browser-check; sleep 6', bundle='com.google.Chrome',
                       clear='{CLEAR}', prefix='{ESC}{CMD+l}', single_line=True, role='AXTextField', skip_ids={'e08'}),
    'terminal': dict(setup='open -a Terminal; sleep 3', bundle='com.apple.Terminal',
                     clear='{CTRL+e}{CTRL+u}{CMD+k}', prefix='', extract='lastline', single_line=True, role='AXTextArea'),
    # (VS Code is never quit or the file truncated behind its back: files.saveConflictResolution is
    # set to overwriteFileOnDisk by vm_e2e.sh, and every case starts with Cmd-A/Backspace anyway)
    'vscode': dict(setup='touch ~/vk/t.txt; open -a "Visual Studio Code" ~/vk/t.txt; sleep 15', bundle='com.microsoft.VSCode', clear='{CLEAR}', prefix='', role='AXTextArea',
                   readfile='~/vk/t.txt',    # Monaco exposes no AXValue: save + read the file
                   skip_ids={'e08'}),         # {CLICK} at the field's edge lands outside Monaco's text
    'spotlight': dict(setup='true', bundle=None, clear='{CLEAR}', prefix='{ESC}{SLEEP:300}{ESC}{SLEEP:400}{CMD+SPACE}{SLEEP:1500}', single_line=True,
                      role='AXTextField'),
}

def vm(args, cmd, inp=None, timeout=900):
    r = subprocess.run(['tart', 'exec'] + (['-i'] if inp is not None else []) + [args.vm, 'sh', '-c', cmd],
                       input=inp, capture_output=True, timeout=timeout)
    return r.stdout.decode('utf-8', 'replace'), r.stderr.decode('utf-8', 'replace')

def load_corpus(path):
    cases = []
    for l in open(path, encoding='utf-8'):
        if l.startswith('#') or not l.strip():
            continue
        i, k, e, t = l.rstrip('\n').split('\t')
        cases.append(dict(id=i, keys=k, expected=e.replace('\\n', '\n'), tag=t))
    return cases

def simulate(cases, im, config=''):
    inp = ''.join(f"{c['id']}\t{c['keys']}\n" for c in cases)
    opts = [o for o in config.split('+') if o]
    out = subprocess.run([VKSIM, im] + opts, input=inp.encode(), capture_output=True).stdout.decode()
    sim = {}
    for l in out.splitlines():
        i, s = l.split('\t', 1)
        sim[i] = s.replace('\\n', '\n')
    return sim

def extract(profile, got):
    if got is None:
        return None
    if profile.get('extract') == 'hxtitle':
        return got[3:] if got.startswith('HX:') else None
    if profile.get('extract') == 'lastline':
        lines = [l for l in got.split('\n') if l.strip()]
        last = lines[-1] if lines else ''
        for mark in ('% ', '$ ', '# '):
            if mark in last:
                last = last.split(mark, 1)[1]
                break
        return last.rstrip()   # Terminal pads lines with spaces; caller re-adds one if expected ends with ' '
    return got

def run_one(args, app, cases, delay, sim):
    prof = APPS[app]
    runcases = [c for c in cases if not (prof.get('single_line') and '{ENTER}' in c['keys'])
                and c['id'] not in prof.get('skip_ids', ())]
    jl = ''.join(json.dumps(dict(id=c['id'], keys=c['keys']), ensure_ascii=False) + '\n' for c in runcases)
    vm(args, 'cat > ~/vk/cases.jsonl', inp=jl.encode())
    vm(args, 'pkill -f "VKDrive.app/Contents/MacOS/VKDrive run" ; true')   # a previous run that overran --max-wait
    vm(args, prof['setup'])
    if prof.get('bundle'):
        vm(args, f'open -W ~/vk/VKDrive.app --args activate {prof["bundle"]} 2>/dev/null; sleep 1')
    q = lambda s: "'" + s.replace("'", "'\\''") + "'"
    vm(args, 'rm -f /tmp/vkrun.out; open --stdout /tmp/vkrun.out --stderr /tmp/vkrun.err ~/vk/VKDrive.app --args run '
             f'$HOME/vk/cases.jsonl {delay} {args.settle} {q(prof["clear"])} {q(prof["prefix"])} {q(prof.get("role", ""))} {q(prof.get("readfile", ""))}')
    staller = None
    if args.stall:
        # Blocks VisKey's main thread for --stall ms every --stall-gap ms while the run types
        # (VisKey must run with `debugStallHook` on; vm_e2e/run_matrix set it).
        loop = f'sh ~/vk/stall_loop.sh {args.stall} {args.stall_gap}'
        staller = subprocess.Popen(['tart', 'exec', args.vm, 'sh', '-c', loop], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    t0 = time.time()
    while True:
        out, _ = vm(args, 'cat /tmp/vkrun.out 2>/dev/null')
        if out.rstrip().endswith('DONE'):
            break
        if time.time() - t0 > args.max_wait:
            print(f'{app}: gave up after {args.max_wait} s; cases not typed yet count as missing', flush=True)
            break
        time.sleep(5)
    if staller:
        staller.kill()
        vm(args, 'pkill -f stall_loop.sh ; true')
    got = {}
    for l in out.splitlines():
        if l.startswith('{'):
            try:
                o = json.loads(l)
                got[o['id']] = o
            except json.JSONDecodeError:
                pass
    os.makedirs(os.path.join(HERE, 'results'), exist_ok=True)
    path = os.path.join(HERE, 'results', f'{app}_{args.im}_{delay}{"_" + args.variant if args.variant else ""}.jsonl')
    ok = 0
    with open(path, 'w', encoding='utf-8') as f:
        for c in runcases:
            g = got.get(c['id'], {})
            val = extract(prof, g.get('got'))
            if val is not None:
                val = unicodedata.normalize('NFC', val)
                if prof.get('extract') == 'lastline' and c['expected'].endswith(' '):
                    val += ' '
            rec = dict(app=app, im=args.im, delay=delay, id=c['id'], tag=c['tag'], keys=c['keys'],
                       expected=c['expected'], sim=sim.get(c['id']), got=val, role=g.get('role'),
                       skipped=g.get('skipped'), variant=args.variant)
            ok += val == c['expected']
            f.write(json.dumps(rec, ensure_ascii=False) + '\n')
    print(f'{app:12s} {args.im} delay={delay:3d}ms  {ok}/{len(runcases)} exact  -> {path}', flush=True)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--vm', default='viskey-test')
    ap.add_argument('--apps', default='textedit')
    ap.add_argument('--delays', default='30')
    ap.add_argument('--im', default='telex')
    ap.add_argument('--corpus')
    ap.add_argument('--only', help='comma list of case ids / tags')
    ap.add_argument('--settle', type=int, default=400)
    ap.add_argument('--variant', default='', help='label stored with results, e.g. autocorrect-on')
    ap.add_argument('--config', default='', choices=['', 'norestore', 'modern', 'norestore+modern'],
                    help='VisKey engine settings for this run (default: auto-restore on, classic orthography); '
                         'written to VisKey\'s defaults in the VM and used for the engine replay')
    ap.add_argument('--max-wait', type=int, default=5400)
    ap.add_argument('--stall', type=int, default=0, help='block VisKey\'s main thread this many ms, repeatedly, while typing')
    ap.add_argument('--stall-gap', type=int, default=700, help='ms between two stalls')
    ap.add_argument('--foreign-tap', default='', metavar='MODE:LATENCY_MS',
                    help='start another app\'s key tap behind VisKey\'s for the run (vkdrive foreigntap, e.g. recreate:2): '
                         'recreate | dropsynthetic | copy')
    ap.add_argument('--inject-path', default='', choices=['', 'session', 'proxy', 'auto'],
                    help='VisKey defaults injectPath for the run (default: VisKey\'s own default)')
    args = ap.parse_args()
    corpus = args.corpus or os.path.join(HERE, f'corpus_{args.im}.tsv')
    cases = load_corpus(corpus)
    if args.only:
        sel = set(args.only.split(','))
        cases = [c for c in cases if c['id'] in sel or c['tag'] in sel]
    opts = set(o for o in args.config.split('+') if o)
    vm(args, f'defaults write org.viskey.inputmethod inputMethod {args.im}; '
             f'defaults write org.viskey.inputmethod autoRestoreEnglish -bool {"false" if "norestore" in opts else "true"}; '
             f'defaults write org.viskey.inputmethod modernOrthography -bool {"true" if "modern" in opts else "false"}; '
             f'defaults write org.viskey.inputmethod debugStallHook -bool {"true" if args.stall else "false"}; '
             + (f'defaults write org.viskey.inputmethod injectPath {args.inject_path}; ' if args.inject_path
                else 'defaults delete org.viskey.inputmethod injectPath 2>/dev/null; ')
             + 'pkill -x VisKey; pkill -f "VKForeign.app/Contents/MacOS/vkdrive"; sleep 1; '
             # started before VisKey, so VisKey's tap (inserted at the head later) sits in front of it
             + (f'open ~/vk/VKForeign.app --args foreigntap {args.foreign_tap.replace(":", " ")}; sleep 2; ' if args.foreign_tap else '')
             + 'open /Applications/VisKey.app; sleep 3')
    sim = simulate(cases, args.im, args.config)
    for app in args.apps.split(','):
        for d in args.delays.split(','):
            run_one(args, app, cases, int(d), sim)
    if args.foreign_tap:
        vm(args, 'pkill -f "VKForeign.app/Contents/MacOS/vkdrive"; true')

if __name__ == '__main__':
    main()
