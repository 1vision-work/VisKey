#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Installs the VisKey IBus engine and settings app into DESTDIR (a package staging root):
#
#   scripts/linux_install_tree.sh <DESTDIR> [--no-doc]
#
# Used by scripts/build_linux_deb.sh (binary .deb) and debian/rules (Launchpad PPA source package),
# so both ship the same files. --no-doc leaves out /usr/share/doc/ibus-viskey (debhelper installs
# debian/copyright there itself). The Arch PKGBUILD (packaging/aur) installs the same list from a
# release tarball; CI compares the two (tests/test_linux_packaging.py).
# The version stamped into the installed files comes from scripts/viskey_version.sh
# ($VISKEY_VERSION, else the git tag, else linux/ibus/viskey_version.py).
# Portable (GNU and BSD install/sed), so it also runs on macOS.
set -euo pipefail
# Modes must not follow the caller's umask (e.g. 027 would make /usr/share/viskey 0750).
umask 022

DESTDIR="${1:?usage: $0 <DESTDIR> [--no-doc]}"
WITH_DOC=1
[[ "${2:-}" == "--no-doc" ]] && WITH_DOC=0
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_VER="$(bash "$SCRIPT_DIR/viskey_version.sh")"
ICON_SRC="$ROOT_DIR/linux/ibus/icons/hicolor/scalable/actions"
SHARE="$DESTDIR/usr/share/viskey"

install -d "$SHARE/core" "$SHARE/ibus" "$SHARE/icons/hicolor/scalable/actions" \
    "$DESTDIR/usr/libexec" "$DESTDIR/usr/bin" "$DESTDIR/usr/share/ibus/component" \
    "$DESTDIR/usr/share/applications" "$DESTDIR/usr/share/icons/hicolor/scalable/apps"

install -m 0644 "$ROOT_DIR/core/viskey_engine.py" "$SHARE/core/"
# ibus_viskey.py and viskey_settings.py are also runnable directly (python3 path/to/file.py).
install -m 0755 "$ROOT_DIR/linux/ibus/ibus_viskey.py" "$ROOT_DIR/linux/ibus/viskey_settings.py" "$SHARE/ibus/"
install -m 0644 "$ROOT_DIR/linux/ibus/viskey_settings_tk.py" "$ROOT_DIR/linux/ibus/viskey_settings_model.py" \
    "$ROOT_DIR/linux/ibus/viskey_version.py" "$SHARE/ibus/"
install -m 0644 "$ROOT_DIR/linux/ibus/viskey.xml" "$DESTDIR/usr/share/ibus/component/"
# Stamp the build version into the packaged copies (shown in viskey-settings and by IBus).
sed -i.orig "s/^VERSION = \".*\"/VERSION = \"$APP_VER\"/" "$SHARE/ibus/viskey_version.py"
sed -i.orig "s|<version>.*</version>|<version>$APP_VER</version>|" "$DESTDIR/usr/share/ibus/component/viskey.xml"
rm -f "$SHARE/ibus/viskey_version.py.orig" "$DESTDIR/usr/share/ibus/component/viskey.xml.orig"
grep -qx "VERSION = \"$APP_VER\"" "$SHARE/ibus/viskey_version.py"
grep -q "<version>$APP_VER</version>" "$DESTDIR/usr/share/ibus/component/viskey.xml"

install -m 0644 "$ROOT_DIR/design/icons/appicon-1024.svg" "$SHARE/icons/"
install -m 0644 "$ROOT_DIR/design/icons/appicon-1024.svg" "$DESTDIR/usr/share/icons/hicolor/scalable/apps/org.viskey.Settings.svg"
install -m 0644 "$ICON_SRC"/viskey-*-symbolic.svg "$SHARE/icons/hicolor/scalable/actions/"
# Raster app icons (scripts/gen-brand-assets.sh) for panels and docks that do not scale the SVG well.
for png in "$ROOT_DIR"/linux/ibus/icons/hicolor/*x*/apps/org.viskey.Settings.png; do
    size_dir="$(basename "$(dirname "$(dirname "$png")")")"
    install -d "$DESTDIR/usr/share/icons/hicolor/$size_dir/apps"
    install -m 0644 "$png" "$DESTDIR/usr/share/icons/hicolor/$size_dir/apps/org.viskey.Settings.png"
done

cat > "$DESTDIR/usr/libexec/ibus-engine-viskey" <<'EOF'
#!/usr/bin/env bash
exec /usr/bin/python3 /usr/share/viskey/ibus/ibus_viskey.py "$@"
EOF
cat > "$DESTDIR/usr/bin/viskey-settings" <<'EOF'
#!/usr/bin/env bash
exec /usr/bin/python3 /usr/share/viskey/ibus/viskey_settings.py "$@"
EOF
chmod 0755 "$DESTDIR/usr/libexec/ibus-engine-viskey" "$DESTDIR/usr/bin/viskey-settings"

cat > "$DESTDIR/usr/share/applications/viskey-settings.desktop" <<'EOF'
[Desktop Entry]
Name=VisKey
GenericName=Bộ gõ tiếng Việt
Comment=Cài đặt bộ gõ tiếng Việt VisKey: kiểu gõ Telex/VNI, gõ tắt, chẩn đoán IBus
Exec=/usr/bin/viskey-settings
Icon=org.viskey.Settings
Terminal=false
Type=Application
Categories=Settings;Utility;
Keywords=Vietnamese;Telex;VNI;IBus;tiếng Việt;bộ gõ;
StartupWMClass=org.viskey.Settings
EOF
chmod 0644 "$DESTDIR/usr/share/applications/viskey-settings.desktop"

if [[ "$WITH_DOC" == 1 ]]; then
    install -d "$DESTDIR/usr/share/doc/ibus-viskey"
    install -m 0644 "$ROOT_DIR/debian/copyright" "$DESTDIR/usr/share/doc/ibus-viskey/copyright"
    install -m 0644 "$ROOT_DIR/LICENSE" "$DESTDIR/usr/share/doc/ibus-viskey/LICENSE"
fi
