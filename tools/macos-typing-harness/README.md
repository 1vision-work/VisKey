# VisKey macOS end-to-end typing harness

Runs the real `VisKey.app` inside a throw-away Tart macOS VM, types with HID-level synthetic key
events, reads the resulting text back from the target app and compares it with:

* `expected` – the correct Vietnamese text (hand-written corpus), and
* `sim` – what the engine alone produces for the same keys (`vksim` replays the keys through
  `core/viskey_engine.hpp` exactly like `macos/VisKeyApp.mm` does).

`sim != expected` ⇒ engine bug. `got != sim` ⇒ OS-integration / app problem (injection order,
timing, autocomplete, macOS autocorrect…).

## One command

```sh
tools/macos-typing-harness/vm_e2e.sh                       # clone adk-base, run, check, delete
tools/macos-typing-harness/vm_e2e.sh --apps textedit --delays 30      # quicker
tools/macos-typing-harness/vm_e2e.sh --copy-app "/Applications/Google Chrome.app" \
                                     --copy-app "/path/to/Visual Studio Code.app"
```

It builds `VisKey.app`, `VKDrive.app` and `vksim` on the host, `tart clone`s the base image (the
base VM is never modified), installs VisKey, grants the permissions, seeds Safari/Chrome history when
an address-bar profile is requested (`seed_history.sh`), runs `run_matrix.py` for every app × key
delay, Spotlight (80 and 30 ms), the AX cross-check / focus-change corpora and a run with VisKey's
main thread blocked 1.5 s at a time (`--stall`), prints the table and exits non-zero when
`analyze.py --check` fails (defaults: 100 % of cases engine-faithful at key delays > 0, ≥ 95 % with
back-to-back keys, no engine bug in the corpus, and every run must have typed cases — a run whose
cases were all skipped because focus never reached the text field fails too). The clone is deleted
at the end (`--keep-vm` to keep it; `--no-extra` skips the cross-check/focus/stall runs). Takes ~60–90 min for the default 4 apps × 2 delays on a loaded host.

**Base image requirements:** Apple Silicon host with `tart`; macOS guest with a logged-in GUI
session, the Tart guest agent (`tart exec`), passwordless `sudo`, **SIP disabled** (TCC grants are
written into the system `TCC.db`). `adk-base` and the Cirrus Labs `macos-*-base` images qualify.
Chrome / VS Code must be in the image or be copied in with `--copy-app` (or `--install-apps`,
Homebrew casks, slow).

## CI (self-hosted Tart runner)

`.github/workflows/macos-e2e.yml` runs `vm_e2e.sh` on a runner labelled
`self-hosted, macOS, ARM64, tart`. GitHub-hosted runners can't host Tart VMs, so until such a runner
is registered the workflow is **manual** (Actions → "macOS E2E typing (Tart)" → Run workflow).
Runner setup (once, on the Apple Silicon Mac that owns the Tart images):

1. `brew install cirruslabs/cli/tart`; make sure the base image exists (`tart list`), e.g.
   `tart clone ghcr.io/cirruslabs/macos-sequoia-base:latest adk-base` (SIP is already off there;
   otherwise boot it with `tart run --recovery adk-base` and run `csrutil disable`).
2. Optionally install Google Chrome and VS Code on the host (the job copies them into the clone).
3. Register a runner: repo Settings → Actions → Runners → New self-hosted runner (macOS, ARM64),
   follow the commands, add the label `tart`, and run it as a service (`./svc.sh install && ./svc.sh start`)
   under the user that owns `~/.tart`.
4. Keep ≥ 30 GB free: a clone is copy-on-write but grows by a few GB while running.

## Files

