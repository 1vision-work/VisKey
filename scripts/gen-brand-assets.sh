#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Builds every brand raster (and the derived SVGs) from design/icons/*.svg. Run from anywhere:
#
#   scripts/gen-brand-assets.sh            # regenerate everything
#   scripts/gen-brand-assets.sh --check    # regenerate into a temp copy and fail if the repo differs
#
# Outputs (all committed):
#   design/icons/appicon-macos.svg, appicon-macos-small.svg   superellipse body (issue #5)
#   design/brand/lockup-{horizontal,vertical}{,-dark,-mono}.svg  Be Vietnam Pro wordmark as outlines
#   macos/Resources/AppIcon.icns                               16..512 @1x/@2x; 16 px from appicon-hinted-16
#   macos/Resources/menubar-{vi,en,off}.png (+ @2x)             status item template images, 18 pt
#   windows/res/VisKey.ico                                     16 20 24 32 40 48 64 256
#   windows/res/tray-{vi,en,off}-{light,dark}.ico              notification area, per taskbar theme
#   linux/ibus/icons/hicolor/NxN/apps/org.viskey.Settings.png  16..512
#
# Tools: rsvg-convert (brew install librsvg; installed automatically when brew exists), python3; on macOS
# iconutil (Xcode Command Line Tools) for the .icns. The lockups need Be Vietnam Pro SemiBold, downloaded
# once (pinned commit + SHA-256) into ~/.cache/viskey-brand together with a private venv for fontTools and
# uharfbuzz. The font itself is not committed and not shipped in the apps.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECK=0
[[ "${1:-}" == "--check" ]] && CHECK=1

FONT_COMMIT="1cfe4cb468a703a247ca2d02410f80841b496218"
FONT_URL="https://raw.githubusercontent.com/google/fonts/${FONT_COMMIT}/ofl/bevietnampro/BeVietnamPro-SemiBold.ttf"
FONT_SHA256="bd8e27eb02720b9d91e59e4f10a90878643219f25ce6a8d9a4f06a8a88d3bb71"
PY_DEPS=(fonttools==4.60.2 uharfbuzz==0.51.7)
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/viskey-brand"

NICE=()
command -v nice >/dev/null 2>&1 && NICE=(nice -n 10)

if ! command -v rsvg-convert >/dev/null 2>&1; then
    if command -v brew >/dev/null 2>&1; then
        echo "rsvg-convert not found, installing librsvg with Homebrew..."
        "${NICE[@]}" brew install librsvg
    else
        echo "error: rsvg-convert not found (librsvg2-bin on Debian/Ubuntu, librsvg on Homebrew)" >&2
        exit 1
    fi
fi

if [[ $CHECK -eq 1 ]]; then
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    # Copy only what the generator reads and writes, then compare.
    mkdir -p "$WORK/repo"
    (cd "$ROOT" && tar cf - design macos/Resources windows/res linux/ibus/icons scripts) | (cd "$WORK/repo" && tar xf -)
    VISKEY_BRAND_OUT="$WORK/repo" bash "$WORK/repo/scripts/gen-brand-assets.sh"
    status=0
    for p in design macos/Resources windows/res linux/ibus/icons; do
        diff -r "$ROOT/$p" "$WORK/repo/$p" >/dev/null || { echo "out of date: $p" >&2; status=1; }
    done
    [[ $status -eq 0 ]] && echo "brand assets are up to date"
    exit $status
fi

OUT="${VISKEY_BRAND_OUT:-$ROOT}"
ICONS="$OUT/design/icons"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

render() {  # render SRC.svg SIZE OUT.png
    "${NICE[@]}" rsvg-convert -w "$2" -h "$2" "$1" -o "$3"
}

echo "[1/6] Derived SVGs (superellipse app icon)"
python3 "$ROOT/scripts/brand_assets.py" squircle "$ICONS/appicon-1024.svg" "$ICONS/appicon-macos.svg"
python3 "$ROOT/scripts/brand_assets.py" squircle "$ICONS/appicon-small.svg" "$ICONS/appicon-macos-small.svg"

