#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Builds the Launchpad PPA source uploads (debuild -S) of ibus-viskey, one per Ubuntu release:
#
#   scripts/build_debian_source.sh [-k KEYID] [-n N] [-o OUTDIR] [series...]
#
#   series   Ubuntu codenames; default: jammy noble resolute (22.04, 24.04, 26.04)
#   -k KEYID sign the .dsc/.changes with this GPG key (registered on Launchpad; a signing
#            subkey forced with "!", e.g. -k '0123456789ABCDEF!', is what docs/PACKAGING.md uses);
#            without -k the uploads are unsigned (-us -uc): fine for CI, rejected by Launchpad
#   -n N     upload number for this upstream version (default 1); raise it to upload the same
#            VisKey version again (packaging fix), e.g. 1.1.0~beta.7-1~ubuntu24.04~ppa2
#   -o DIR   output directory (default dist/ppa)
#
# Version: scripts/viskey_version.sh (VISKEY_VERSION, else the v* tag at HEAD, else the default in
# linux/ibus/viskey_version.py). The upstream tarball ibus-viskey_<version>.orig.tar.gz is
# `git archive` of that tag (HEAD when the tag does not exist, e.g. in CI) without debian/, so it is
# byte-identical for every series and on every run: Launchpad requires one orig per version.
# debian/ comes from the working tree. Package version per series:
#   <upstream>-1~ubuntu<release>~ppa<N>    e.g. 1.1.0~beta.7-1~ubuntu22.04~ppa1
# which sorts jammy < noble < resolute, so a distribution upgrade keeps or upgrades the package.
# Needs: git, devscripts (debuild), debhelper, dpkg-dev, python3; and gnupg with -k.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KEY=""
N=1
OUT="$ROOT_DIR/dist/ppa"
while getopts "k:n:o:" opt; do
    case "$opt" in
        k) KEY="$OPTARG" ;;
        n) N="$OPTARG" ;;
        o) OUT="$OPTARG" ;;
        *) sed -n '5,15p' "$0" >&2; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
SERIES=("$@")
[[ ${#SERIES[@]} -gt 0 ]] || SERIES=(jammy noble resolute)
[[ "$N" =~ ^[1-9][0-9]*$ ]] || { echo "-n must be a positive integer" >&2; exit 2; }

release_of() {
    case "$1" in
        jammy) echo 22.04 ;;
        noble) echo 24.04 ;;
        resolute) echo 26.04 ;;
        *) echo "unknown Ubuntu series '$1' (known: jammy noble resolute)" >&2; return 1 ;;
    esac
}

APP_VER="$(bash "$ROOT_DIR/scripts/viskey_version.sh")"
UPSTREAM="$(bash "$ROOT_DIR/scripts/viskey_version.sh" --deb)"
if git -C "$ROOT_DIR" rev-parse -q --verify "refs/tags/v$APP_VER" >/dev/null; then
    REF="v$APP_VER"
else
    REF="HEAD"
    echo "warning: no tag v$APP_VER, the upstream tarball is HEAD ($(git -C "$ROOT_DIR" rev-parse --short HEAD)); do not upload it" >&2
fi
MAINT="$(sed -n 's/^Maintainer: //p' "$ROOT_DIR/debian/control")"
DATE="$(date -R)"

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
ORIG="$OUT/ibus-viskey_${UPSTREAM}.orig.tar.gz"
if [[ -e "$ORIG" ]]; then
    # Never replace an orig that may already be on Launchpad: rebuild it and compare instead.
    git -C "$ROOT_DIR" archive --format=tar --prefix="ibus-viskey-${UPSTREAM}/" "$REF" ':(exclude)debian' | gzip -n -9 > "$OUT/.orig.check"
    cmp -s "$ORIG" "$OUT/.orig.check" || { rm -f "$OUT/.orig.check"; echo "$ORIG exists and differs from $REF: move it away first" >&2; exit 1; }
    rm -f "$OUT/.orig.check"
else
    git -C "$ROOT_DIR" archive --format=tar --prefix="ibus-viskey-${UPSTREAM}/" "$REF" ':(exclude)debian' | gzip -n -9 > "$ORIG"
fi

for series in "${SERIES[@]}"; do
    release="$(release_of "$series")"
    version="${UPSTREAM}-1~ubuntu${release}~ppa${N}"
    work="$OUT/work-$series"
    rm -rf "$work"
    mkdir -p "$work"
    ln -s "$ORIG" "$work/"
    tar -xzf "$ORIG" -C "$work"
    src="$work/ibus-viskey-${UPSTREAM}"
    cp -R "$ROOT_DIR/debian" "$src/"
    cat > "$src/debian/changelog" <<EOF
ibus-viskey ($version) $series; urgency=medium

  * VisKey $APP_VER for Ubuntu $release ($series).
    Release notes: https://github.com/1vision-work/VisKey/releases/tag/v$APP_VER

 -- $MAINT  $DATE
EOF
    sign=(-us -uc)
    [[ -n "$KEY" ]] && sign=("-k$KEY")
    # -sa: include the orig in every upload (Launchpad accepts the same file again, and the first
    # upload of a version to the PPA must carry it). -d: the build host may lack the build
    # dependencies of another series; Launchpad installs them itself.
    ( cd "$src" && debuild --no-lintian -S -sa -d "${sign[@]}" )
    for f in "$work"/ibus-viskey_"${version}"*; do
        cp "$f" "$OUT/"
    done
    rm -rf "$work"
    echo "built $OUT/ibus-viskey_${version}_source.changes"
done
ls -l "$OUT"
