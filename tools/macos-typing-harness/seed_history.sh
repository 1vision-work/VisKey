#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# seed_history.sh — runs in a THROW-AWAY TEST VM ONLY: it edits /etc/hosts and runs a root HTTP
# server on port 80. Never run it on a real machine. Gives Safari and Chrome a typed-URL history whose host names
# are Telex key prefixes of corpus words (tooi.test, vieet.test, ...), so their address bars show
# inline completions exactly while VisKey rewrites those words (the omnibox race of B5).
# The hosts resolve to 127.0.0.1 and a local HTTP server answers, so the visits succeed.
SEEDS="tooi vieet nguwowi hojc ddi tieeng khoong laf raat cuar xuaan trowi"
for s in $SEEDS; do
  grep -q " $s.test\$" /etc/hosts || echo "127.0.0.1 $s.test" | sudo tee -a /etc/hosts >/dev/null
done
sudo dscacheutil -flushcache 2>/dev/null
mkdir -p /tmp/vkseed && echo '<html><title>seed</title>ok</html>' > /tmp/vkseed/index.html
pgrep -f "http.server 80" >/dev/null || (cd /tmp/vkseed && sudo nohup python3 -m http.server 80 >/dev/null 2>&1 &)
sleep 1
D=~/vk/VKDrive.app
# VisKey off while seeding (the URLs are raw keys)
defaults write org.viskey.inputmethod vietnameseEnabled -bool false; pkill -x VisKey; sleep 1; open /Applications/VisKey.app; sleep 2
for app in "$@"; do
  case $app in
    safari) open -a Safari; B=com.apple.Safari ;;
    chrome) open -a "Google Chrome" --args --no-first-run --no-default-browser-check; B=com.google.Chrome ;;
  esac
  sleep 5; open -W $D --args activate $B
  K=""
  for s in $SEEDS $SEEDS; do K="$K{ESC}{CMD+l}{SLEEP:300}http://$s.test/{ENTER}{SLEEP:1200}"; done
  open -W $D --args type 40 "$K"
done
defaults write org.viskey.inputmethod vietnameseEnabled -bool true; pkill -x VisKey; sleep 1; open /Applications/VisKey.app; sleep 2
echo seeded
