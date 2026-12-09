#!/bin/bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# vm_e2e.sh — end-to-end typing test of VisKey in a throw-away Tart macOS VM.
#
#   tools/macos-typing-harness/vm_e2e.sh [--base adk-base] [--apps textedit,safari,chrome,vscode]
#                                        [--delays 30,0] [--spotlight-delays 80] [--install-apps]
#                                        [--keep-vm] [--app path/to/VisKey.app]
#                                        [--copy-app "/Applications/Google Chrome.app"]...
#
# 1. builds VisKey.app (unless --app), VKDrive.app (driver) and vksim (engine replay) on the host;
# 2. `tart clone`s the base image (APFS copy-on-write; the base VM is never modified) and boots it;
# 3. installs VisKey, grants Accessibility/Input Monitoring/PostEvent (needs SIP off in the image),
#    sets VisKey + macOS text-substitution prefs;
# 4. runs the Telex corpus in each app × key delay (run_matrix.py), Spotlight with
#    corpus_autocomplete, the AX cross-check / focus-change corpora, a run with VisKey's main
#    thread stalled, a run with auto-restore off + modern orthography (unless --no-extra) and (unless --no-vni) the VNI corpus in TextEdit at 30 ms;
# 5. prints the table and exits non-zero if a run is below the thresholds (analyze.py --check);
# 6. stops and deletes the clone (unless --keep-vm).
#
# Requirements: Apple Silicon host with `tart`; a base image with a logged-in GUI session, the Tart
# guest agent (`tart exec`), passwordless sudo, SIP disabled (adk-base and Cirrus Labs images are).
# Chrome / VS Code must be installed in the image, copied in with --copy-app (fast: an .app bundle
# from the host, arm64 or universal), or installed with --install-apps (Homebrew casks, slow).
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
BASE=adk-base
VM="viskey-e2e-$$"
APPS="textedit,safari,chrome,vscode"
DELAYS="30,0"
SPOTLIGHT_DELAYS="80,30"
EXTRA=1
INSTALL_APPS=0
KEEP_VM=0
VNI=1
APP=""
CHECK_ARGS=()
COPY_APPS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --base) BASE=$2; shift 2 ;;
    --vm) VM=$2; shift 2 ;;
    --apps) APPS=$2; shift 2 ;;
    --delays) DELAYS=$2; shift 2 ;;
    --spotlight-delays) SPOTLIGHT_DELAYS=$2; shift 2 ;;
    --install-apps) INSTALL_APPS=1; shift ;;
    --keep-vm) KEEP_VM=1; shift ;;
    --no-vni) VNI=0; shift ;;
    --no-extra) EXTRA=0; shift ;;
    --app) APP=$2; shift 2 ;;
    --copy-app) COPY_APPS+=("$2"); shift 2 ;;
    --min-faithful|--min-faithful-burst|--max-engine-bugs) CHECK_ARGS+=("$1" "$2"); shift 2 ;;
    -h|--help) sed -n 2,22p "$0"; exit 0 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done

BUILD="$ROOT/build_vmtest"
mkdir -p "$BUILD"
log() { printf '\n== %s\n' "$*"; }
vmx() { tart exec "$VM" sh -c "$1"; }
vmx_in() { tart exec -i "$VM" sh -c "$1"; }   # with the host's stdin (tar pipes)

