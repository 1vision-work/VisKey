# VisKey on macOS — measured typing errors and what was fixed

Measured by running the real `VisKey.app` in a Tart VM (clone of `adk-base`, macOS 26.2, arm64)
and typing a 147-case Telex corpus (sentences, hard rhymes, tone moves, capitals, English/mixed,
in-word edits, macros) plus a VNI corpus with HID-level key events into real apps, reading the text
back over Accessibility and comparing it with the correct Vietnamese and with the engine's own
output for the same keys. Harness and how to re-run it: `tools/macos-typing-harness/README.md`.

## Findings (master @ 7d387d8) and status

| # | Problem | Where | Status |
|---|---|---|---|
| B1 | **Replacement keystrokes out of order when keys arrive back-to-back** (main-thread stall, fast rollover, remote desktop, text expanders): `Tooi ddi hojc` → `Tôọ di hoc`. 60–65 % of cases wrong in TextEdit/Safari/Terminal, 98 % in Chrome/VS Code. The Backspaces + text were posted with `CGEventPost(kCGSessionEventTap)` from inside the HID-level tap; real keys already queued behind the current one overtook them. | `macos/VisKeyApp.mm` | **Fixed**: posted through the tap proxy (`CGEventTapPostEvent`). |
| B2 | **macOS autocorrect & co. rewrite Vietnamese** (on by default): `đi` → `dì` every time, `câu` → `cầu`, `tôi` → `toi`, `thuowr` → `Thrower`; 6–7 % of cases in TextEdit/Safari. VisKey types into an English input source, so the text system "corrects" Vietnamese. | macOS settings | **Mitigated**: warning (spelling correction / inline predictive text on) + "open Keyboard settings" button on the Privacy page, sidebar dot and onboarding step 3. VisKey never changes the global setting itself. |
| B3 | **Backspace inside a word corrupted the word**: one Backspace popped one raw key although a character can come from 2–3 keys (`đ`, `ê`, tone), so deleted letters came back: `ddepj⌫⌫p` → `ddep`, `banj⌫⌫p` → `bap`, `Code⌫⌫s` → `Cos`. In a property test (type a word, delete to a prefix, type something else, compare with fresh typing) 10 654 of 39 530 trials failed. | `core/viskey_engine.hpp`/`.py` `process_backspace` | **Fixed**: the word state is rebuilt from the raw-key prefix that types what is left on screen (0 / 39 370 failures, C++ and Python). |
| B4 | **The `uơ` rhyme was impossible**: `thuowr` → `thuowr` (want `thuở`), `huow`, `khuowr`, VNI `thuo73`. `u o w` always produced `ươ`, invalid without a final, so auto-restore reverted it. | engine, horn step | **Fixed**: `uơ` after a consonant when no final yet; a final still makes `ươ` (`thương`, `người`). |
| B5 | **Inline-autocomplete fields** (Spotlight): the injected Backspace deleted Spotlight's completion instead of the letter: `saa` → `saâ` (4/7 cases at 80 ms). The U+202F work-around was keyed on the frontmost app, which is the app *behind* Spotlight. | `macos/VisKeyApp.mm` | **Fixed in Phase 1**: Spotlight (macOS 26) draws its completion after the caret without putting it in `AXValue` or the selection and computes it asynchronously, so no keystroke sequence is safe; the word is now replaced over Accessibility (select its characters, set `AXSelectedText`), identified by the focused element's pid/role. 14/14 at 80 and 30 ms (Phase 0: 4/14, 13/14). Browser families keep the U+202F work-around. |
| B6 | Telex/English collisions (`mix` → `mĩ`, `box` → `bõ`): valid Vietnamese syllables. | by design | Unchanged; type the English word with a doubled tone key (`mixx` → `mix`), now covered by regression rows. |

Checked and fine: reopen-word on Backspace over a space, held Backspace (autorepeat),
arrows/Return/mouse click resetting the word, held Shift, capitals, punctuation, numbers, long macro
expansion (34 chars in one Unicode event), password fields (VisKey bypassed, Vietnamese resumes
after leaving the field), Terminal (100 % at 30 ms once set to VI).

## Before / after

| App | Key delay | Before (master) | After (this PR) |
|---|---|---|---|
| TextEdit | 30 ms | 137/144 (95 %) | **147/147 (100 %)** |
| TextEdit | 0 ms | 55/144 (38 %) | **147/147 (100 %)** |
| Safari page textarea | 30 ms | 137/144 (95 %) | **147/147 (100 %)** |
| Safari page textarea | 0 ms | 50/144 (35 %) | **147/147 (100 %)** |
| Chrome page textarea | 30 ms | 136/144 (94 %) | **147/147 (100 %)** |
| Chrome page textarea | 0 ms | 1/45 (2 %) — 45 sentences only | **147/147 (100 %)** · sentences 45/45 (100 %) |
| VS Code (Electron) | 30 ms | 137/144 (95 %) | **146/146 (100 %)** |
| VS Code (Electron) | 0 ms | 1/45 (2 %) — 45 sentences only | **146/146 (100 %)** · sentences 45/45 (100 %) |
| Spotlight (inline completion) | 80 ms | 3/7 (43 %) (first VM); 2/14 (14 %) (same VM as after) | 2/14 (14 %) (same failures as master) |

