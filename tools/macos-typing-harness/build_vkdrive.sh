#!/bin/sh
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Builds VKDrive.app (the in-VM typing driver) as an app bundle so it is its own TCC
# "responsible process" when started with `open` (a bare CLI launched over tart exec/ssh
# inherits the agent's TCC identity).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:-$HERE/../../build_vmtest}
APP="$OUT/VKDrive.app"
mkdir -p "$APP/Contents/MacOS"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.viskey.vkdrive</string>
<key>CFBundleName</key><string>VKDrive</string>
<key>CFBundleExecutable</key><string>vkdrive</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PL
clang -fobjc-arc -O2 -mmacosx-version-min=11.0 -Wall -Wno-missing-braces -Wno-deprecated-declarations "$HERE/vkdrive.m" \
  -framework Cocoa -framework ApplicationServices -framework Carbon -o "$APP/Contents/MacOS/vkdrive"
codesign -f -s - "$APP"
# The same driver under its own bundle id, for `vkdrive foreigntap` (another app's key tap): running
# beside VKDrive.app, `open` must not mistake one for the other.
FAPP="$OUT/VKForeign.app"
rm -rf "$FAPP"
cp -R "$APP" "$FAPP"
sed -e 's/org.viskey.vkdrive/org.viskey.vkforeign/' -e 's/<string>VKDrive</<string>VKForeign</' "$APP/Contents/Info.plist" > "$FAPP/Contents/Info.plist"
codesign -f -s - "$FAPP"
echo "$APP"
