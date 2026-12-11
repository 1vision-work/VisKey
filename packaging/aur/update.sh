#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Points packaging/aur/PKGBUILD at a VisKey release tag and writes .SRCINFO again:
#
#   packaging/aur/update.sh v1.1.0-beta.8 [pkgrel]
#
# Downloads the tag's source tarball for its SHA-256 (pkgrel defaults to 1). .SRCINFO is written
# here without makepkg, so it also runs on macOS; CI checks it against `makepkg --printsrcinfo`.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tag="${1:?usage: $0 <tag, e.g. v1.1.0-beta.8> [pkgrel]}"
rel="${2:-1}"
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]] || { echo "bad tag $tag" >&2; exit 1; }
[[ "$rel" =~ ^[1-9][0-9]*$ ]] || { echo "bad pkgrel $rel" >&2; exit 1; }
ver="${tag#v}"
pkgver="${ver//-/}"
url="https://github.com/1vision-work/VisKey/archive/refs/tags/$tag.tar.gz"
sha="$(curl -fsSL --retry 3 "$url" | shasum -a 256 | cut -d' ' -f1)"

sed -i.bak -e "s/^_tag=.*/_tag=$tag/" -e "s/^pkgver=.*/pkgver=$pkgver/" -e "s/^pkgrel=.*/pkgrel=$rel/" \
    -e "s/^sha256sums=.*/sha256sums=('$sha')/" "$DIR/PKGBUILD"
rm -f "$DIR/PKGBUILD.bak"

field() { sed -n "s/^$1=//p" "$DIR/PKGBUILD" | sed "s/^'\(.*\)'$/\1/"; }
array() { sed -n "s/^$1=(\(.*\))$/\1/p" "$DIR/PKGBUILD" | tr -d "'" | tr ' ' '\n'; }
{
    echo "pkgbase = ibus-viskey"
    echo "	pkgdesc = $(field pkgdesc)"
    echo "	pkgver = $pkgver"
    echo "	pkgrel = $rel"
    echo "	url = $(field url)"
    for a in $(array arch); do echo "	arch = $a"; done
    for l in $(array license); do echo "	license = $l"; done
    for d in $(array depends); do echo "	depends = $d"; done
    echo "	source = ibus-viskey-$pkgver.tar.gz::$url"
    echo "	sha256sums = $sha"
    echo ""
    echo "pkgname = ibus-viskey"
} > "$DIR/.SRCINFO"
echo "PKGBUILD and .SRCINFO now at $tag (pkgver $pkgver-$rel, sha256 $sha)"
