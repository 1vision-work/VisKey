#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build_macos"
APP_BUNDLE="$BUILD_DIR/VisKey.app"
# Version from the git tag (v1.1.0-beta.5 -> 1.1.0-beta.5), else the default; see scripts/viskey_version.sh.
APP_VER="$(bash "$SCRIPT_DIR/viskey_version.sh")"
# CFBundleVersion: increasing build number, which Sparkle uses to order updates (see viskey_version.sh).
APP_BUILD="$(bash "$SCRIPT_DIR/viskey_version.sh" --build)"
DMG_NAME="VisKey-${APP_VER}-macOS.dmg"
DMG_PATH="$ROOT_DIR/$DMG_NAME"
# --app-only: stop after building and ad-hoc signing build_macos/VisKey.app (no .dmg, no install
# prompt). Used by scripts/release_macos_signed.sh, which re-signs with Developer ID.
APP_ONLY=0
[[ "${1:-}" == "--app-only" ]] && APP_ONLY=1

echo "============================================================"
echo "  VisKey - Trinh tao bo cai dat macOS (.app & .dmg)       "
echo "============================================================"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "[!] Script nay danh cho macOS (Darwin). Tren Linux hay dung scripts/install_linux.sh."
    exit 1
fi

echo "[1/4] Kiem tra trinh bien dich clang++ (Xcode Command Line Tools)..."
if ! command -v clang++ >/dev/null 2>&1; then
    echo "Chua co Xcode Command Line Tools. Dang kich hoat hop thoai cai dat..."
    xcode-select --install
    exit 1
fi

echo "[2/4] Chay bo kiem thu Unit Test C++17..."
mkdir -p "$BUILD_DIR"
clang++ -std=c++17 -O2 "$ROOT_DIR/tests/test_cpp_engine.cpp" -o "$BUILD_DIR/test_cpp_engine"
"$BUILD_DIR/test_cpp_engine"
clang++ -std=c++17 -O2 "$ROOT_DIR/tests/test_update_policy.cpp" -o "$BUILD_DIR/test_update_policy"
"$BUILD_DIR/test_update_policy"

echo "[3/4] Bien dich VisKey.app (Universal Binary arm64 + x86_64)..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$ROOT_DIR/macos/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
# App icon + menu bar images (scripts/gen-brand-assets.sh); keep in sync with VISKEY_MACOS_RESOURCES in CMakeLists.txt.
cp "$ROOT_DIR"/macos/Resources/AppIcon.icns "$ROOT_DIR"/macos/Resources/menubar-*.png "$APP_BUNDLE/Contents/Resources/"
# Licence text inside the app (BSD-3-Clause clause 2), copied before signing; CMakeLists.txt does the same.
cp "$ROOT_DIR/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE"
# Shown in the app (Settings sidebar, About, update check) and in Finder.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VER" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_BUILD" "$APP_BUNDLE/Contents/Info.plist"

# Sparkle 2 (in-app updates): checksum-pinned download, embedded in Contents/Frameworks and loaded at
# run time by macos/ui/VKSparkle.mm (not linked: the app still starts without it).
# VISKEY_NO_SPARKLE=1 builds without it (the app then only links to the release page).
SPARKLE_CFLAGS=()
if [[ "${VISKEY_NO_SPARKLE:-0}" != 1 ]]; then
    SPARKLE_DIR="$(bash "$SCRIPT_DIR/fetch_sparkle.sh")"
    mkdir -p "$APP_BUNDLE/Contents/Frameworks"
    ditto "$SPARKLE_DIR/Sparkle.framework" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
    # VisKey is not sandboxed: Sparkle uses its XPC services only when SUEnableInstallerLauncherService /
    # SUEnableDownloaderService are set, so they are removed (Sparkle docs, "Removing the XPC Services").
    rm -rf "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices" \
           "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework/XPCServices"
    # Headers are only needed to compile; they are not shipped.
    rm -rf "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework/Versions/B/"{Headers,PrivateHeaders,Modules} \
           "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework/"{Headers,PrivateHeaders,Modules}
    # Sparkle's license (MIT, plus the external licenses it lists) ships with every copy of the
    # framework: THIRD_PARTY_NOTICES.md must contain the fetched LICENSE verbatim.
    python3 -I - "$SPARKLE_DIR/LICENSE" "$ROOT_DIR/THIRD_PARTY_NOTICES.md" <<'PY' || exit 1
import sys
lic = open(sys.argv[1], encoding="utf-8").read().strip()
if lic not in open(sys.argv[2], encoding="utf-8").read():
    sys.exit("error: THIRD_PARTY_NOTICES.md does not contain Sparkle's LICENSE (Sparkle version bumped?)")