"Correct" = the app contains exactly the right Vietnamese text. Before = `master` @ 7d387d8 with
the 144-case corpus of the first assessment; after = this branch with the 147-case corpus (3 new
in-word-Backspace cases; two corpus rows that expected the wrong thing were corrected and the
`mix tax…` row now types the English words with a doubled tone key). macOS text substitutions
(autocorrect etc.) off in both, as the harness measures VisKey itself.

## Phase 1 — adapter hardening (done)

| # | Change | Notes |
|---|---|---|
| 1.1 | The event tap runs on its own user-interactive thread with its own `CFRunLoop`. Engine/adapter state lives on that thread only; the main thread hands it settings, VI/EN, hotkeys and app switches (`CFRunLoopPerformBlock`), the tap hands UI work back with `dispatch_async(main)`. | A blocked main thread (Settings window, popover, update check) no longer delays keys or gets the tap disabled. |
| 1.2 | Backspaces + text still go out back-to-back through the tap proxy. Optional per-app pause between them: `defaults write org.viskey.inputmethod injectDelayUs -dict <bundle-id> <µs>` (≤ 20 ms, default none). | |
| 1.3 | Optional AX cross-check (`axCrossCheck`, default on): after a pause of ≥ 250 ms, a replacement first checks that the text left of the caret is the word the engine believes is there (or an earlier state of it, if the app is still drawing). Only a positive contradiction (enough text left of the caret, ending with neither the word nor an earlier state of it) resets the engine, and the key then types normally instead of deleting blindly; no text / caret 0 / less text than the word (hidden-input editors) is "unknown". Two contradictions in a row switch it off for that process. | One AX time budget per key (120 ms; 250 ms for Spotlight/search fields); an app that times out is left alone for 30 s; Chromium, Electron and Gecko apps are never inspected (asking for their focused element builds their whole AX tree). With keys < 250 ms apart the check is skipped, so fast typing never waits on AX. |
| 1.3b | Inline-completion fields (Spotlight, `AXSearchField`; identified by the focused element's pid/role, not the frontmost app): AX replacement of the word (see B5); keystroke fallback with a Forward Delete first. A half-done or timed-out AX edit is read back (and undone) before any keystroke is sent; when that cannot be told, the key is dropped rather than typed over a pending edit. | Spotlight answers AX late while it searches: larger budget there, retried per key, never backed off. |
| 1.4 | More word resets: Forward Delete, Help/Insert, any Fn/Globe key (Fn-arrows = Home/End/Page keys), Caps Lock, and focus moving inside the frontmost app (AXObserver for focused-element / focused-window changes, registered off the key path). | Re-announced or already-known elements and notifications within 200 ms of a click/key/app switch are ignored. The VI/EN and Telex/VNI hotkeys switch on the tap thread at once (an app's rule in the same step as the app switch). |

Measured in a Tart clone of `adk-base` (macOS 26.2), Phase 0 (#22 @ 13b54ce, plus only the
test stall hook) and Phase 1 in the same VM, macOS text substitutions off, Safari/Chrome address
bars with a seeded typed-URL history (`seed_history.sh`) so inline completions show up while words
are rewritten:

| App | Key delay | Phase 0 | Phase 1 |
|---|---|---|---|
| TextEdit | 30 / 0 ms | 147/147 · 147/147 | 147/147 · 147/147 |
| Safari page textarea | 30 / 0 ms | 147/147 · 147/147 | 147/147 · 147/147 |
| Safari address bar (seeded history) | 30 / 0 ms | 145/145 · 142/145 | 145/145 · **145/145** |
| Chrome page textarea | 30 / 0 ms | 147/147 · 147/147 | 147/147 · 147/147 |
| Chrome omnibox (seeded history) | 30 / 0 ms | 120/120 typed¹ · 145/145 | 145/145 · 145/145 |
| VS Code | 30 / 0 ms | 146/146 · 146/146 | 146/146 · 146/146 |
| Spotlight | 80 / 30 ms | 4/14 · 13/14 | **14/14 · 14/14** |
| TextEdit, main thread blocked 1.5 s every 2.2 s | 30 ms | 18/147 | **147/147** |
| Text replaced behind VisKey's back (AX cross-check), TextEdit / Safari | 30 ms + pauses | 4/6 · 4/6 | **6/6 · 6/6** |
| Focus moved to another field inside Safari (no key/click) | 30 ms | 0/2 | **2/2** |
| TextEdit, VNI | 30 ms | 30/30 | 30/30 |
| Pauses 300–500 ms inside words: TextEdit / Safari textarea / contenteditable / hidden-input editor | 30 ms | — | 8/8 · 8/8 · 8/8 · 8/8 |
| VI/EN hotkey immediately followed by typing (TextEdit) | 30 / 0 ms | — | 3/3 · 3/3 |

The last two rows were added after review: before those fixes (PR @ 9cb5f50) the hidden-input
editor was 0/8 (cross-check reset on every pause: `vieet`…`j` → `viêtj`) and the 0 ms toggle 0/3.

¹ The run hit the harness' time limit after 120 cases on the loaded host (all 120 correct).

## Remaining plan

* **Phase 2 — structural option (≈ 3–5 weeks):** an InputMethodKit input method
  (`insertText:replacementRange:`, no marked text) solves ordering and the autocorrect language
  issue by construction; keep the event-tap path as a compatibility mode for apps that ignore
  `replacementRange`.
* **Test infrastructure (done in this change):** engine regression rows + property test on every
  PR; the VM harness with a pass/fail mode (`analyze.py --check`) and a self-hosted Tart workflow
  (`.github/workflows/macos-e2e.yml`, manual until a runner is registered).