| File | Where it runs | What it does |
|---|---|---|
| `vm_e2e.sh` | host | the whole flow above |
| `vkdrive.m` / `build_vkdrive.sh` | VM (as `VKDrive.app`) | key injector (`run`, `type`), AX readback (`read`, `readtitle`, `info`, `axinfo`), `tapdump` (logs what a HID-level tap reads), `clickat`, `stall`, `sh` |
| `vksim.cpp` | host | engine-only replay of the same key tokens (`vksim telex norestore modern` for runs with `--config`) |
| `corpus_telex.tsv`, `corpus_vni.tsv`, `corpus_autocomplete.tsv` | host | cases: `id \t keys \t expected \t tag` |
| `corpus_axcheck.tsv`, `corpus_focus.tsv` | host | text replaced over AX during a pause (cross-check), focus moved to another field without a key/click |
| `corpus_norestore.tsv` | host | auto-restore off + modern orthography (`run_matrix.py --config norestore+modern`): sentences that came out wrong on such an install, Telex `ooo` escapes, keyboard rollover (next word's first letter before the space), Backspace into those words |
| `corpus_heldkey.tsv` | host | a key still held while the next ones are typed (`{KD:a}`…`{KU:a}`): the owner's lost replacements ("làm" -> "l", "nhắn" -> "nắn", "thật" -> "tật"). Typed over VNC (`human_type.py --vnc … --profiles asis`): a key VKDrive posts is never held for the window server, so with VKDrive this corpus passes even on a build with the bug |
| `vnc_keys.py` | host | key presses on the VM's virtual keyboard through Virtualization.framework's VNC server (`tart run --vnc-experimental`); a held key is then really down in the guest |
| `keycode_output.m` | host | in how many installed keyboard layouts each virtual key code gives output; VisKey's text key code (`kVKUnicodeKeyCode` = 0x44) must give none |
| `corpus_pause.tsv`, `corpus_toggle.tsv` | host | 300–500 ms pauses inside words (the cross-check must never reset a correct word); VI/EN hotkey immediately followed by typing |
| `ce.html`, `hidden.html` | VM | a contenteditable editor, and a Docs-like editor typing into a hidden, always-emptied textarea (read back from the title) |
| `seed_history.sh safari chrome` | VM | typed-URL history (`tooi.test`, `vieet.test`, … served locally) so address bars complete while words are rewritten |
| `run_matrix.py` | host | sets up an app in the VM, runs a corpus at given key delays, writes `results/*.jsonl` |
| `analyze.py` | host | error-rate table + failure classes (`-v` every mismatch, `--check` pass/fail) |
| `grant_tcc.sh` | VM | writes Accessibility / Input Monitoring / PostEvent / ScreenCapture grants |
| `set_autocorrect.sh on\|off` | VM | toggles macOS autocorrect / auto-capitalise / text completion etc. |
| `page.html` | VM | Safari/Chrome test page (textarea, password field mirrored into the title, text input) |
| `stall_loop.sh` | VM | asks VisKey to block its main thread repeatedly (`run_matrix --stall`) |
| `human_type.py` | host | types a corpus like a person (lognormal gaps, pauses, real key overlap = rollover via `{KD:c}`/`{KU:c}`) into the focused field of any app, e.g. Orca's chat composer, and reads it back over the clipboard (no Accessibility, so Electron apps run as on a user's Mac) |
| `corpus_chat.tsv` | host | Vietnamese chat sentences, including the ones that came out wrong in Orca on a user's Mac |
| `cdp_eval.py` | VM | evaluates JavaScript in an Electron app started with `--remote-debugging-port` (renderer) or `--inspect` (main process): read an editor's text, or keep either thread busy like a loaded machine |

### Orca (Electron chat composer)

```sh
tart exec vk sh -c 'open -a /Applications/Orca.app --args --remote-debugging-port=9333 --inspect=9229'
# (dismiss onboarding, create a bot: the chat composer works without signing in)
python3 human_type.py --vm vk --click 459,576 --profiles human,fast,burst      # click = composer, in points
tart exec vk sh -c 'python3 ~/vk/cdp_eval.py 9333 "setInterval(()=>{const t=performance.now(); while(performance.now()-t<120);},130)"'   # busy renderer
```

### debugTrace

`defaults write org.viskey.inputmethod debugTrace -bool true` (VisKey picks it up at once) logs, without
any typed text: each replacement (`replace #n bs=… text=<UTF-16 units> owner=… front=… gap=… planned=…`),
where each injected event was delivered (`delivery #n: backspace|text(k) -> pid … (bundle) after … ms`,
seen by a listen-only tap at the annotated-session point, or `NOT seen … after 1000 ms`), app switches,
clicks and event-tap timeouts. Read it with `/usr/bin/log show --last 10m --predicate 'process == "VisKey"'
--style compact | grep '\[VisKey\]'` (in zsh a bare `log` is a shell builtin and prints nothing useful).

`debugSlowWindowListMs` (test hook, `run_matrix.py --slow-window-list 1500`) makes the Spotlight window
list that slow. Before 1.1.0-beta.7 that list ran inside the event tap on the first replacement after
each reset, so a busy Mac could hold the tap past the system's timeout (keys then pass unconverted and
replacements go missing); now it runs in the background and the tap must stay fast.

