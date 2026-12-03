#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Fetches the pinned Sparkle 2 release (auto-update framework for the macOS app) into .deps/ and
# prints the folder that holds Sparkle.framework and bin/ (sign_update, generate_keys).
#
#   scripts/fetch_sparkle.sh            -> .deps/sparkle-<version>
#
# The tarball is checked against the SHA-256 pinned below (the digest GitHub lists for the asset);
# a mismatch is an error and nothing is extracted. Nothing is committed: .deps/ is git-ignored.
# Bump SPARKLE_VERSION + SPARKLE_SHA256 together (and update THIRD_PARTY_NOTICES.md: the build checks
# that it contains the new LICENSE verbatim) (gh api repos/sparkle-project/Sparkle/releases/tags/<v>
# shows the asset digest), then rebuild and run the release test in VISKEY_BUILD_GUIDE.md.
set -euo pipefail

SPARKLE_VERSION="2.10.1"
SPARKLE_SHA256="1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$ROOT_DIR/.deps/sparkle-$SPARKLE_VERSION"
if [[ -f "$DEST/.verified" && -d "$DEST/Sparkle.framework" && -x "$DEST/bin/sign_update" ]]; then
    echo "$DEST"
    exit 0
fi

URL="https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
echo "Fetching Sparkle $SPARKLE_VERSION" >&2
curl -fsSL --retry 3 -o "$TMP/sparkle.tar.xz" "$URL"
got="$(shasum -a 256 "$TMP/sparkle.tar.xz" | cut -d' ' -f1)"
if [[ "$got" != "$SPARKLE_SHA256" ]]; then
    echo "error: Sparkle-$SPARKLE_VERSION.tar.xz SHA-256 is $got, expected $SPARKLE_SHA256" >&2
    exit 1
fi
mkdir -p "$TMP/x"
tar -xJf "$TMP/sparkle.tar.xz" -C "$TMP/x"
[[ -d "$TMP/x/Sparkle.framework" && -x "$TMP/x/bin/sign_update" ]] || { echo "error: unexpected Sparkle archive layout" >&2; exit 1; }
rm -rf "$DEST"
mkdir -p "$DEST"
# Keep only what the build and the release need (framework, signing tools, license).
mv "$TMP/x/Sparkle.framework" "$TMP/x/bin" "$TMP/x/LICENSE" "$DEST/"
echo "$SPARKLE_SHA256  Sparkle-$SPARKLE_VERSION.tar.xz" > "$DEST/.verified"
echo "$DEST"
