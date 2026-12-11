#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
set -e
# Package modes must not depend on the caller's umask (install_linux.sh runs this on users'
# machines): dpkg-deb rejects a DEBIAN directory that is not 0755..0775, and a 0750
# /usr/share/viskey would be unreadable for users.
umask 022

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PKG_NAME="ibus-viskey"
# Binary .deb attached to GitHub releases. The Launchpad PPA builds from debian/ instead
# (scripts/build_debian_source.sh); both install the tree from scripts/linux_install_tree.sh.
# Version from the git tag (v1.1.0-beta.5 -> 1.1.0-beta.5), else the default in
# linux/ibus/viskey_version.py; see scripts/viskey_version.sh. The package uses the Debian form
# (1.1.0~beta.5, so the pre-release sorts before 1.1.0); the app shows the original string.
APP_VER="$(bash "$SCRIPT_DIR/viskey_version.sh")"
PKG_VER="$(bash "$SCRIPT_DIR/viskey_version.sh" --deb)"
DEB_STAGE="/tmp/${PKG_NAME}_${PKG_VER}_all"
OUT_DEB="$ROOT_DIR/${PKG_NAME}_${PKG_VER}_all.deb"

rm -rf "$DEB_STAGE"
mkdir -p "$DEB_STAGE/DEBIAN"
# Package contents: the same tree debian/rules (Launchpad PPA) installs.
bash "$SCRIPT_DIR/linux_install_tree.sh" "$DEB_STAGE"
chmod 0755 "$DEB_STAGE/DEBIAN"

# Settings UI: "gir1.2-adw-1 | python3-tk". apt satisfies an alternative with its first entry,
# so every distro that ships libadwaita (Ubuntu 22.04+, Debian 12+; gir1.2-adw-1 itself pulls
# gir1.2-gtk-4.0) gets the GTK4/libadwaita UI, while older ones (e.g. Debian 11) can still
# install the package and get the Tk fallback instead of an unsatisfiable dependency.
cat > "$DEB_STAGE/DEBIAN/control" <<EOF
Package: ibus-viskey
Version: ${PKG_VER}
Section: utils
Priority: optional
Architecture: all
Depends: python3, ibus, python3-gi, gir1.2-ibus-1.0, gir1.2-adw-1 | python3-tk
Maintainer: Ngô Tiến Đạt (1VISION) <12200750+datntpro@users.noreply.github.com>
Description: Bo go Tieng Viet VisKey cho Linux (IBus + GUI Settings)
 Bo go Tieng Viet Telex/VNI thong minh cho Linux:
  - Ho tro che do Khong gach chan (No Preedit Underline) va Wayland
  - Tu dong khoi phuc tu tieng Anh khi go song ngu (window, software, book...)
  - Dat dau tu do va tu dong dich chuyen dau thanh (Kieu cu & Kieu moi)
  - Giao dien Bang dieu khien (viskey-settings, GTK4/libadwaita) quan ly Go tat va Quick Telex
EOF

cat > "$DEB_STAGE/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v ibus >/dev/null 2>&1; then
    ibus write-cache --system 2>/dev/null || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t /usr/share/icons/hicolor 2>/dev/null || true
fi
exit 0
EOF
cat > "$DEB_STAGE/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
# Drop VisKey from the IBus registry cache (same as debian/postrm).
if [ "$1" = remove ] && command -v ibus >/dev/null 2>&1; then
    ibus write-cache --system 2>/dev/null || true
fi
exit 0
EOF
chmod 0755 "$DEB_STAGE/DEBIAN/postinst" "$DEB_STAGE/DEBIAN/postrm"
# Every directory in the package 0755, whatever install(1) and mkdir did.
find "$DEB_STAGE" -type d -exec chmod 0755 {} +

dpkg-deb --build --root-owner-group "$DEB_STAGE" "/tmp/${PKG_NAME}_${PKG_VER}_all.deb"
cp "/tmp/${PKG_NAME}_${PKG_VER}_all.deb" "$OUT_DEB"
rm -rf "$DEB_STAGE" "/tmp/${PKG_NAME}_${PKG_VER}_all.deb"
echo "Built Debian package: $OUT_DEB"
