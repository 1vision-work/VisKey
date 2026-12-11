<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="design/brand/lockup-horizontal-dark.svg">
    <img src="design/brand/lockup-horizontal.svg" alt="VisKey" width="300">
  </picture>
</p>

# VisKey — Bộ Gõ Tiếng Việt Đa Nền Tảng (macOS, Linux & Windows)

[![CI](https://github.com/1vision-work/VisKey/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/1vision-work/VisKey/actions/workflows/ci.yml)
[![Windows](https://github.com/1vision-work/VisKey/actions/workflows/windows.yml/badge.svg?branch=master)](https://github.com/1vision-work/VisKey/actions/workflows/windows.yml)
[![License: BSD-3-Clause](https://img.shields.io/badge/License-BSD_3--Clause-blue.svg)](LICENSE)

> **Tải về:** bộ cài dựng sẵn có tại trang [**GitHub Releases**](https://github.com/1vision-work/VisKey/releases) (xem [mục 5](#5-cài-đặt-từ-github-releases)). File nhị phân không được lưu trong mã nguồn.

**VisKey** là bộ gõ Tiếng Việt Telex/VNI cho **macOS** 11 trở lên (Apple Silicon & Intel), **Linux** (qua IBus) và **Windows** 10/11 (x64; bản ARM64 là thử nghiệm).

> **Quyền riêng tư & ký số:** VisKey không gửi nội dung gõ hay cấu hình đi đâu cả; kết nối mạng duy nhất là kiểm tra cập nhật trên GitHub (tắt được) — xem [`PRIVACY.md`](PRIVACY.md). Chính sách ký số (đang chờ duyệt, bản phát hành hiện **chưa** được ký): [`CODE_SIGNING_POLICY.md`](CODE_SIGNING_POLICY.md). Đóng góp: [`CONTRIBUTING.md`](CONTRIBUTING.md).

## English

**VisKey** is a free, open-source (BSD-3-Clause) Vietnamese input method (Telex and VNI) for **Windows** 10/11, **macOS** 11+ and **Linux** (IBus), published by 1VISION. Builds are available on [GitHub Releases](https://github.com/1vision-work/VisKey/releases).

* **Install on macOS with Homebrew** (own tap [`1vision-work/homebrew-tap`](https://github.com/1vision-work/homebrew-tap), the `.dmg` of the newest release):
  ```bash
  brew install --cask 1vision-work/tap/viskey@beta
  ```
  Use the full name: Homebrew 7 loads casks from a third-party tap only once it is trusted, and this command does that. Then allow VisKey under *System Settings → Privacy & Security → Accessibility*. VisKey updates itself (Sparkle), so `brew upgrade` leaves it alone; `brew uninstall --cask --zap viskey@beta` also removes its settings. A `viskey` cask for stable releases follows with 1.1.0. Packaging details (Homebrew, Launchpad PPA, AUR): [docs/PACKAGING.md](docs/PACKAGING.md).

* **Privacy:** keystrokes, typed text and settings stay on your computer. There is no telemetry or analytics. The only network request is an anonymous update check against the public GitHub releases API, which runs when you click *Check for updates* or automatically at most once a day. The automatic check can be switched off, and VisKey never downloads or installs anything by itself. Details: [PRIVACY.md](PRIVACY.md).
* **Code signing:** an application to the SignPath Foundation is planned. Current releases are **not** code-signed. See [CODE_SIGNING_POLICY.md](CODE_SIGNING_POLICY.md).
* **Licence:** BSD 3-Clause ([LICENSE](LICENSE)), Copyright (c) 2026, Ngô Tiến Đạt (1VISION). Anyone may use, modify and redistribute VisKey, including commercially, as long as the copyright notice and licence are kept (in the documentation of binary packages too). Releases up to and including `v1.1.0-beta.5` were published under the MIT License. "VisKey" and its logo are trademarks: forks must use a different name and logo ([TRADEMARKS.md](TRADEMARKS.md)).
* **Attribution:** if you reuse or fork VisKey, please credit it as "VisKey by Ngô Tiến Đạt (1VISION)" with a link to <https://github.com/1vision-work/VisKey>.
* **Origin:** VisKey's current source code was written independently and contains no code from Unikey, OpenKey, EVKey, IBus-Bamboo or Fcitx5-Unikey; early internal prototypes (October 2026) were based on OpenKey (GPLv3) and have been fully replaced.
* **Contributing:** issues and pull requests are welcome. Contributions are accepted under the same BSD 3-Clause License, and all external pull requests must be reviewed and approved by a maintainer before they are merged. See [CONTRIBUTING.md](CONTRIBUTING.md).
* **Build & test:** see section 6 and section 7 below (the commands are the same on every platform), as well as [VISKEY_BUILD_GUIDE.md](VISKEY_BUILD_GUIDE.md).

## 1. Giấy phép & Mã nguồn

* **Giấy phép BSD 3 điều khoản** (BSD-3-Clause, [`LICENSE`](LICENSE)), Copyright (c) 2026, Ngô Tiến Đạt (1VISION): được tự do sử dụng (kể cả mục đích thương mại), sửa đổi và phân phối lại, với điều kiện giữ nguyên thông báo bản quyền và nội dung giấy phép (với bản nhị phân: trong tài liệu hoặc file đi kèm), và không dùng tên chủ sở hữu để quảng bá sản phẩm phái sinh khi chưa được phép.
* **Ghi công khi dùng lại:** nếu bạn dùng lại hoặc fork VisKey, vui lòng ghi công "VisKey của Ngô Tiến Đạt (1VISION)" kèm liên kết tới <https://github.com/1vision-work/VisKey>.
* **Các bản phát hành cũ:** các bản đến hết `v1.1.0-beta.5` đã được phát hành theo giấy phép MIT; từ sau đó, mã nguồn được cấp phép theo BSD-3-Clause.
* **Nhãn hiệu:** tên "VisKey" và logo (`design/icons/`, `design/brand/`) là nhãn hiệu của Ngô Tiến Đạt / 1VISION; giấy phép mã nguồn không cấp quyền dùng nhãn hiệu. Bản fork phải đổi tên và dùng logo khác — xem [`TRADEMARKS.md`](TRADEMARKS.md).
* **Đóng góp:** phần đóng góp được nhận theo cùng giấy phép BSD-3-Clause; bạn vẫn giữ quyền tác giả (xem [`CONTRIBUTING.md`](CONTRIBUTING.md)).
* **Thành phần bên thứ ba duy nhất: Sparkle 2 trong app macOS** (cập nhật tự động). Sparkle dùng giấy phép MIT và tự đóng kèm mã của bên khác: bsdiff/bspatch (BSD-2-Clause), sais-lite (MIT), orlp/ed25519 (zlib) và `SUSignatureVerifier` (BSD-2-Clause). Toàn văn các giấy phép này nằm trong [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md), được đóng kèm app ở `VisKey.app/Contents/Resources/THIRD_PARTY_NOTICES.md`. Framework không nằm trong kho mã: `scripts/fetch_sparkle.sh` tải bản đã ghim phiên bản và SHA-256 lúc build (xem `VISKEY_BUILD_GUIDE.md` mục 3.6). Bản Windows và Linux không nhúng thư viện bên thứ ba.
* **Không nhúng mã hay thư viện bên thứ ba nào khác:** kho mã không chứa thư viện, font chữ hay bộ biểu tượng của bên thứ ba (ngoài giấy phép Sparkle nói trên, không có thông báo ghi công bên thứ ba bắt buộc nào). Các biểu tượng trong `design/icons/` và `linux/ibus/icons/` là SVG của dự án; mọi ảnh raster (`.icns`, `.ico`, PNG) được dựng lại từ các SVG đó bằng `scripts/gen-brand-assets.sh`. Riêng logo chữ trong `design/brand/` dùng hình chữ (outline) của font Be Vietnam Pro (SIL Open Font License 1.1); font không nằm trong kho mã và không được nhúng vào ứng dụng — giao diện dùng font hệ thống. Ứng dụng chỉ dùng API và tài nguyên có sẵn của hệ điều hành: Cocoa/CoreGraphics/Carbon trên macOS (kể cả SF Symbols), Win32/Direct2D/DirectWrite trên Windows (kể cả font biểu tượng Segoe Fluent Icons / Segoe MDL2 Assets nếu máy có), IBus + GTK4/libadwaita (hoặc Tkinter) trên Linux.
* **Nguồn gốc mã:** Mã nguồn hiện tại của VisKey được viết độc lập và không chứa mã của Unikey, OpenKey, EVKey, IBus-Bamboo hay Fcitx5-Unikey; các bản thử nghiệm nội bộ ban đầu (10/2026) từng dựa trên OpenKey (GPLv3) và đã được thay thế hoàn toàn.

## 2. Tính năng (đối chiếu với mã nguồn)

Bộ lõi có hai bản tương đương: C++17 header-only (`core/viskey_engine.hpp`, dùng cho macOS, Windows và CLI) và Python 3 (`core/viskey_engine.py`, dùng cho Linux).

| Tính năng | Cách hoạt động | Nền tảng |
| :--- | :--- | :--- |
| **Telex & VNI** | Chuyển kiểu gõ trong Bảng điều khiển, bảng nhanh, hoặc bằng phím tắt (macOS/Windows; mặc định chưa gán). | Cả 3 |
| **Đặt dấu tự do & tự dịch dấu** | Dấu thanh được lưu riêng và đặt lại mỗi khi âm tiết thay đổi (`hoas` → `hóa`, gõ thêm `n` → `hoán`; `tuasna` → `tuấn`). Tùy chọn **Kiểu cũ** (`hòa`, `thúy`, `khỏe` — mặc định) hoặc **Kiểu mới** (`hoà`, `thuý`, `khoẻ`), áp dụng cho vần `oa`, `oe`, `uy` không có phụ âm cuối. | Cả 3 |
| **Kiểm tra âm vị & tự khôi phục từ tiếng Anh** | Kiểm tra 27 phụ âm đầu, 8 phụ âm cuối, bảng tổ hợp nguyên âm hợp lệ, luật `c/k/gh/ngh`, luật chỉ cho dấu sắc/nặng với âm cuối `c/ch/p/t`, kèm danh sách khoảng 300 từ tiếng Anh dễ nhầm. Từ không hợp lệ được trả về nguyên phím đã gõ (`window`, `software`, `refresh`, `book`, `feel`, `view`, `test`, `macos`, `linux`…). Bật mặc định. | Cả 3 |
| **Sửa lỗi gợi ý (autocomplete) của trình duyệt** | Trước khi viết lại chữ, VisKey gửi ký tự `U+202F` (Narrow No-Break Space) kèm một phím xóa để bỏ vùng gợi ý đang bôi đen. Dùng khi bung gõ tắt, khôi phục từ tiếng Anh, sửa sau phím xóa, thay từ 1 ký tự, và cho mọi lần sửa 1 ký tự trong các ứng dụng có sẵn trong danh sách — macOS: Spotlight, Safari, Chrome, Arc, Brave, Edge, Firefox, Excel; Windows: `chrome`, `msedge`, `brave`, `firefox`, `arc`, `searchhost`, `excel`. Bật mặc định. | macOS, Windows |
| **Gõ không gạch chân** | macOS bắt phím bằng `CGEventTap`, Windows bằng `WH_KEYBOARD_LL`, rồi gửi thẳng chuỗi Unicode. Linux có tùy chọn **Không gạch chân** (bật mặc định): xóa chữ cũ bằng `delete_surrounding_text` nếu ứng dụng hỗ trợ, nếu không thì giả lập phím BackSpace. Khi tắt tùy chọn này (dùng preedit), từ đang gõ được chốt lại khi ô nhập mất focus. | Cả 3 |
| **Ghi nhớ VI/EN theo ứng dụng** | Lưu chế độ riêng cho từng ứng dụng (Bundle ID trên macOS, tên `.exe` trên Windows). Mặc định dùng EN cho: Terminal, iTerm2, Warp, Alacritty, kitty (macOS); `cmd`, `powershell`, `pwsh`, Windows Terminal, `mintty`, `conhost` (Windows). | macOS, Windows |
| **Tự bật lại event tap & Secure Input** | Tự bật lại `CGEventTap` khi macOS tắt nó (do quá thời gian hoặc do người dùng). Khi bật Secure Input (ô mật khẩu), VisKey để phím đi thẳng, không xử lý. | macOS |
| **Gõ tắt giữ kiểu chữ hoa** | Có sẵn: `vn` → `Việt Nam`, `ko` → `không`, `dc` → `được`, `uh` → `ừ`, `ntn` → `như thế nào`, `bt` → `bình thường`, `mn` → `mọi người`. Giữ kiểu chữ (`ko` → `không`, `Ko` → `Không`, `KO` → `KHÔNG`). Nhập/xuất danh sách dạng JSON hoặc dạng `viết tắt<TAB>nội dung`, có đếm số lần dùng. | Cả 3 |
| **Quick Telex** | `cc=ch`, `gg=gi`, `kk=kh`, `nn=ng`, `qq=qu`, `pp=ph`, `tt=th` ở đầu từ, chỉ trong Telex. Tắt mặc định. | Cả 3 |
| **Kiểm tra cập nhật** | Bấm nút kiểm tra, hoặc tự kiểm tra tối đa 1 lần mỗi 24 giờ (bật mặc định, tắt được). Chỉ đọc danh sách bản phát hành công khai trên GitHub và báo khi có bản mới; không tự tải hay tự cài (chi tiết: [`PRIVACY.md`](PRIVACY.md)). | Cả 3 |

## 3. Giao diện & Phím tắt

### Ảnh chụp giao diện (Linux)

<img src="docs/screenshots/linux-general-light.png" alt="viskey-settings – tab Chung" width="600">

*Bảng điều khiển `viskey-settings` – tab **Chung**: bật/tắt tiếng Việt, chọn Telex/VNI, vị trí đặt dấu, Quick Telex, không gạch chân.*

<img src="docs/screenshots/linux-macros-light.png" alt="viskey-settings – tab Gõ tắt" width="600">

*Tab **Gõ tắt**: thêm/lọc/nhập/xuất cụm từ gõ tắt, đếm số lần dùng.*

<img src="docs/screenshots/linux-about-update-light.png" alt="viskey-settings – tab Giới thiệu" width="600">

*Tab **Giới thiệu** với thông báo có bản cập nhật mới.*

<img src="docs/screenshots/linux-general-dark.png" alt="viskey-settings – giao diện tối" width="600">

*Giao diện tối.*

> Ảnh được tạo bằng `python3 linux/ibus/viskey_settings.py --ui-snapshot` với dữ liệu mẫu; ảnh giao diện macOS/Windows sẽ được bổ sung sau.

### 3.1. Biểu tượng trạng thái
* **macOS:** biểu tượng VisKey kèm chữ `VI` / `EN` trên thanh menu. Bấm chuột trái mở bảng nhanh (VI/EN, Telex/VNI, quy tắc cho ứng dụng đang mở). Bấm chuột phải (hoặc Ctrl+click) mở menu rút gọn: *Bảng điều khiển…* (`Cmd + ,`), *Thoát VisKey*. Khi đổi VI/EN, một HUD nhỏ hiện lên (tắt được).
* **Windows:** biểu tượng ở khay hệ thống (màu khi đang gõ VI, xám khi đang gõ EN). Bấm chuột trái mở bảng nhanh, bấm đúp mở Bảng điều khiển, bấm chuột phải mở menu (Mở Bảng điều khiển / Bật-Tắt tiếng Việt / Thoát VisKey).
* **Linux:** VisKey không có biểu tượng khay riêng. Nó dùng biểu tượng của IBus (ký hiệu `VI`), và menu của IBus có mục chọn Telex/VNI.

### 3.2. Phím tắt mặc định

| Thao tác | macOS | Windows | Linux |
| :--- | :--- | :--- | :--- |
| Bật/tắt tiếng Việt | `Ctrl + Space` (đổi được; có phím phụ, mặc định chưa gán) | `Ctrl + Space` hoặc `Alt + Z` (đổi được) | Phím chuyển bộ gõ của IBus / GNOME (VisKey không đặt phím riêng) |
| Đổi Telex ↔ VNI | Chưa gán (đặt trong *Phím tắt*) | Chưa gán (đặt trong *Phím tắt*) | Menu IBus |
| Mở Bảng điều khiển | `Cmd + ,` | Bấm đúp biểu tượng khay | Lệnh `viskey-settings` |

### 3.3. Bảng điều khiển (tự lưu, không có nút "Lưu")
* **macOS:** các trang *Chung, Gõ tắt, Theo ứng dụng, Phím tắt, Quyền & Bảo mật, Giới thiệu* (kiểm tra cập nhật nằm trong *Giới thiệu*). Lần đầu mở, hoặc khi chưa có quyền Trợ năng, có cửa sổ hướng dẫn 3 bước: chọn kiểu gõ, cấp quyền, gõ thử. Cấu hình lưu trong `NSUserDefaults`. Tùy chọn khởi động cùng máy (tắt mặc định) tạo file `~/Library/LaunchAgents/org.viskey.inputmethod.plist`.
* **Windows (`VisKey.exe`):** các trang *Chung, Gõ tắt, Theo ứng dụng, Phím tắt, Cập nhật, Giới thiệu*, giao diện sáng/tối theo Windows. Cấu hình lưu trong Registry `HKCU\Software\VisKey` (khóa con `Macros`, `MacroUsage`, `AppRules`). Tùy chọn khởi động cùng Windows ghi giá trị `VisKey` vào `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`.
* **Linux (`viskey-settings`):** giao diện GTK4/libadwaita (nếu thiếu thì dùng bản Tkinter) với các tab *Chung, Gõ tắt, Giới thiệu*. Cấu hình lưu ở `~/.config/viskey/config.json`; bộ gõ đọc lại file này khi ô nhập nhận focus, nên không cần khởi động lại IBus.
* Cả 3 nền tảng đều có tham số `--ui-snapshot <thư-mục>` để chụp ảnh giao diện bằng dữ liệu mẫu (không bắt phím, không đọc cấu hình thật):
  `VisKey.app/Contents/MacOS/VisKey --ui-snapshot ./shots` · `VisKey.exe --ui-snapshot shots` · `python3 linux/ibus/viskey_settings.py --ui-snapshot shots`.

## 4. Cấu trúc Thư mục Dự án

```text
VisKey/
├── README.md                          # Tài liệu tổng quan (file này)
├── LICENSE                            # Giấy phép BSD 3 điều khoản (BSD-3-Clause)
├── TRADEMARKS.md                      # Chính sách nhãn hiệu VisKey (tên & logo)
├── THIRD_PARTY_NOTICES.md             # Tài liệu bên thứ ba (outline font Be Vietnam Pro, OFL)
├── PRIVACY.md                         # Chính sách quyền riêng tư (kết nối mạng, dữ liệu lưu trên máy)
├── CODE_SIGNING_POLICY.md             # Chính sách ký số (SignPath Foundation, đang chờ duyệt)
├── CONTRIBUTING.md                    # Hướng dẫn đóng góp, quy định review PR
├── VISKEY_BUILD_GUIDE.md              # Hướng dẫn build & đóng gói chi tiết
├── VISKEY_ARCHITECTURE_FOR_DEVS.md    # Kiến trúc & thuật toán cho developer
├── CMakeLists.txt                     # CMake: CLI, các bài test (ctest), VisKey.app (macOS), VisKey.exe (Windows)
├── Install_macOS.command              # Nhấp đúp trên macOS để chạy scripts/build_macos_installer.sh
├── Build_Windows.bat                  # Script build Windows cũ (xem mục 6.3)
├── Run_VisKey_Windows.bat             # Chạy VisKey.exe nếu có, nếu không thì chạy bản Python portable
├── .github/
│   ├── PULL_REQUEST_TEMPLATE.md       # Mẫu mô tả pull request
│   ├── release.yml                    # Nhóm thay đổi trong ghi chú phát hành tự sinh
│   └── workflows/
│       ├── ci.yml                     # Linux (.deb) + macOS (.app/.dmg), tạo pre-release khi push tag v*
│       ├── packaging.yml              # Build gói PPA (Ubuntu 22.04/24.04/26.04) và PKGBUILD (Arch) để không bị lỗi thời
│       └── windows.yml                # VisKey.exe x64/ARM64, zip portable, bộ cài Inno Setup
├── core/
│   ├── viskey_engine.hpp              # Bộ lõi C++17 header-only
│   ├── viskey_engine.py               # Bộ lõi Python 3 (dùng cho Linux)
│   └── viskey_cli.cpp                 # Công cụ gõ thử trên Terminal
├── macos/
│   ├── VisKeyApp.mm                   # Ứng dụng macOS (thanh menu, CGEventTap)
│   ├── Info.plist                     # Bundle ID org.viskey.inputmethod, LSUIElement, macOS 11.0+
│   ├── VisKey.entitlements            # Entitlements (rỗng) cho bản ký Developer ID + hardened runtime
│   ├── release.env                    # Thiết lập ký/notarize (không chứa bí mật)
│   └── ui/                            # Bảng điều khiển, bảng nhanh, HUD, hướng dẫn lần đầu, kiểm tra cập nhật
├── linux/ibus/
│   ├── ibus_viskey.py                 # Bộ gõ IBus
│   ├── viskey_settings.py             # Bảng điều khiển GTK4/libadwaita (viskey-settings)
│   ├── viskey_settings_tk.py          # Bảng điều khiển dự phòng bằng Tkinter
│   ├── viskey_settings_model.py       # Logic cấu hình dùng chung (đọc/ghi config, gõ tắt, cập nhật)
│   ├── viskey_version.py              # Số phiên bản Linux (dùng khi đóng gói .deb)
│   ├── viskey.xml                     # Khai báo component IBus
│   └── icons/                         # Biểu tượng symbolic cho giao diện Linux
├── windows/
│   ├── VisKeyWin.cpp                  # Ứng dụng Windows (khay hệ thống, WH_KEYBOARD_LL, SendInput)
│   ├── ui/                            # Bảng điều khiển & bảng nhanh (Direct2D), lưu Registry, chính sách cập nhật
│   ├── res/                           # Icon + thông tin phiên bản (VisKey.rc, VisKey.ico)
│   ├── installer/VisKey.iss           # Bộ cài Inno Setup (x64, cài cho người dùng hiện tại)
│   ├── tests/test_update_policy.cpp   # Test logic kiểm tra cập nhật trên Windows
│   ├── README-Windows.txt             # Hướng dẫn kèm trong file zip portable
│   └── VisKey_Windows_Portable.pyw    # Bản Python (ctypes + Tkinter) rút gọn, không cần biên dịch
├── design/                            # tokens.json (màu, bố cục) và biểu tượng SVG
├── docs/UI_V2.md                      # Đặc tả giao diện chung cho 3 nền tảng
├── docs/PACKAGING.md                  # Homebrew, Launchpad PPA, AUR: cách đóng gói và các bước của chủ dự án
├── debian/                            # Gói nguồn Debian cho Launchpad PPA (debuild -S)
├── packaging/aur/                     # PKGBUILD + .SRCINFO của gói AUR ibus-viskey, update.sh
├── scripts/
│   ├── build_macos_installer.sh       # Build VisKey.app (Universal nếu được) + VisKey-<phiên bản>-macOS.dmg
│   ├── release_macos_signed.sh        # Ký Developer ID + notarize + staple bản phát hành macOS (chạy trên máy người ký)
│   ├── build_linux_deb.sh             # Đóng gói ibus-viskey_<phiên bản>_all.deb
│   ├── linux_install_tree.sh          # Danh sách file cài đặt Linux, dùng chung cho .deb và gói PPA
│   ├── build_debian_source.sh         # Gói nguồn PPA cho từng bản Ubuntu (debuild -S)
│   └── install_linux.sh               # Cài đặt trên Debian/Ubuntu (qua .deb) hoặc chép file trực tiếp
└── tests/
    ├── test_cpp_engine.cpp            # 109 bài test bộ lõi C++
    ├── test_python_engine.py          # 109 bài test bộ lõi Python
    ├── data/typing_regression.tsv     # 11.683 kịch bản gõ Telex/VNI × cấu hình (sinh tự động)
    ├── gen_typing_regression.py       # Sinh file .tsv (--check để kiểm tra file có cũ không)
    ├── test_typing_regression.cpp     # Chạy các kịch bản .tsv trên bộ lõi C++
    ├── test_typing_regression.py      # Chạy các kịch bản .tsv trên bộ lõi Python
    ├── test_update_policy.cpp         # Test logic kiểm tra cập nhật trên macOS
    ├── test_linux_settings.py         # 42 bài test logic cấu hình Linux
    ├── test_linux_update_check.py     # 20 bài test kiểm tra cập nhật Linux
    └── test_design_tokens.py          # Kiểm tra design/tokens.json
```

## 5. Cài đặt từ GitHub Releases

Khi push tag `v*`, CI tạo một **pre-release** trên trang [Releases](https://github.com/1vision-work/VisKey/releases). File Windows được workflow riêng đính kèm nên có thể xuất hiện chậm vài phút.

| Nền tảng | File |
| :--- | :--- |
| macOS (Apple Silicon + Intel) | `VisKey-<phiên bản>-macOS.dmg` |
| Linux (Debian/Ubuntu) | `ibus-viskey_<phiên bản>_all.deb` |
| Windows x64 | `VisKey-<phiên bản>-Windows-x64-portable.zip`, `VisKey-<phiên bản>-Windows-Setup.exe` |
| Windows ARM64 (thử nghiệm) | `VisKey-<phiên bản>-Windows-arm64-portable.zip` |

### 5.1. macOS
**Cài bằng Homebrew** (tap riêng [`1vision-work/homebrew-tap`](https://github.com/1vision-work/homebrew-tap), lấy đúng file `.dmg` của bản phát hành mới nhất):
```bash
brew install --cask 1vision-work/tap/viskey@beta
```
Cần ghi đủ tên `1vision-work/tap/...`: Homebrew 7 chỉ nạp cask từ tap ngoài khi tap đó được tin cậy, và lệnh trên tự làm việc này. Sau khi cài, cấp quyền Accessibility như bước 3 bên dưới. VisKey tự cập nhật (Sparkle), nên `brew upgrade` không đụng tới nó; gỡ hẳn kèm cài đặt: `brew uninstall --cask --zap viskey@beta`. Khi có bản ổn định (1.1.0) sẽ có thêm cask `viskey`. Chi tiết: [`docs/PACKAGING.md`](docs/PACKAGING.md).

**Hoặc cài thủ công:**
1. Mở `VisKey-<phiên bản>-macOS.dmg` rồi kéo **VisKey.app** vào **Applications**.
2. Ứng dụng chỉ được ký ad-hoc. Lần đầu, bấm chuột phải vào VisKey.app → **Open**, hoặc chạy:
   ```bash
   xattr -cr /Applications/VisKey.app
   open /Applications/VisKey.app
   ```
3. Cấp quyền **System Settings → Privacy & Security → Accessibility → VisKey** (cửa sổ hướng dẫn sẽ tự nhận ra khi quyền đã được cấp). Nếu cài bản mới đè lên bản cũ mà bộ gõ không nhận phím dù công tắc vẫn bật, hãy làm mới quyền:
   ```bash
   tccutil reset Accessibility org.viskey.inputmethod
   open /Applications/VisKey.app
   ```
4. Nên tắt **System Settings → Keyboard → Text Input → Edit… → Correct spelling automatically** (và *Capitalize words automatically*). Khi bật, macOS tự "sửa" chữ tiếng Việt đã gõ đúng bằng từ điển tiếng Việt của nó, ví dụ `đi` → `dì`, `đái` → `đại`, `lum` → `lùm`. Lỗi này do macOS, không phải VisKey. VisKey chỉ báo khi các tuỳ chọn này đang bật, không tự đổi.

### 5.2. Linux (Debian, Ubuntu, Mint, Pop!_OS…)
```bash
sudo apt install ./ibus-viskey_*_all.deb
ibus restart
```
Gói cần `python3`, `ibus`, `python3-gi`, `gir1.2-ibus-1.0` và `gir1.2-adw-1` (để có giao diện GTK4/libadwaita) hoặc `python3-tk` (giao diện dự phòng). Sau đó thêm bộ gõ ở **Settings → Keyboard → Input Sources → Add (+) → Vietnamese → VisKey (Tiếng Việt)** (hoặc dùng `ibus-setup`), hoặc chạy `ibus engine viskey`. Mở Bảng điều khiển bằng `viskey-settings` hoặc mục **VisKey** trong menu ứng dụng.

Nếu dùng môi trường tối giản (i3, Sway, Hyprland…), hãy đặt các biến sau trong `~/.profile`:
```bash
export GTK_IM_MODULE=ibus
export QT_IM_MODULE=ibus
export XMODIFIERS=@im=ibus
```

### 5.3. Windows
* **Portable:** giải nén `VisKey-*-Windows-*-portable.zip` vào một thư mục bất kỳ rồi chạy `VisKey.exe`. Chỉ có một file exe, không cần cài đặt.
* **Bộ cài:** chạy `VisKey-*-Windows-Setup.exe`. Chỉ có bản x64, cài cho người dùng hiện tại, không cần quyền admin.
* File chưa được ký số (xem [`CODE_SIGNING_POLICY.md`](CODE_SIGNING_POLICY.md)). Nếu SmartScreen cảnh báo, bấm **More info → Run anyway**.
* Để cập nhật, thoát VisKey rồi thay `VisKey.exe` bằng bản mới; cài đặt được giữ nguyên. Cách gỡ bỏ có trong `README-Windows.txt` (đi kèm file zip).

## 6. Build từ mã nguồn

Chi tiết xem thêm [`VISKEY_BUILD_GUIDE.md`](VISKEY_BUILD_GUIDE.md). Số phiên bản của bản phát hành lấy từ tag git: tag `v1.1.0-beta.5` cho ra `VisKey-1.1.0-beta.5-macOS.dmg`, `ibus-viskey_1.1.0~beta.5_all.deb` (dạng phiên bản của Debian), `VisKey-1.1.0-beta.5-Windows-x64-portable.zip` và `VisKey-1.1.0-beta.5-Windows-Setup.exe`, và ứng dụng hiển thị `1.1.0-beta.5`. `scripts/viskey_version.sh` tính số này (biến môi trường `VISKEY_VERSION`, rồi tag `v*` đang build, rồi tag `v*` trỏ đúng vào `HEAD`). Bản build không có tag dùng phiên bản mặc định ở `project(VisKey VERSION …)` trong `CMakeLists.txt`, `macos/Info.plist` và `linux/ibus/viskey_version.py`.

### 6.1. macOS (cần Xcode Command Line Tools: `xcode-select --install`)
```bash
xattr -cr .                              # nếu mã nguồn được tải bằng trình duyệt
bash scripts/build_macos_installer.sh    # hoặc nhấp đúp Install_macOS.command
```
Script sẽ:
1. Kiểm tra `clang++`.
2. Chạy `tests/test_cpp_engine.cpp` (109 bài test) và `tests/test_update_policy.cpp`.
3. Build `build_macos/VisKey.app` dạng Universal (arm64 + x86_64); nếu không được thì build cho kiến trúc của máy. Sau đó ký ad-hoc (`codesign --force --deep --sign -`).
4. Tạo `VisKey-<phiên bản>-macOS.dmg` ở thư mục gốc, rồi hỏi có cài vào `/Applications` và mở luôn không (mặc định là có).

Nếu dùng CMake: `cmake -S . -B build && cmake --build build -j && ctest --test-dir build` (cho ra `build/VisKey.app`).

### 6.2. Linux
```bash
bash scripts/build_linux_deb.sh          # tạo ibus-viskey_<phiên bản>_all.deb ở thư mục gốc
bash scripts/install_linux.sh            # cài đặt (xem bên dưới)
```
`install_linux.sh` chạy tự kiểm tra của `core/viskey_engine.py`, rồi:
* **Debian/Ubuntu:** build file `.deb` nếu chưa có, cài các gói phụ thuộc rồi chạy `dpkg -i`.
* **Bản phân phối khác:** chép file vào `/usr/share/viskey`, `/usr/libexec/ibus-engine-viskey` và `/usr/share/ibus/component`. Cần cài trước các gói phụ thuộc, ví dụ:
  ```bash
  # Fedora: sudo dnf install -y ibus python3-gobject python3-tkinter
  # Arch  : sudo pacman -S --needed ibus python-gobject tk
  ```
  Cách này không tạo lệnh `viskey-settings` hay mục trong menu ứng dụng. Hãy mở Bảng điều khiển bằng `python3 /usr/share/viskey/ibus/viskey_settings.py`.

Script kết thúc bằng `ibus restart`.

### 6.3. Windows (Visual Studio + CMake)
```bat
cmake -S . -B build -A x64 -DVISKEY_VERSION=1.1.0-beta.5   # bỏ -DVISKEY_VERSION để dùng phiên bản mặc định
cmake --build build --config Release --parallel
ctest --test-dir build -C Release --output-on-failure
```
Kết quả là `build\Release\VisKey.exe`: một file exe, không cần DLL runtime đi kèm. Dùng `-A ARM64` để build cho ARM64. Có thể tạo bộ cài (tùy chọn) bằng Inno Setup 6:
```bat
iscc /DAppVersion=1.1.0-beta.5 /DSourceExe=build\Release\VisKey.exe /DRepoRoot=. /Odist windows\installer\VisKey.iss
```

> **Lưu ý:** `Build_Windows.bat` hiện chỉ biên dịch `windows\VisKeyWin.cpp`, thiếu các file `windows\ui\*.cpp` và `VisKey.rc`, nên không build được bản hiện tại. Hãy dùng CMake như trên. `Run_VisKey_Windows.bat` chạy `VisKey.exe` ở thư mục gốc nếu có; nếu không có, nó chạy `windows\VisKey_Windows_Portable.pyw` bằng Python, và nếu cũng không có Python thì gọi `Build_Windows.bat`.
>
> `VisKey_Windows_Portable.pyw` là bản rút gọn, không cần biên dịch (cửa sổ Tkinter, `Ctrl + Space` / `Alt + Z` cố định). Bản này không có biểu tượng khay, không ghi nhớ theo ứng dụng, không kiểm tra cập nhật, và **không lưu cấu hình** khi thoát.

## 7. Kiểm thử & Gõ thử trên Terminal

```bash
# Bộ lõi (330 bài test mỗi bản, gồm cả các cấu hình không mặc định):
python3 tests/test_python_engine.py
g++ -std=c++17 -O2 -Wall -Wextra tests/test_cpp_engine.cpp -o test_cpp_engine && ./test_cpp_engine

# 11.683 kịch bản gõ Telex/VNI (tests/data/typing_regression.tsv), chạy trên nhiều cấu hình:
# mặc định, tắt tự khôi phục tiếng Anh (+norestore), chính tả kiểu mới (+modern), cả hai, Quick Telex:
python3 tests/gen_typing_regression.py --check
python3 tests/test_typing_regression.py

# Logic cấu hình & kiểm tra cập nhật trên Linux, design tokens:
python3 tests/test_linux_settings.py
python3 tests/test_linux_update_check.py
python3 tests/test_design_tokens.py

# Toàn bộ test C++ qua CMake (bộ lõi, kịch bản gõ, chính sách cập nhật macOS & Windows):
cmake -S . -B build && cmake --build build -j && ctest --test-dir build --output-on-failure

# Gõ thử tương tác (":vni" / ":telex", ":restore on|off", ":modern on|off", "q" để thoát).
# Cờ: --vni --no-restore --modern --quick-telex --no-macros --owner (= --no-restore --modern) --batch
g++ -std=c++17 -O2 core/viskey_cli.cpp -o viskey_cli && ./viskey_cli
printf 'toools\nnayfl uoon\n' | ./viskey_cli --no-restore --modern --batch
```

CI (`.github/workflows/`) chạy các bài test này trên Linux, macOS và Windows. CI cũng build và kiểm tra file `.deb`, `.dmg` và `VisKey.exe`, và chụp ảnh giao diện bằng `--ui-snapshot`.

## 8. Credits / Ghi công

1. **Ý tưởng & thiết kế sản phẩm:** Ngô Tiến Đạt (datntpro)
2. **Phát triển:** AI Gemini 4
3. **Thiết kế UI:** Claude Design
4. **Build:** Grok Bot
5. **Sản phẩm của** 1VISION / Ngô Tiến Đạt

**Bản quyền:** Copyright (c) 2026, Ngô Tiến Đạt (1VISION). Phát hành theo BSD-3-Clause; tên và logo VisKey là nhãn hiệu (xem [`TRADEMARKS.md`](TRADEMARKS.md)).
