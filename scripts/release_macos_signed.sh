#!/usr/bin/env bash
# Build, Developer ID sign, notarize, staple and verify the macOS release of VisKey.
# Runs on the signer's Mac only: the signing certificate and the notary credentials stay in the
# login keychain. CI keeps building/testing unsigned (ad-hoc) builds.
#
#   scripts/release_macos_signed.sh [--out DIR] [--allow-dirty] [--appcast FILE]
#                                   [--download-url-base URL] [--notes FILE]
#     --out DIR      output folder (default: dist/macos-signed/<version>)
#     --allow-dirty  build even if the git working tree has uncommitted changes (test builds only)
#     --appcast FILE current appcast to add this release to (default: download the published one,
#                    SUFeedURL in macos/Info.plist; if none is published yet a new feed is started)
#     --download-url-base URL  where the .zip will be served (default: the GitHub release of the tag,
#                    https://github.com/1vision-work/VisKey/releases/download/v<version>/); for tests
#     --notes FILE   Markdown release notes shown in Sparkle's update window (optional)
#
# Version: scripts/viskey_version.sh (v* tag at HEAD, or $VISKEY_VERSION, or the default).
# Build number = CFBundleVersion = Sparkle's update order: viskey_version.sh --build (commit count,
#           or $VISKEY_BUILD_NUMBER).
# Settings: macos/release.env (identity, team, notary keychain profile; no secrets).
# Output:   VisKey-<version>-macOS.dmg  (signed, notarized, stapled; contains the stapled app)
#           VisKey-<version>-macOS.zip  (stapled VisKey.app; also the Sparkle update archive)
#           appcast.xml (Sparkle feed with this release added; EdDSA signature of the .zip)
#           SHA256SUMS.txt, notarization.txt (submission IDs), verification.txt, publish.txt
# Nothing is uploaded: publishing the GitHub release and the appcast is a separate, manual step
# (the exact commands are printed at the end and saved in publish.txt).
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