VisKey's test hooks (`defaults write org.viskey.inputmethod debugStallHook -bool true` — main-thread
stalls on request by distributed notification, any local process can send it — and `debugTrace`, a
log line per replacement) are off by default and only ever switched on inside these throw-away VMs.

Key token syntax (`vkdrive`): plain ASCII, plus `{BS} {DEL} {LEFT} {RIGHT} {HOME} {END} {ENTER}
{TAB} {ESC} {CLICK} {CMD+x} {CTRL+x} {OPT+x} {SLEEP:ms} {BSREP:n} {SHIFTDOWN} {SHIFTUP} {CLEAR}`,
`{KD:c}` / `{KU:c}` (key c down / up on its own: held keys, rollover; vksim treats `{KD:c}` as typing c),
and for Accessibility-side effects `{AXSET:text}` (replace the field's text), `{AXFOCUS:role}` (focus
another element), `{AXREPL:n:text}` (replace n chars left of the caret), `{AXINFO}` (print the
focused element's owner, role, value and selection from inside a run).

## Running pieces by hand

```sh
tools/macos-typing-harness/vm_e2e.sh --keep-vm --apps textedit --delays 30 --vm viskey-dev
cd tools/macos-typing-harness
python3 run_matrix.py --vm viskey-dev --apps safari,safari-url,terminal --delays 80,30,0
python3 run_matrix.py --vm viskey-dev --im vni --apps textedit --delays 30
tart exec viskey-dev sh ~/vk/set_autocorrect.sh on
python3 run_matrix.py --vm viskey-dev --apps textedit --delays 30 --variant autocorrect-on
python3 run_matrix.py --vm viskey-dev --apps textedit --delays 30 --stall 1500 --variant stall   # main thread blocked
python3 run_matrix.py --vm viskey-dev --apps textedit --delays 30 --corpus corpus_norestore.tsv --config norestore+modern --variant norestore
tart exec viskey-dev sh -c 'defaults write org.viskey.inputmethod debugTrace -bool true'           # log each replacement path
python3 analyze.py -v
tart stop viskey-dev && tart delete viskey-dev
```

App profiles in `run_matrix.py`: `textedit`, `safari` (page textarea), `safari-url`, `chrome`,
`chrome-url`, `terminal`, `vscode` (read back by saving the file: Monaco exposes no `AXValue`),
`spotlight`, `spotlight-fresh` (first word right after Cmd-Space, no {CLEAR}), `safari-afterpw`. Page text areas are focused over AX (`vkdrive focus AXTextArea`), not by coordinates.

## Gotchas learned the hard way

* A bare CLI started over `tart exec`/ssh inherits the agent's TCC identity (unsigned → can't be
  granted). That's why the driver is an app bundle started with `open`, and `grant_tcc.sh` stores
  each app's code requirement (ad-hoc signature = cdhash: re-run it after every re-sign).
* `open -W` does not block reliably from `tart exec`; `run` prints `DONE` and the host polls.
* Synthetic key events take their Unicode string from the *previous* modifier state unless a real
  Shift press is posted and the string set explicitly (`vkTypeChar`). Without that, every capital
  letter shows up one key late ("Taa" → "tAa") — a harness artefact, not a VisKey bug.
* Never type blind: `run` checks the focused element's AX role first (a TextEdit "Save As" sheet
  once swallowed a whole run).
* `osascript` to other apps triggers Automation prompts that block; `screencapture` triggers a
  Screen Recording prompt. Avoid both in unattended runs.
* Spotlight (macOS 26) draws its inline completion after the caret without putting it in `AXValue`
  or the selection, computes it asynchronously, and answers Accessibility late while it searches.
  `{AXINFO}` inside a run is the way to look at it: launching VKDrive with `open` closes Spotlight.
* `pgrep -f "<pattern>"` in a wait loop matches the loop's own command line; wait on a file instead.
* Apps downloaded from the internet must have their quarantine attribute removed, or the
  Gatekeeper dialog blocks `open`.
* Keys posted inside the guest (VKDrive, `CGEventPost`) never change the window server's record of
  which keys are down, so a `{KD:a}` from VKDrive is not a held A for macOS. Bugs that depend on a
  physically held key (an event marked as an autorepeat of it) only show with keys from the VM's
  virtual keyboard: `vm_e2e.sh` starts the VM with `--vnc-experimental` and types `corpus_heldkey.tsv`
  over VNC (`vnc_keys.py`). Setting `kCGKeyboardEventAutorepeat` to 0 on a posted event does not stop
  the window server from marking it.
