#!/usr/bin/env bash
# Build, Developer ID sign, notarize, staple and verify the macOS release of VisKey.
# Runs on the signer's Mac only: the signing certificate and the notary credentials stay in the
# login keychain. CI keeps building/testing unsigned (ad-hoc) builds.
#
#   scripts/release_macos_signed.sh [--out DIR] [--allow-dirty]
#     --out DIR      output folder (default: dist/macos-signed/<version>)
#     --allow-dirty  build even if the git working tree has uncommitted changes (test builds only)
#
# Version: scripts/viskey_version.sh (v* tag at HEAD, or $VISKEY_VERSION, or the default).
# Settings: macos/release.env (identity, team, notary keychain profile; no secrets).
# Output:   VisKey-<version>-macOS.dmg  (signed, notarized, stapled; contains the stapled app)
#           VisKey-<version>-macOS.zip  (stapled VisKey.app)
#           SHA256SUMS.txt, notarization.txt (submission IDs), verification.txt
# Nothing is uploaded: publishing a GitHub release is a separate, manual step.
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

OUT="" ALLOW_DIRTY=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
        --out) [[ $# -ge 2 ]] || die "--out needs a folder"; OUT="$2"; shift ;;
        --allow-dirty) ALLOW_DIRTY=1 ;;
        *) die "unknown argument: $1 (see -h)" ;;
    esac
    shift
done

[[ "$(uname -s)" == "Darwin" ]] || die "macOS only"
for t in git codesign spctl xcrun ditto hdiutil shasum plutil security clang++; do
    command -v "$t" >/dev/null || die "missing tool: $t (install Xcode Command Line Tools: xcode-select --install)"
done

# shellcheck source=../macos/release.env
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
if ! git describe --tags --exact-match --match 'v[0-9]*' HEAD >/dev/null 2>&1 && [[ -z "${VISKEY_VERSION:-}" ]]; then
    echo "warning: HEAD is not at a v* tag and VISKEY_VERSION is unset: version falls back to $VERSION" >&2
fi
echo "version $VERSION, commit $SHA"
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
rm -rf "$APP" "$ZIP" "$DMG" "$NOTES" "$VERIFY" "$OUT/SHA256SUMS.txt"
WORK="$(mktemp -d)"
MNT="$WORK/mnt"
cleanup() { hdiutil detach "$MNT" >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT

echo "==> Build (tests + universal VisKey.app)"
bash scripts/build_macos_installer.sh --app-only
ditto build_macos/VisKey.app "$APP"
PLIST_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
[[ "$PLIST_ID" == "$VISKEY_BUNDLE_ID" ]] || die "bundle id is $PLIST_ID, expected $VISKEY_BUNDLE_ID"
MAIN_EXE="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"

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

( cd "$OUT" && shasum -a 256 "$(basename "$DMG")" "$(basename "$ZIP")" > SHA256SUMS.txt && cat SHA256SUMS.txt )
echo "==> Done: $OUT"
cat "$NOTES"
echo "Nothing was uploaded. Test the .dmg on a clean Mac before publishing it."
