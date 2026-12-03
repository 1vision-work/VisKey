#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Prints the VisKey version used for release file names and the version shown in the apps.
#
#   scripts/viskey_version.sh          -> 1.1.0-beta.5   (tag v1.1.0-beta.5)
#   scripts/viskey_version.sh --deb    -> 1.1.0~beta.5   (Debian form: "-" sorts after the release, "~" before)
#   scripts/viskey_version.sh --numeric -> 1.1.0         (Windows VERSIONINFO)
#   scripts/viskey_version.sh --build  -> 412            (macOS CFBundleVersion = Sparkle's update order)
#
# --build is a single increasing integer, because Sparkle decides "newer" from CFBundleVersion and its
# comparator ignores pre-release suffixes (1.1.0-beta.5 == 1.1.0-beta.6 for it). It is
# $VISKEY_BUILD_NUMBER if set, else the number of commits reachable from HEAD (grows with every merge
# to master; a shallow clone gives a wrong value, scripts/release_macos_signed.sh refuses one).
#
# Source, first match wins:
#   1. $VISKEY_VERSION (with or without a leading "v");
#   2. the v* tag being built in GitHub Actions ($GITHUB_REF_TYPE=tag, $GITHUB_REF_NAME);
#   3. a v* tag pointing exactly at HEAD (local builds);
#   4. the default in linux/ibus/viskey_version.py (non-tag builds).
# A tag or $VISKEY_VERSION that is not x.y.z[-prerelease][+build] is an error.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FORM="${1:-}"
case "$FORM" in
    ""|--deb|--numeric|--build) ;;
    *) echo "usage: $0 [--deb|--numeric|--build]" >&2; exit 2 ;;
esac

if [[ "$FORM" == "--build" ]]; then
    build="${VISKEY_BUILD_NUMBER:-}"
    if [[ -z "$build" ]]; then
        build="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)"
    fi
    if [[ ! "$build" =~ ^[1-9][0-9]*$ ]]; then
        echo "Invalid VisKey build number '$build': expected a positive integer" >&2
        exit 1
    fi
    echo "$build"
    exit 0
fi

RE='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$'

ver=""
from=""
if [[ -n "${VISKEY_VERSION:-}" ]]; then
    ver="${VISKEY_VERSION#v}"
    from="VISKEY_VERSION"
elif [[ "${GITHUB_REF_TYPE:-}" == "tag" && "${GITHUB_REF_NAME:-}" == v* ]]; then
    ver="${GITHUB_REF_NAME#v}"
    from="tag $GITHUB_REF_NAME"
elif tag="$(git -C "$ROOT_DIR" describe --tags --exact-match --match 'v[0-9]*' HEAD 2>/dev/null)"; then
    ver="${tag#v}"
    from="tag $tag"
else
    ver="$(sed -n 's/^VERSION = "\([^"]*\)".*/\1/p' "$ROOT_DIR/linux/ibus/viskey_version.py")"
    from="linux/ibus/viskey_version.py"
fi

if [[ ! "$ver" =~ $RE ]]; then
    echo "Invalid VisKey version '$ver' (from $from): expected x.y.z[-prerelease][+build]" >&2
    exit 1
fi

case "$FORM" in
    --deb) echo "${ver//-/\~}" ;;
    --numeric) echo "${ver%%[-+]*}" ;;
    *) echo "$ver" ;;
esac
