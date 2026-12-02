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
| B5 | **Inline-autocomplete fields** (Spotlight): the injected Backspace deleted Spotlight's selected completion instead of the letter: `saa` → `saâ` (4/7 cases at 80 ms). The U+202F work-around was keyed on the frontmost app, which is the app *behind* Spotlight. | `macos/VisKeyApp.mm` | **Open** (no worse): the U+202F work-around now covers every browser family and Spotlight (detected from its on-screen window) and is no longer sent to apps without inline completion, but the race itself remains (master and this branch both 2/14 at 80 ms in the same VM): it needs the AX-selection-aware replacement of Phase 1. |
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

## Remaining plan

* **Phase 1 — adapter hardening (≈ 1–1.5 weeks):** run the event tap on its own thread/run loop
  (main-thread UI work can no longer delay or time out the tap); AX-selection-aware replacement for
  inline-completion fields (delete the selected completion first) and drop the U+202F trick; an
  optional AX cross-check of the text left of the caret before deleting; treat more keys as word
  boundaries (Forward-Delete, Fn-arrows, focus change inside an app).
* **Phase 2 — structural option (≈ 3–5 weeks):** an InputMethodKit input method
  (`insertText:replacementRange:`, no marked text) solves ordering and the autocorrect language
  issue by construction; keep the event-tap path as a compatibility mode for apps that ignore
  `replacementRange`.
* **Test infrastructure (done in this change):** engine regression rows + property test on every
  PR; the VM harness with a pass/fail mode (`analyze.py --check`) and a self-hosted Tart workflow
  (`.github/workflows/macos-e2e.yml`, manual until a runner is registered).
