#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Creates the GitHub release of a v* tag if it does not exist yet (used by the release jobs of
# .github/workflows/ci.yml and windows.yml; needs gh and GH_TOKEN). Uploads nothing.
#
#   scripts/release_create.sh v1.1.0-beta.6 [OWNER/REPO]
#
# Same release as publish.sh (scripts/release_macos_signed.sh) creates: title "VisKey <version>",
# notes from scripts/release_notes.sh plus GitHub's generated change list, pre-release only for a
# version with a "-" suffix. A release that already exists is left as it is (title, notes, flag).
# `gh release create` fails when the release exists, so if another publisher (publish.sh or the
# other workflow) creates it between the check and the create, its notes are kept, never replaced.
set -euo pipefail

TAG="${1:-}"
REPO="${2:-1vision-work/VisKey}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ -n "$TAG" ]] || { echo "usage: $0 vX.Y.Z[-pre] [OWNER/REPO]" >&2; exit 2; }

if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
    echo "release $TAG exists: keeping its title, notes and pre-release flag"
    exit 0
fi

notes="$(mktemp)"
trap 'rm -f "$notes"' EXIT
bash "$DIR/release_notes.sh" "$TAG" "https://github.com/$REPO" > "$notes"
args=(release create "$TAG" -R "$REPO" --verify-tag --title "VisKey ${TAG#v}" --notes-file "$notes" --generate-notes)
[[ "$TAG" == *-* ]] && args+=(--prerelease)
if gh "${args[@]}"; then
    echo "created release $TAG"
elif gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
    echo "release $TAG was created meanwhile by another publisher: keeping its notes"
else
    echo "could not create release $TAG" >&2
    exit 1
fi