# Size -> source. Small sizes use the hand-hinted drawings (thicker strokes, no shadow), as the brand asks.
pick_macos() { if (( $1 <= 16 )); then echo "$ICONS/appicon-hinted-16.svg"; elif (( $1 <= 32 )); then echo "$ICONS/appicon-macos-small.svg"; else echo "$ICONS/appicon-macos.svg"; fi; }
pick_flat()  { if (( $1 <= 22 )); then echo "$ICONS/appicon-hinted-16.svg"; elif (( $1 <= 40 )); then echo "$ICONS/appicon-small.svg"; else echo "$ICONS/appicon-1024.svg"; fi; }

echo "[2/6] macOS AppIcon.icns"
mkdir -p "$OUT/macos/Resources"
if command -v iconutil >/dev/null 2>&1; then
    SET="$TMP/AppIcon.iconset"
    mkdir -p "$SET"
    for s in 16 32 128 256 512; do
        render "$(pick_macos $s)" $s "$SET/icon_${s}x${s}.png"
        render "$(pick_macos $((s * 2)))" $((s * 2)) "$SET/icon_${s}x${s}@2x.png"
    done
    iconutil -c icns "$SET" -o "$OUT/macos/Resources/AppIcon.icns"
else
    echo "  iconutil not found (not macOS): keeping the committed AppIcon.icns"
fi

echo "[3/6] macOS menu bar template images"
for m in vi en off; do
    render "$ICONS/menubar-$m.svg" 18 "$OUT/macos/Resources/menubar-$m.png"
    render "$ICONS/menubar-$m.svg" 36 "$OUT/macos/Resources/menubar-$m@2x.png"
done

echo "[4/6] Windows VisKey.ico and tray icons"
pngs=()
for s in 16 20 24 32 40 48 64 256; do
    render "$(pick_flat $s)" $s "$TMP/app-$s.png"
    pngs+=("$TMP/app-$s.png")
done
python3 "$ROOT/scripts/brand_assets.py" ico "$OUT/windows/res/VisKey.ico" "${pngs[@]}"
# light = light taskbar (dark glyph), dark = dark taskbar (white glyph), like the system tray icons.
for m in vi en off; do
    for theme in light dark; do
        color="#16181C"; [[ $theme == dark ]] && color="#FFFFFF"
        python3 "$ROOT/scripts/brand_assets.py" recolor "$ICONS/menubar-$m.svg" "$TMP/tray-$m-$theme.svg" "$color"
        pngs=()
        for s in 16 20 24 32 40 48; do
            render "$TMP/tray-$m-$theme.svg" $s "$TMP/tray-$m-$theme-$s.png"
            pngs+=("$TMP/tray-$m-$theme-$s.png")
        done
        python3 "$ROOT/scripts/brand_assets.py" ico "$OUT/windows/res/tray-$m-$theme.ico" "${pngs[@]}"
    done
done

echo "[5/6] Linux hicolor app icons"
for s in 16 22 24 32 48 64 128 256 512; do
    d="$OUT/linux/ibus/icons/hicolor/${s}x${s}/apps"
    mkdir -p "$d"
    render "$(pick_flat $s)" $s "$d/org.viskey.Settings.png"
done

echo "[6/6] Lockups (Be Vietnam Pro, text as outlines)"
mkdir -p "$CACHE"
FONT="$CACHE/BeVietnamPro-SemiBold-${FONT_COMMIT:0:8}.ttf"
sha_of() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1 || sha256sum "$1" | cut -d' ' -f1; }
if [[ ! -f "$FONT" || "$(sha_of "$FONT")" != "$FONT_SHA256" ]]; then
    curl -fsSL "$FONT_URL" -o "$FONT.part"
    if [[ "$(sha_of "$FONT.part")" != "$FONT_SHA256" ]]; then
        echo "error: Be Vietnam Pro checksum mismatch" >&2
        rm -f "$FONT.part"
        exit 1
    fi
    mv "$FONT.part" "$FONT"
fi
VENV="$CACHE/venv"
if ! "$VENV/bin/python" -c "import fontTools, uharfbuzz" >/dev/null 2>&1; then
    python3 -m venv "$VENV"
    "$VENV/bin/python" -m pip -q install --disable-pip-version-check "${PY_DEPS[@]}"
fi
"$VENV/bin/python" "$ROOT/scripts/brand_assets.py" lockup "$FONT" "$OUT/design/brand"

echo "Done."