abspath() { echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"; }
OUT="" ALLOW_DIRTY=0 APPCAST_IN="" DOWNLOAD_BASE="" NOTES_MD=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
        --out) [[ $# -ge 2 ]] || die "--out needs a folder"; OUT="$2"; shift ;;
        --allow-dirty) ALLOW_DIRTY=1 ;;
        --appcast) [[ $# -ge 2 && -r "$2" ]] || die "--appcast needs a readable file (/dev/null: new feed)"; APPCAST_IN="$(abspath "$2")"; shift ;;
        --download-url-base) [[ $# -ge 2 ]] || die "--download-url-base needs a URL"; DOWNLOAD_BASE="${2%/}/"; shift ;;
        --notes) [[ $# -ge 2 && -f "$2" ]] || die "--notes needs an existing file"; NOTES_MD="$(abspath "$2")"; shift ;;
        *) die "unknown argument: $1 (see -h)" ;;
    esac
    shift
done

[[ "$(uname -s)" == "Darwin" ]] || die "macOS only"
for t in git codesign spctl xcrun ditto hdiutil shasum plutil security clang++ curl python3; do
    command -v "$t" >/dev/null || die "missing tool: $t (install Xcode Command Line Tools: xcode-select --install)"
done

# shellcheck source=/dev/null
source macos/release.env
for v in VISKEY_BUNDLE_ID VISKEY_TEAM_ID VISKEY_SIGN_IDENTITY VISKEY_NOTARY_PROFILE; do
    [[ -n "${!v:-}" ]] || die "$v is empty (macos/release.env)"
done
# Notarization auth comes only from the keychain profile.
unset NOTARY_KEY_PATH NOTARY_KEY_ID NOTARY_ISSUER NOTARY_APPLE_ID NOTARY_APP_PASSWORD NOTARY_TEAM_ID

echo "==> Preflight"
if ! security find-identity -v -p codesigning | grep -qF "\"$VISKEY_SIGN_IDENTITY\""; then
    cat >&2 <<EOF
error: signing identity not found or not valid in the keychain:
         $VISKEY_SIGN_IDENTITY
  - Import the Developer ID Application certificate + private key (.p12) into the login keychain
    (Keychain Access > File > Import Items). Never commit it.
  - If 'security find-identity -v -p codesigning' shows "0 valid identities" while the certificate
    is present, the Developer ID G2 intermediate is missing: download DeveloperIDG2CA.cer from
    https://www.apple.com/certificateauthority/ and open it to add it to the keychain.
  - A different identity can be used with VISKEY_SIGN_IDENTITY=... and VISKEY_TEAM_ID=...
EOF
    exit 1
fi
if ! xcrun notarytool history --keychain-profile "$VISKEY_NOTARY_PROFILE" >/dev/null 2>&1; then
    cat >&2 <<EOF
error: notarytool keychain profile '$VISKEY_NOTARY_PROFILE' is missing or its credentials are rejected.
  Create it once (interactive; the secret goes into the keychain, not the repo):
    xcrun notarytool store-credentials "$VISKEY_NOTARY_PROFILE" --apple-id <apple-id> --team-id $VISKEY_TEAM_ID
  (prompts for an app-specific password), or with an App Store Connect API key:
    xcrun notarytool store-credentials "$VISKEY_NOTARY_PROFILE" --key <AuthKey.p8> --key-id <id> --issuer <uuid>
  Another existing profile can be used with VISKEY_NOTARY_PROFILE=<name>.
EOF
    exit 1
fi

if [[ -n "$(git status --porcelain)" ]]; then
    [[ "$ALLOW_DIRTY" == 1 ]] || die "working tree is not clean (commit/stash, or pass --allow-dirty for a test build)"
    echo "warning: building from a dirty working tree (--allow-dirty)" >&2
fi
VERSION="$(bash scripts/viskey_version.sh)"
SHA="$(git rev-parse HEAD)"
# Sparkle orders updates by CFBundleVersion: a shallow clone would give a tiny commit count.
if [[ -z "${VISKEY_BUILD_NUMBER:-}" && "$(git rev-parse --is-shallow-repository)" == true ]]; then
    die "shallow clone: the build number (commit count) would be wrong; git fetch --unshallow, or set VISKEY_BUILD_NUMBER"
fi
BUILD="$(bash scripts/viskey_version.sh --build)"

# Sparkle: tools + the EdDSA private key in the login keychain (created once with generate_keys,
# never exported into the repo). It must match SUPublicEDKey, or installed apps reject the update.
SPARKLE_DIR="$(bash scripts/fetch_sparkle.sh)"
FEED_URL="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' macos/Info.plist)"
PLIST_EDKEY="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' macos/Info.plist)"
KEYCHAIN_EDKEY="$("$SPARKLE_DIR/bin/generate_keys" -p 2>/dev/null || true)"
[[ -n "$KEYCHAIN_EDKEY" ]] || die "no Sparkle EdDSA key in the login keychain (see VISKEY_BUILD_GUIDE.md section 3.6)"
[[ "$KEYCHAIN_EDKEY" == "$PLIST_EDKEY" ]] \
    || die "the keychain's Sparkle public key ($KEYCHAIN_EDKEY) is not SUPublicEDKey in macos/Info.plist ($PLIST_EDKEY)"
REPO_SLUG="1vision-work/VisKey"
TAG="v$VERSION"
DOWNLOAD_BASE="${DOWNLOAD_BASE:-https://github.com/$REPO_SLUG/releases/download/$TAG/}"
if ! git describe --tags --exact-match --match 'v[0-9]*' HEAD >/dev/null 2>&1 && [[ -z "${VISKEY_VERSION:-}" ]]; then
    echo "warning: HEAD is not at a v* tag and VISKEY_VERSION is unset: version falls back to $VERSION" >&2
fi
echo "version $VERSION, build $BUILD, commit $SHA"
echo "identity: $VISKEY_SIGN_IDENTITY"
echo "notary profile: $VISKEY_NOTARY_PROFILE"

OUT="${OUT:-dist/macos-signed/$VERSION}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
APP="$OUT/VisKey.app"
ZIP="$OUT/VisKey-$VERSION-macOS.zip"
DMG="$OUT/VisKey-$VERSION-macOS.dmg"
NOTES="$OUT/notarization.txt"
VERIFY="$OUT/verification.txt"
APPCAST="$OUT/appcast.xml"
PUBLISH="$OUT/publish.txt"
rm -rf "$APP" "$ZIP" "$DMG" "$NOTES" "$VERIFY" "$OUT/SHA256SUMS.txt" "$APPCAST" "$PUBLISH"
WORK="$(mktemp -d)"
MNT="$WORK/mnt"
cleanup() { hdiutil detach "$MNT" >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT

echo "==> Build (tests + universal VisKey.app)"
VISKEY_BUILD_NUMBER="$BUILD" bash scripts/build_macos_installer.sh --app-only
ditto build_macos/VisKey.app "$APP"
PLIST_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
[[ "$PLIST_ID" == "$VISKEY_BUNDLE_ID" ]] || die "bundle id is $PLIST_ID, expected $VISKEY_BUNDLE_ID"
MAIN_EXE="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")" == "$BUILD" ]] || die "CFBundleVersion is not $BUILD"
SPARKLE_FW="$APP/Contents/Frameworks/Sparkle.framework"
[[ -d "$SPARKLE_FW" ]] || die "Sparkle.framework is missing from the app (VISKEY_NO_SPARKLE set?)"

# codesign with a retry: Apple's timestamp server is occasionally unavailable.
codesign_retry() {
    local attempt
    for attempt in 1 2 3 4; do
        codesign "$@" && return 0
        [[ "$attempt" -lt 4 ]] || break
        echo "   codesign failed (attempt $attempt), retrying in 15 s" >&2; sleep 15
    done
    die "codesign $* failed"
}
sign() {
    codesign_retry --force --timestamp --options runtime --sign "$VISKEY_SIGN_IDENTITY" "$@"
}

echo "==> Sign (inside-out, hardened runtime, secure timestamp)"
xattr -cr "$APP"
# 1. Loose Mach-O files (dylibs, helper tools), deepest first. The main executable is signed with
#    the bundle in step 3. --deep is not used for signing: each piece is signed explicitly.
while IFS= read -r f; do
    [[ "$f" == "$MAIN_EXE" ]] && continue
    if file -b "$f" | grep -q 'Mach-O'; then echo "   $f"; sign "$f"; fi
done < <(find "$APP/Contents" -type f -print | awk -F/ '{print NF "\t" $0}' | sort -rn | cut -f2-)
# 2. Nested bundles (frameworks, helper apps, XPC services, plug-ins), deepest first.
while IFS= read -r b; do
    echo "   $b"; sign "$b"
done < <(find "$APP/Contents" -type d \( -name '*.framework' -o -name '*.app' -o -name '*.xpc' \
            -o -name '*.appex' -o -name '*.bundle' -o -name '*.plugin' \) -print \
         | awk -F/ '{print NF "\t" $0}' | sort -rn | cut -f2-)
# 3. The app itself, with the (empty) entitlements.
sign --entitlements macos/VisKey.entitlements "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dvv "$APP" > "$WORK/cs.txt" 2>&1
grep -Eq 'flags=0x[0-9a-f]+\(.*runtime' "$WORK/cs.txt" || die "hardened runtime flag missing"
grep -q "^Authority=$VISKEY_SIGN_IDENTITY\$" "$WORK/cs.txt" || die "not signed by $VISKEY_SIGN_IDENTITY"
grep -q "^TeamIdentifier=$VISKEY_TEAM_ID\$" "$WORK/cs.txt" || die "TeamIdentifier is not $VISKEY_TEAM_ID"
grep -q '^Timestamp=' "$WORK/cs.txt" || die "no secure timestamp"
# Sparkle's nested code (Autoupdate, Updater.app, the framework): same identity, hardened runtime,
# timestamp, no entitlements. VisKey is not sandboxed, so Sparkle's XPC services are not shipped.
[[ ! -e "$SPARKLE_FW/Versions/B/XPCServices" ]] || die "Sparkle XPC services must not be shipped (non-sandboxed app)"
for code in "$SPARKLE_FW/Versions/B/Autoupdate" "$SPARKLE_FW/Versions/B/Updater.app" "$SPARKLE_FW"; do
    codesign -dvv "$code" > "$WORK/cs-nested.txt" 2>&1 || die "cannot read the signature of $code"
    grep -Eq 'flags=0x[0-9a-f]+\(.*runtime' "$WORK/cs-nested.txt" || die "hardened runtime flag missing: $code"
    grep -q "^Authority=$VISKEY_SIGN_IDENTITY\$" "$WORK/cs-nested.txt" || die "not signed by $VISKEY_SIGN_IDENTITY: $code"
    grep -q '^Timestamp=' "$WORK/cs-nested.txt" || die "no secure timestamp: $code"
    if codesign -d --entitlements - --xml "$code" 2>/dev/null | grep -q '<key>'; then
        die "unexpected entitlements on $code"
    fi
done
codesign -d --entitlements - --xml "$APP" > "$WORK/ent.raw" 2>/dev/null || die "cannot read entitlements"
if [[ -s "$WORK/ent.raw" ]]; then
    plutil -convert json -o "$WORK/ent.json" "$WORK/ent.raw" || die "cannot parse entitlements"
    [[ "$(tr -d '[:space:]' < "$WORK/ent.json")" == "{}" ]] \
        || die "entitlements are not the empty dict in macos/VisKey.entitlements: $(cat "$WORK/ent.json")"
fi

# notarize <file> <label>: submit, wait, record the submission ID; print the log on rejection.
notarize() {
    local file="$1" label="$2" json="$WORK/notary-$2.json" id status
    echo "   submitting $(basename "$file") ..."
    if ! xcrun notarytool submit "$file" --keychain-profile "$VISKEY_NOTARY_PROFILE" --wait \
            --output-format json > "$json"; then
        cat "$json" >&2 || true
    fi
    id="$(plutil -extract id raw -o - "$json" 2>/dev/null || true)"
    status="$(plutil -extract status raw -o - "$json" 2>/dev/null || true)"
    echo "   $label: id=$id status=$status"
    echo "$label $(basename "$file") id=$id status=$status" >> "$NOTES"
    if [[ "$status" != "Accepted" ]]; then
        [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$VISKEY_NOTARY_PROFILE" >&2 || true
        die "notarization of $(basename "$file") failed (status '$status')"
    fi
}

echo "==> Notarize + staple VisKey.app"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$WORK/VisKey-notarize.zip"
notarize "$WORK/VisKey-notarize.zip" app
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "==> DMG: build, sign, notarize, staple"
STAGE="$WORK/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/VisKey.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "VisKey Installer" -srcfolder "$STAGE" -fs HFS+ -format UDZO \
    -imagekey zlib-level=9 -ov "$DMG" >/dev/null
codesign_retry --force --timestamp --sign "$VISKEY_SIGN_IDENTITY" "$DMG"
codesign --verify --verbose=2 "$DMG"
notarize "$DMG" dmg
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

echo "==> Verify"
{
    echo "VisKey $VERSION macOS release, commit $SHA, $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "--- codesign --verify --deep --strict VisKey.app"
    codesign --verify --deep --strict --verbose=2 "$APP" 2>&1
    echo "--- codesign -dvv VisKey.app"
    grep -E '^(Identifier|Format|CodeDirectory|Authority|Timestamp|TeamIdentifier|Runtime Version)' "$WORK/cs.txt" || true
    echo "--- spctl --assess --type execute -vv VisKey.app"
    spctl --assess --type execute -vv "$APP" 2>&1 || true
    echo "--- spctl --assess --type open --context context:primary-signature -vv $(basename "$DMG")"
    spctl --assess --type open --context context:primary-signature -vv "$DMG" 2>&1 || true
    echo "--- stapler validate"
    xcrun stapler validate "$APP" 2>&1
    xcrun stapler validate "$DMG" 2>&1
} > "$VERIFY"
cat "$VERIFY"
[[ "$(grep -c 'source=Notarized Developer ID' "$VERIFY")" == 2 ]] \
    || die "app and dmg must both be accepted as 'source=Notarized Developer ID' (see $VERIFY)"

# The app inside the DMG must be the stapled, notarized one.
mkdir -p "$MNT"
hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$DMG" >/dev/null
codesign --verify --deep --strict "$MNT/VisKey.app"
spctl --assess --type execute "$MNT/VisKey.app"
xcrun stapler validate "$MNT/VisKey.app" >/dev/null
hdiutil detach "$MNT" >/dev/null

echo "==> Sparkle: EdDSA-sign the update archive, add it to the appcast"
# The .zip (stapled app) is the update archive. The signature covers its exact bytes: upload it as is.
SIGN_ATTRS="$("$SPARKLE_DIR/bin/sign_update" "$ZIP")"
ED_SIG="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' <<<"$SIGN_ATTRS")"
ED_LEN="$(sed -n 's/.*length="\([0-9]*\)".*/\1/p' <<<"$SIGN_ATTRS")"
[[ -n "$ED_SIG" && "$ED_LEN" == "$(stat -f %z "$ZIP")" ]] || die "sign_update output not understood: $SIGN_ATTRS"
"$SPARKLE_DIR/bin/sign_update" --verify "$ZIP" "$ED_SIG" >/dev/null || die "the EdDSA signature does not verify"
if [[ -z "$APPCAST_IN" ]]; then
    APPCAST_IN="$WORK/appcast-current.xml"
    http="$(curl -sS -L -o "$APPCAST_IN" -w '%{http_code}' "$FEED_URL" || true)"
    case "$http" in
        200) echo "   current feed: $FEED_URL" ;;
        404) echo "   no feed published yet at $FEED_URL: starting a new appcast"; : > "$APPCAST_IN" ;;
        *) die "cannot download the current appcast ($FEED_URL, HTTP $http); pass --appcast FILE" ;;
    esac
fi
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")"
NOTES_ARGS=()
[[ -n "$NOTES_MD" ]] && NOTES_ARGS=(--notes "$NOTES_MD")
python3 -I scripts/sparkle_appcast.py --in "$APPCAST_IN" --out "$APPCAST" \
    --version "$VERSION" --build "$BUILD" --url "$DOWNLOAD_BASE$(basename "$ZIP")" \
    --ed-signature "$ED_SIG" --length "$ED_LEN" --min-os "$MIN_OS" \
    --notes-url "https://github.com/$REPO_SLUG/releases/tag/$TAG" ${NOTES_ARGS[@]+"${NOTES_ARGS[@]}"}
xmllint --noout "$APPCAST" || die "appcast.xml is not well-formed"
CHANNEL_NOTE=""
[[ "$VERSION" == *-* ]] && CHANNEL_NOTE=", channel beta"
echo "   appcast.xml: $VERSION (build $BUILD$CHANNEL_NOTE) -> $DOWNLOAD_BASE$(basename "$ZIP")"

( cd "$OUT" && shasum -a 256 "$(basename "$DMG")" "$(basename "$ZIP")" appcast.xml > SHA256SUMS.txt && cat SHA256SUMS.txt )

# Publishing commands (printed, never run). The release must hold the exact .zip signed above before
# the appcast that points at it goes live.
PRERELEASE_FLAG=""
[[ "$VERSION" == *-* ]] && PRERELEASE_FLAG=" --prerelease"
ZIP_SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
{
    echo "# 1. Release files. If CI already created the release for $TAG (tag push), replace its unsigned .dmg:"
    echo "gh release upload $TAG -R $REPO_SLUG --clobber '$DMG' '$ZIP'"
    echo "#    or, if the release does not exist yet:"
    echo "#    gh release create $TAG -R $REPO_SLUG --verify-tag$PRERELEASE_FLAG --title 'VisKey $VERSION' --generate-notes '$DMG' '$ZIP'"
    echo "# 2. The served archive must be byte-identical (Sparkle checks the EdDSA signature over it):"
    echo "curl -fsSL '$DOWNLOAD_BASE$(basename "$ZIP")' | shasum -a 256   # expect $ZIP_SHA"
    echo "# 3. Publish the appcast on the 'appcast' branch ($FEED_URL):"
    echo "sha=\"\$(gh api 'repos/$REPO_SLUG/contents/appcast.xml?ref=appcast' -q .sha 2>/dev/null)\" || sha=''"
    echo "gh api -X PUT 'repos/$REPO_SLUG/contents/appcast.xml' -f branch=appcast \\"
    echo "    -f message='appcast: VisKey $VERSION (build $BUILD)' -f content=\"\$(base64 -i '$APPCAST')\" \${sha:+-f sha=\"\$sha\"}"
    echo "#    (first release only: the 'appcast' branch must exist; see VISKEY_BUILD_GUIDE.md section 3.6)"
    echo "# 4. Check: curl -fsSL '$FEED_URL' | grep -c '<item>'   (raw.githubusercontent.com caches ~5 min)"
} > "$PUBLISH"

echo "==> Done: $OUT"
cat "$NOTES"
echo "Nothing was uploaded. Test the .dmg on a clean Mac before publishing it."
echo "To publish (also saved in $PUBLISH):"
cat "$PUBLISH"
