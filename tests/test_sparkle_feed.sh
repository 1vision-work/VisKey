#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Signed-appcast test for the macOS updater (SURequireSignedFeed).
#
# Builds a tiny Sparkle host app (tests/macos/sparkle_feed_probe.m) with the same Sparkle keys as
# macos/Info.plist, but a throwaway EdDSA key made with openssl, and runs one probe check per feed
# served from 127.0.0.1. The feeds are written by scripts/sparkle_appcast.py and signed with
# Sparkle's sign_update, as scripts/release_macos_signed.sh does. Nothing touches the keychain.
#
#   bash tests/test_sparkle_feed.sh        (macOS; needs network once for scripts/fetch_sparkle.sh)
#   OPENSSL=/path/to/openssl3  VISKEY_REQUIRE_FEED_TEST=1 (CI: a skip is a failure)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ "$(uname -s)" == Darwin ]] || { echo "skip: macOS only"; exit 0; }
SPARKLE="$(bash "$ROOT/scripts/fetch_sparkle.sh")"
OPENSSL="${OPENSSL:-$(command -v openssl)}"
skip() {
    echo "skip: $*"
    [[ "${VISKEY_REQUIRE_FEED_TEST:-0}" == 1 ]] && exit 1
    exit 0
}
WORK="$(mktemp -d)"
SERVER_PID=""
BUNDLE_ID="org.viskey.tests.feedprobe"
# shellcheck disable=SC2329  # called by the EXIT trap
cleanup() {
    if [[ -n "$SERVER_PID" ]]; then kill "$SERVER_PID" 2>/dev/null || true; wait "$SERVER_PID" 2>/dev/null || true; fi
    defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
    rm -rf "$WORK"
}
trap cleanup EXIT

# Throwaway Ed25519 key: Sparkle's key file is the base64 32-byte seed, SUPublicEDKey the raw key.
key_b64() {  # <der file>: base64 of the last 32 bytes
    tail -c 32 "$1" | base64
}
new_key() {  # <name>
    "$OPENSSL" genpkey -algorithm ed25519 -outform DER -out "$WORK/$1.der" 2>/dev/null \
        || skip "$OPENSSL cannot make Ed25519 keys (needs OpenSSL 1.1.1+, not LibreSSL)"
    "$OPENSSL" pkey -inform DER -in "$WORK/$1.der" -pubout -outform DER -out "$WORK/$1.pub.der"
    key_b64 "$WORK/$1.der" > "$WORK/$1.key"
    key_b64 "$WORK/$1.pub.der" | tr -d '\n' > "$WORK/$1.pub"
}
new_key good
new_key other

PORT="$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
mkdir -p "$WORK/www"
python3 -I -m http.server "$PORT" --bind 127.0.0.1 --directory "$WORK/www" >/dev/null 2>&1 &
SERVER_PID=$!

# Host app: version 1000 / 1.1.0-beta.5, the Sparkle keys of macos/Info.plist + the test key.
APP="$WORK/FeedProbe.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks"
ditto "$SPARKLE/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>FeedProbe</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>FeedProbe</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1.0-beta.5</string>
  <key>CFBundleVersion</key><string>1000</string>
  <key>LSUIElement</key><true/>
  <key>SUFeedURL</key><string>http://127.0.0.1:$PORT/appcast.xml</string>
  <key>SUPublicEDKey</key><string>$(cat "$WORK/good.pub")</string>
  <key>SURequireSignedFeed</key><$(/usr/libexec/PlistBuddy -c 'Print :SURequireSignedFeed' "$ROOT/macos/Info.plist")/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SUEnableAutomaticChecks</key><false/>
</dict></plist>
PLIST
clang -fobjc-arc -mmacosx-version-min=12.0 -F "$SPARKLE" -framework Sparkle -framework Cocoa \
    -Wl,-rpath,@executable_path/../Frameworks "$ROOT/tests/macos/sparkle_feed_probe.m" -o "$APP/Contents/MacOS/FeedProbe"
codesign --force --deep --sign - "$APP" 2>/dev/null

feed() {  # <out> <items: "version build" ...>: appcast from an empty published-style feed
    local out="$1"; shift
    printf '<?xml version="1.0" encoding="utf-8"?>\n<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">\n  <channel>\n    <title>VisKey</title>\n  </channel>\n</rss>\n' > "$out"
    local item ver build
    for item in "$@"; do
        read -r ver build <<<"$item"
        python3 -I "$ROOT/scripts/sparkle_appcast.py" --in "$out" --out "$out" --version "$ver" --build "$build" \
            --url "http://127.0.0.1:$PORT/VisKey-$ver-macOS.zip" --ed-signature c2ln --length 4 --min-os 11.0 \
            --notes-url "https://github.com/1vision-work/VisKey/releases/tag/v$ver"
    done
}
sign_feed() {  # <feed> <key name>
    "$SPARKLE/bin/sign_update" --ed-key-file "$WORK/$2.key" "$1" >/dev/null
}
probe() {  # <feed file> -> one line
    cp "$1" "$WORK/www/appcast.xml"
    defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
    "$APP/Contents/MacOS/FeedProbe" 2>/dev/null | tail -1
}
FAIL=0
expect() {  # <name> <feed> <pattern>
    local got
    got="$(probe "$2")"
    if [[ "$got" =~ $3 ]]; then echo "ok   $1: $got"; else echo "FAIL $1: got '$got', expected /$3/"; FAIL=1; fi
}

feed "$WORK/signed.xml" "1.1.0-beta.6 1001"
sign_feed "$WORK/signed.xml" good
"$SPARKLE/bin/sign_update" --verify --ed-key-file "$WORK/good.key" "$WORK/signed.xml" >/dev/null
expect "signed feed, newer item" "$WORK/signed.xml" '^FOUND 1\.1\.0-beta\.6 1001$'

sed 's/VisKey 1.1.0-beta.6/VisKey 1.1.0-beta.6 (edited)/' "$WORK/signed.xml" > "$WORK/tampered.xml"
cmp -s "$WORK/signed.xml" "$WORK/tampered.xml" && { echo "FAIL: tampering did not change the feed"; exit 1; }
expect "signed feed edited after signing" "$WORK/tampered.xml" '^ABORT '

feed "$WORK/other.xml" "1.1.0-beta.6 1001"
sign_feed "$WORK/other.xml" other
expect "feed signed with another key" "$WORK/other.xml" '^ABORT '

feed "$WORK/unsigned.xml" "1.1.0-beta.6 1001"
expect "unsigned feed with an item" "$WORK/unsigned.xml" '^ABORT '

feed "$WORK/empty-unsigned.xml"
expect "unsigned empty feed (as first published)" "$WORK/empty-unsigned.xml" '^ABORT '

feed "$WORK/empty-signed.xml"
sign_feed "$WORK/empty-signed.xml" good
expect "signed empty feed" "$WORK/empty-signed.xml" '^NOTFOUND'

feed "$WORK/old.xml" "1.1.0-beta.4 900"
sign_feed "$WORK/old.xml" good
expect "signed feed, older item only" "$WORK/old.xml" '^NOTFOUND'

exit "$FAIL"