PY
    cp "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$APP_BUNDLE/Contents/Resources/THIRD_PARTY_NOTICES.md"
    SPARKLE_CFLAGS=(-F "$SPARKLE_DIR")
    echo " -> Sparkle: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SPARKLE_DIR/Sparkle.framework/Resources/Info.plist")"
fi

# Sources: keep in sync with VISKEY_MACOS_SOURCES in CMakeLists.txt.
MACOS_SOURCES=(
    "$ROOT_DIR/macos/VisKeyApp.mm"
    "$ROOT_DIR/macos/ui/VKUIKit.mm"
    "$ROOT_DIR/macos/ui/VKModel.mm"
    "$ROOT_DIR/macos/ui/VKPageBase.mm"
    "$ROOT_DIR/macos/ui/VKPageGeneral.mm"
    "$ROOT_DIR/macos/ui/VKPageMacros.mm"
    "$ROOT_DIR/macos/ui/VKPageApps.mm"
    "$ROOT_DIR/macos/ui/VKPageShortcuts.mm"
    "$ROOT_DIR/macos/ui/VKPageInfo.mm"
    "$ROOT_DIR/macos/ui/VKSettingsWindow.mm"
    "$ROOT_DIR/macos/ui/VKPopover.mm"
    "$ROOT_DIR/macos/ui/VKHUD.mm"
    "$ROOT_DIR/macos/ui/VKOnboarding.mm"
    "$ROOT_DIR/macos/ui/VKUpdate.mm"
    "$ROOT_DIR/macos/ui/VKSparkle.mm"
)

# Try Universal build (arm64 + x86_64), fallback to host architecture
if clang++ -std=c++17 -O2 -fobjc-arc -mmacosx-version-min=11.0 -arch arm64 -arch x86_64 \
    ${SPARKLE_CFLAGS[@]+"${SPARKLE_CFLAGS[@]}"} "${MACOS_SOURCES[@]}" \
    -framework Cocoa -framework ApplicationServices -framework Carbon \
    -o "$APP_BUNDLE/Contents/MacOS/VisKey" 2>/dev/null; then
    echo " -> Da bien dich thanh cong Universal Binary (Apple Silicon + Intel)!"
else
    clang++ -std=c++17 -O2 -fobjc-arc -mmacosx-version-min=11.0 \
        ${SPARKLE_CFLAGS[@]+"${SPARKLE_CFLAGS[@]}"} "${MACOS_SOURCES[@]}" \
        -framework Cocoa -framework ApplicationServices -framework Carbon \
        -o "$APP_BUNDLE/Contents/MacOS/VisKey"
    echo " -> Da bien dich thanh cong cho kien truc may hien tai ($(uname -m))!"
fi

# Ad-hoc codesign so macOS Gatekeeper & TCC Accessibility recognize the bundle cleanly
codesign --force --deep --sign - "$APP_BUNDLE"

if [[ "$APP_ONLY" == 1 ]]; then
    echo " -> --app-only: $APP_BUNDLE"
    exit 0
fi

echo "[4/4] Dong goi bo cai dat $DMG_NAME..."
DMG_STAGE="$BUILD_DIR/dmg_stage"
rm -rf "$DMG_STAGE" "$DMG_PATH"
mkdir -p "$DMG_STAGE"
cp -R "$APP_BUNDLE" "$DMG_STAGE/"
cp "$ROOT_DIR/LICENSE" "$DMG_STAGE/LICENSE"
ln -s /Applications "$DMG_STAGE/Applications"

hdiutil create -volname "VisKey Installer" \
    -srcfolder "$DMG_STAGE" \
    -ov -format UDZO "$DMG_PATH" >/dev/null

echo ""
echo "============================================================"
echo " HOAN TAT! Da tao xong:"
echo "  1. App Bundle : $APP_BUNDLE"
echo "  2. File .DMG  : $DMG_PATH"
echo "============================================================"

read -p "Ban co muon cai dat luon VisKey.app vao /Applications va khoi dong ngay khong? [Y/n]: " ans
ans=${ans:-Y}
if [[ "$ans" =~ ^[Yy]$ ]]; then
    killall VisKey 2>/dev/null || true
    cp -R "$APP_BUNDLE" /Applications/
    xattr -cr /Applications/VisKey.app 2>/dev/null || true
    open /Applications/VisKey.app
    echo "Da cai dat vao /Applications/VisKey.app va khoi dong!"
    echo "Luu y: Hay cap quyen cho VisKey trong System Settings -> Privacy & Security -> Accessibility."
fi
