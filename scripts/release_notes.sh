#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
# Copyright (c) 2026, Ngô Tiến Đạt (1VISION)
# Prints the GitHub release notes (Markdown, Vietnamese + English) for a v* tag.
#
#   scripts/release_notes.sh v1.1.0-beta.6 [REPO_URL]
#
# One text for every publisher of a release; whichever runs first creates the release with it:
#   - scripts/release_create.sh, run by the release jobs of .github/workflows/ci.yml (then adds only
#     the Linux .deb) and windows.yml (only the Windows files), from the tag's checkout;
#   - publish.sh written by scripts/release_macos_signed.sh (the tag's copy of this script), which
#     attaches the signed macOS files.
# None of them rewrites the notes of a release that already exists.
set -euo pipefail

TAG="${1:-}"
REPO_URL="${2:-https://github.com/1vision-work/VisKey}"
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$ ]] || { echo "usage: $0 vX.Y.Z[-pre] [REPO_URL]" >&2; exit 2; }

cat <<EOF
VisKey $TAG - bộ gõ tiếng Việt Telex/VNI (Vietnamese input method). BSD-3-Clause, by 1VISION.

### macOS (Apple Silicon + Intel, macOS 11+)
- Tải \`VisKey-*-macOS.dmg\`, mở ra và kéo VisKey.app vào Applications. Bản này đã ký Developer ID và được Apple notarize: mở bình thường, không cần chuột phải → Open hay \`xattr\`.
- Cấp quyền Trợ năng: System Settings → Privacy & Security → Accessibility → bật VisKey.
- Cập nhật tự động (Sparkle, macOS 12+): VisKey tự kiểm tra bản mới (tối đa 1 lần/ngày) hoặc bấm **Kiểm tra cập nhật…**; bản cập nhật được kiểm tra chữ ký trước khi cài. \`VisKey-*-macOS.zip\` là gói Sparkle tải về, không cần tải tay.
- *EN:* Open the \`.dmg\` and drag VisKey.app into Applications. The app is signed with a Developer ID and notarized by Apple, so it opens normally. Grant Accessibility in System Settings → Privacy & Security → Accessibility. Updates are installed in-app with Sparkle (macOS 12+, "Check for Updates…", signature-verified); the \`.zip\` is the Sparkle update archive.

### Windows (x64 / ARM64)
- Bản portable: giải nén \`VisKey-*-Windows-*-portable.zip\` và chạy \`VisKey.exe\` (một file, không cần cài). Bật/tắt tiếng Việt: Ctrl+Space hoặc Alt+Z.
- Hoặc chạy \`VisKey-*-Windows-Setup.exe\` (x64, cài cho người dùng hiện tại, không cần quyền admin).
- Bản Windows **chưa được ký** (not code-signed): khi SmartScreen cảnh báo, bấm "More info" → "Run anyway".
- *EN:* Unzip the portable zip and run \`VisKey.exe\`, or run the x64 Setup (per-user, no admin). The Windows binaries are not code-signed yet: on the SmartScreen prompt click "More info" → "Run anyway". Toggle Vietnamese with Ctrl+Space or Alt+Z.

### Linux (IBus, Debian/Ubuntu)
- \`sudo apt install ./ibus-viskey_*_all.deb\`
- \`ibus restart\`, rồi thêm "VisKey" vào nguồn nhập (input sources). Cài đặt: \`viskey-settings\`.
- *EN:* Install the \`.deb\` with apt, run \`ibus restart\`, then add "VisKey" to your input sources. Settings: \`viskey-settings\`.

Các file Windows và Linux do CI đính kèm, file macOS do người phát hành tải lên sau khi notarize: có thể xuất hiện chậm vài phút. / Windows and Linux files are attached by CI and the macOS files by the release owner after notarization, so some may appear a few minutes later.

**Code signing & privacy:** [Code signing policy]($REPO_URL/blob/HEAD/CODE_SIGNING_POLICY.md) (macOS: Developer ID + notarized; Windows: SignPath Foundation application pending, not signed) · [Privacy]($REPO_URL/blob/HEAD/PRIVACY.md) (network use: only the optional update check on GitHub; on macOS that is the Sparkle feed, plus the update download when you choose to install it).
EOF