# --- 1. host builds -------------------------------------------------------------------------
if [ -z "$APP" ]; then
  log "building VisKey.app (arm64, macOS 11+)"
  APP="$BUILD/VisKey.app"
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$ROOT/macos/Info.plist" "$APP/Contents/Info.plist"
  cp "$ROOT"/macos/Resources/AppIcon.icns "$ROOT"/macos/Resources/menubar-*.png "$APP/Contents/Resources/"
  nice -n 10 clang++ -std=c++17 -O2 -fobjc-arc -mmacosx-version-min=11.0 \
    "$ROOT"/macos/VisKeyApp.mm "$ROOT"/macos/ui/*.mm \
    -framework Cocoa -framework ApplicationServices -framework Carbon -o "$APP/Contents/MacOS/VisKey"
  codesign --force --deep --sign - "$APP"
fi
log "building VKDrive.app + vksim"
nice -n 10 "$HERE/build_vkdrive.sh" "$BUILD" >/dev/null
nice -n 10 clang++ -std=c++17 -O2 "$HERE/vksim.cpp" -o "$BUILD/vksim"

# --- 2. clone + boot ------------------------------------------------------------------------
cleanup() {
  if [ "$KEEP_VM" = 0 ]; then
    tart stop "$VM" >/dev/null 2>&1 || true
    tart delete "$VM" >/dev/null 2>&1 || true
  else
    echo "VM kept: $VM (tart stop $VM && tart delete $VM)"
  fi
}
trap cleanup EXIT
log "cloning $BASE -> $VM"
tart clone "$BASE" "$VM"
# --vnc-experimental: Virtualization.framework's VNC server types on the VM's virtual keyboard (vnc_keys.py)
(tart run --no-graphics --vnc-experimental "$VM" >"$BUILD/tart-run.log" 2>&1 &)
for i in $(seq 1 60); do
  if tart exec "$VM" true >/dev/null 2>&1; then break; fi
  sleep 5
done
tart exec "$VM" true
VNC_URL=$(grep -o 'vnc://[^ ]*' "$BUILD/tart-run.log" | head -1)
sleep 20   # let the GUI session settle

# --- 3. install + permissions + prefs -------------------------------------------------------
log "installing VisKey + driver in the VM"
(cd "$(dirname "$APP")" && tar czf - "$(basename "$APP")") | \
  vmx_in 'rm -rf ~/vk && mkdir -p ~/vk && cd ~/vk && tar xzf - && sudo rm -rf /Applications/VisKey.app && sudo cp -R VisKey.app /Applications/'
(cd "$BUILD" && tar czf - VKDrive.app -C "$HERE" grant_tcc.sh set_autocorrect.sh page.html ce.html hidden.html seed_history.sh stall_loop.sh) | vmx_in 'cd ~/vk && tar xzf -'
for a in ${COPY_APPS[@]+"${COPY_APPS[@]}"}; do
  log "copying $(basename "$a") into the VM"
  (cd "$(dirname "$a")" && tar czf - "$(basename "$a")") | \
    vmx_in "cd /tmp && rm -rf '$(basename "$a")' && tar xzf - && sudo rm -rf '/Applications/$(basename "$a")' && sudo mv '$(basename "$a")' /Applications/ && /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f '/Applications/$(basename "$a")'"
done
if [ "$INSTALL_APPS" = 1 ]; then
  log "installing Chrome / VS Code (Homebrew casks)"
  vmx 'export HOMEBREW_NO_AUTO_UPDATE=1; for c in google-chrome visual-studio-code; do brew list --cask $c >/dev/null 2>&1 || brew install --cask $c; done' || true
fi
vmx 'for a in "/Applications/Google Chrome.app" "/Applications/Visual Studio Code.app"; do [ -d "$a" ] && xattr -dr com.apple.quarantine "$a"; done; true'
vmx 'sh ~/vk/grant_tcc.sh >/dev/null && sh ~/vk/set_autocorrect.sh off'
# VS Code: no welcome page, sign-in / Copilot onboarding overlay or trust prompt over the editor
vmx 'mkdir -p "$HOME/Library/Application Support/Code/User" && cat > "$HOME/Library/Application Support/Code/User/settings.json" <<JSON
{ "workbench.startupEditor": "none", "workbench.welcomePage.walkthroughs.openOnInstall": false,
  "chat.disableAIFeatures": true, "security.workspace.trust.enabled": false, "update.mode": "none",
  "telemetry.telemetryLevel": "off", "editor.accessibilitySupport": "on",
  "files.saveConflictResolution": "overwriteFileOnDisk", "files.hotExit": "off" }
JSON'
vmx 'D="defaults write org.viskey.inputmethod"
  $D vietnameseEnabled -bool true; $D smartPerAppMode -bool false; $D inputMethod telex
  $D autoRestoreEnglish -bool true; $D fixAutocomplete -bool true; $D enableMacros -bool true
  $D modernOrthography -bool false; $D quickTelex -bool false; $D onboardingDone -bool true
  $D autoUpdateCheck -bool false; $D showHUD -bool false
  $D customMacros -dict vn "Việt Nam" ko "không" dc "được" uh "ừ" ntn "như thế nào" bt "bình thường" mn "mọi người" chxh "Cộng hòa xã hội chủ nghĩa Việt Nam"
  defaults write com.apple.TextEdit RichText -int 0
  defaults write com.apple.TextEdit NSShowAppCentricOpenPanelInsteadOfUntitledFile -bool false
  defaults write -g NSCloseAlwaysConfirmsChanges -bool false
  defaults write -g ApplePersistence -bool false
  open /Applications/VisKey.app'
sleep 3

# Address bars: a typed-URL history whose hosts are Telex prefixes of corpus words, so inline
# completions show up while VisKey rewrites those words.
SEED=""
case ",$APPS," in *,safari-url,*) SEED="$SEED safari" ;; esac
case ",$APPS," in *,chrome-url,*) SEED="$SEED chrome" ;; esac
if [ -n "$SEED" ]; then
  log "seeding browser history:$SEED"
  vmx "sh ~/vk/seed_history.sh $SEED"
fi

# --- 4. typing runs -------------------------------------------------------------------------
rm -f "$HERE"/results/*.jsonl
log "typing: $APPS at $DELAYS ms"
python3 -u "$HERE/run_matrix.py" --vm "$VM" --apps "$APPS" --delays "$DELAYS"
if [ -n "$SPOTLIGHT_DELAYS" ]; then
  log "typing: Spotlight at $SPOTLIGHT_DELAYS ms"
  python3 -u "$HERE/run_matrix.py" --vm "$VM" --apps spotlight --delays "$SPOTLIGHT_DELAYS" \
    --corpus "$HERE/corpus_autocomplete.tsv"
  python3 -u "$HERE/run_matrix.py" --vm "$VM" --apps spotlight-fresh --delays "$SPOTLIGHT_DELAYS" \
    --corpus "$HERE/corpus_autocomplete.tsv"
fi

if [ "$EXTRA" = 1 ]; then
  # Text changed behind VisKey's back during a pause (AX cross-check), focus moved inside an app
  # without a key/click (AX focus observer), and VisKey's main thread blocked while typing.
  log "typing: AX cross-check, focus change, main-thread stalls, pauses in four editors, VI/EN toggle"
  python3 -u "$HERE/run_matrix.py" --vm "$VM" --apps textedit,safari --delays 30 --corpus "$HERE/corpus_axcheck.tsv" --variant axcheck
  python3 -u "$HERE/run_matrix.py" --vm "$VM" --apps safari-focus --delays 30 --corpus "$HERE/corpus_focus.tsv" --variant focus
  python3 -u "$HERE/run_matrix.py" --vm "$VM" --apps textedit --delays 30 --stall 1500 --variant stall
  # A window list that takes 1.5 s (a busy Mac with many windows): it must stay off the event tap,
  # or the system switches the tap off and keys pass unconverted / replacements go missing.
  python3 -u "$HERE/run_matrix.py" --vm "$VM" --apps textedit,safari-ce --delays 30,0 --slow-window-list 1500 --variant slowwindows
  # Pauses inside words in editors whose AX text is right (TextEdit, Safari) or tells nothing
  # (contenteditable, a hidden-input editor): the cross-check must never reset a correct word.
  python3 -u "$HERE/run_matrix.py" --vm "$VM" --apps textedit,safari,safari-ce,safari-hidden --delays 30 --corpus "$HERE/corpus_pause.tsv" --variant pause
  # Auto-restore off + modern orthography (installs that switched auto-restore off reported garbage
  # typing): Telex escapes, keyboard rollover (next word's first letter before the space) and the
  # sentences that came out wrong, replayed with the same engine settings.
  python3 -u "$HERE/run_matrix.py" --vm "$VM" --apps textedit,safari-ce --delays 30,0 --corpus "$HERE/corpus_norestore.tsv" \
    --config norestore+modern --variant norestore
  # A key still held when the next keys come (fast typing): VisKey's text must not arrive as an
  # autorepeat of the held key (it was sent as key code 0 = A: "laf" with A down -> "l"). Typed on the
  # virtual keyboard over VNC: keys VKDrive posts are never held for the window server.
  HELD_APPS="textedit safari-ce"
  case ",$APPS," in *,chrome,*) HELD_APPS="$HELD_APPS chrome" ;; esac
  for a in $HELD_APPS; do
    python3 -u "$HERE/human_type.py" --vm "$VM" --vnc "$VNC_URL" --setup --app "$a" --config '' \
      --corpus "$HERE/corpus_heldkey.tsv" --profiles asis
  done
  # VI/EN hotkey immediately followed by typing.
  python3 -u "$HERE/run_matrix.py" --vm "$VM" --apps textedit --delays 30,0 --corpus "$HERE/corpus_toggle.tsv" --variant toggle
fi

# VNI last: run_matrix switches VisKey's input method for the whole VM
if [ "$VNI" = 1 ]; then
  log "typing: TextEdit, VNI corpus, 30 ms"
  python3 -u "$HERE/run_matrix.py" --vm "$VM" --im vni --apps textedit --delays 30
fi

# --- 5. verdict -----------------------------------------------------------------------------
log "results"
python3 "$HERE/analyze.py" --check -v ${CHECK_ARGS[@]+"${CHECK_ARGS[@]}"}
