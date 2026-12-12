# Hướng Dẫn Chi Tiết Build, Đóng Gói & Cài Đặt Ứng Dụng VisKey (macOS, Linux & Windows)

Tài liệu này hướng dẫn từng bước quy trình kiểm thử, biên dịch mã nguồn, đóng gói bộ cài đặt hoàn chỉnh (`.app`, `.dmg`, `.pkg` trên **macOS** và `.deb`, bộ cài đa bản phân phối trên **Linux**), ký mã ứng dụng và cấu hình tự khởi động cho bộ gõ tiếng Việt **VisKey**.

## 1. Cấu trúc gói mã nguồn `VisKey-macOS-Linux.zip`

Khi giải nén `VisKey-macOS-Linux.zip`, bạn sẽ có đầy đủ các thành phần của một ứng dụng hoàn chỉnh:

| Đường dẫn file | Vai trò trong bản Build |
| :--- | :--- |
| `core/viskey_engine.hpp` | Bộ lõi xử lý tiếng Việt viết bằng C++17 Header-only (UTF-8/UTF-32), dùng chung cho ứng dụng macOS và CLI. |
| `core/viskey_engine.py` | Bộ lõi xử lý tiếng Việt viết bằng Python 3, dùng cho IBus Engine trên Linux. |
| `core/viskey_cli.cpp` | Ứng dụng giả lập gõ tiếng Việt tương tác trên Terminal để kiểm thử nhanh không cần cài vào hệ thống. |
| `macos/VisKeyApp.mm` | Mã nguồn ứng dụng macOS hoàn chỉnh (Objective-C++): Menu Bar `NSStatusItem`, cửa sổ Cài đặt & Quản lý Gõ tắt (`NSWindow`), bộ bắt phím `CGEventTap`, lưu trữ `NSUserDefaults` và tự khởi động `LaunchAgents`. |
| `macos/Info.plist` | Khai báo metadata của gói ứng dụng `VisKey.app` (Bundle ID: `org.viskey.inputmethod`, `LSUIElement`). |
| `windows/VisKeyWin.cpp` | Mã nguồn ứng dụng Windows gốc (Win32 C++17): Khay hệ thống `Shell_NotifyIconW`, cửa sổ cấu hình Win32, hook `WH_KEYBOARD_LL`, `SendInput` nguyên tử và lưu trữ Registry. |
| `windows/VisKey_Windows_Portable.pyw` | Bản chạy ngay không cần biên dịch cho Windows (dùng Win32 `ctypes` + giao diện `Tkinter`). |
| `Build_Windows.bat` & `Run_VisKey_Windows.bat` | Script 1-click trên Windows để biên dịch ra `VisKey.exe` hoặc chạy trực tiếp bản Portable. |
| `linux/ibus/ibus_viskey.py` | Daemon bộ gõ IBus cho Linux (hỗ trợ X11 & Wayland, chế độ Không gạch chân và tự động đọc cấu hình thời gian thực). |
| `linux/ibus/viskey_settings.py` | Ứng dụng Giao diện Bảng điều khiển & Quản lý Gõ tắt (GUI) trên Linux (`viskey-settings`), lưu cấu hình vào `~/.config/viskey/config.json`. |
| `linux/ibus/viskey.xml` | File đăng ký thành phần bộ gõ với hệ thống IBus (`/usr/share/ibus/component/viskey.xml`). |
| `tests/test_cpp_engine.cpp` | Bộ 109 bài kiểm thử tự động (Unit Tests) cho nhân C++17. |
| `tests/test_python_engine.py` | Bộ 109 bài kiểm thử tự động (Unit Tests) cho nhân Python. |
| `CMakeLists.txt` | File cấu hình hệ thống build CMake đa nền tảng (macOS & Linux). |
| `Install_macOS.command` | File chạy tự động bằng cú nhấp đúp chuột trên macOS để test, build `VisKey.app` và tạo bộ cài `.dmg`. |
| `scripts/build_macos_installer.sh` | Script build chuyên sâu cho macOS: biên dịch Universal Binary (`arm64` + `x86_64`), ký `codesign`, đóng gói `.dmg`. |
| `scripts/release_macos_signed.sh` | Ký Developer ID + hardened runtime, notarize và staple bản phát hành macOS (`.dmg` + `.zip`), ký `.zip` cho Sparkle và tạo `appcast.xml`, chạy trên máy người ký (mục 3.5, 3.6). |
| `scripts/release_notes.sh` | In ghi chú release (VI+EN: macOS đã ký + notarize + Sparkle, Windows chưa ký, Linux) cho một tag; CI và `publish.sh` dùng chung, ai tạo release trước thì ghi (mục 3.6). |
| `scripts/release_create.sh` | Tạo release GitHub của một tag nếu chưa có (tiêu đề, ghi chú, cờ pre-release như `publish.sh`), dùng trong job release của `ci.yml` và `windows.yml`; release đã có thì giữ nguyên (mục 3.6). |
| `scripts/fetch_sparkle.sh` | Tải Sparkle 2 (ghim phiên bản + SHA-256) cho cập nhật tự động trên macOS (mục 3.6); giấy phép của Sparkle nằm trong `THIRD_PARTY_NOTICES.md` và được đóng kèm app. |
| `scripts/build_linux_deb.sh` | Script đóng gói bộ cài chuẩn Debian/Ubuntu (`ibus-viskey_<phiên bản>_all.deb`). |
| `scripts/linux_install_tree.sh` | Danh sách file cài đặt Linux (đường dẫn, quyền, phiên bản in vào file), dùng chung cho `.deb` của release và gói PPA (`debian/rules`). |
| `debian/`, `scripts/build_debian_source.sh` | Gói nguồn Debian cho Launchpad PPA (Ubuntu 22.04/24.04/26.04): `debuild -S` cho từng bản Ubuntu; cách ký và tải lên trong `docs/PACKAGING.md`. |
| `packaging/aur/` | `PKGBUILD` + `.SRCINFO` của gói AUR `ibus-viskey` (Arch Linux), build từ tarball mã nguồn của release; `update.sh <tag>` để đổi phiên bản. |
| `scripts/install_linux.sh` | Script cài đặt tự động trên mọi bản phân phối Linux (Ubuntu/Debian/Mint, Fedora, Arch). |
| `ibus-viskey_<phiên bản>_all.deb` | File cài đặt `.deb` đã được đóng gói sẵn cho họ Debian/Ubuntu. |

## 2. Bước kiểm thử trước khi Build (Chạy trên cả macOS & Linux)

Trước khi đóng gói bộ cài, bạn có thể xác minh 100% logic xử lý tiếng Việt và tự động khôi phục từ tiếng Anh ngay trong Terminal:

```bash
unzip VisKey-macOS-Linux.zip
cd VisKey

# 1. Chạy bộ 109 kịch bản kiểm thử tự động trên nhân Python:
python3 tests/test_python_engine.py

# 2. Biên dịch và chạy bộ 330 kịch bản kiểm thử tự động trên nhân C++17 (gồm cả các cấu hình không mặc định):
g++ -std=c++17 -O2 -Wall -Wextra tests/test_cpp_engine.cpp -o test_cpp_engine
./test_cpp_engine

# 3. Chạy thử bộ gõ tương tác ngay trong cửa sổ Terminal:
g++ -std=c++17 -O2 core/viskey_cli.cpp -o viskey_cli
./viskey_cli   # cờ: --vni --no-restore --modern --quick-telex --no-macros --owner --batch
```

## 3. Hướng dẫn Build và Đóng gói Hoàn chỉnh trên macOS

### 3.1. Chuẩn bị công cụ trên macOS
Ứng dụng macOS sử dụng các framework gốc của Apple (`Cocoa`, `ApplicationServices`, `Carbon`) nên không cần cài thêm bất kỳ thư viện bên thứ ba nào ngoài bộ biên dịch chuẩn **Xcode Command Line Tools**:

```bash
xcode-select --install
```

### 3.2. Cách 1: Build tự động ra `VisKey.app` và `VisKey-<phiên bản>-macOS.dmg` (Khuyên dùng)
Bạn có thể nhấp đúp chuột trực tiếp vào file **`Install_macOS.command`** trong Finder, hoặc mở Terminal tại thư mục `VisKey` và chạy:

```bash
bash scripts/build_macos_installer.sh
```

Script này thực hiện tự động 4 công đoạn:
1. Biên dịch và chạy toàn bộ 109 bài Unit Test C++17 để đảm bảo không có lỗi.
2. Biên dịch `macos/VisKeyApp.mm` cùng `core/viskey_engine.hpp` thành gói ứng dụng hoàn chỉnh tại `build_macos/VisKey.app` dưới dạng **Universal Binary** (chạy gốc trên cả chip Apple Silicon M1/M2/M3/M4 và chip Intel `x86_64`).
3. Thực hiện ký số cục bộ (`codesign --force --deep --sign - build_macos/VisKey.app`) để macOS Gatekeeper và hệ thống quyền Accessibility nhận diện chữ ký ổn định.
4. Tạo bộ cài ảnh đĩa **`VisKey-<phiên bản>-macOS.dmg`** (có sẵn shortcut kéo-thả vào thư mục `/Applications`) và hỏi bạn có muốn cài đặt tự động vào `/Applications/VisKey.app` ngay lập tức hay không.

### 3.3. Cách 2: Build thủ công từng bước hoặc dùng CMake / tạo bộ cài `.pkg`
Nếu bạn muốn tự kiểm soát từng lệnh biên dịch hoặc tích hợp vào CI/CD (GitHub Actions):

```bash
# Cách A: Biên dịch trực tiếp bằng clang++ tạo Universal App Bundle
mkdir -p VisKey.app/Contents/MacOS VisKey.app/Contents/Resources
cp macos/Info.plist VisKey.app/Contents/Info.plist

clang++ -std=c++17 -O2 -fobjc-arc -arch arm64 -arch x86_64 \
    macos/VisKeyApp.mm \
    -framework Cocoa -framework ApplicationServices -framework Carbon \
    -o VisKey.app/Contents/MacOS/VisKey

# Ký ad-hoc cho ứng dụng
codesign --force --deep --sign - VisKey.app

# Cách B: Biên dịch bằng CMake
mkdir -p build && cd build
cmake ..
make -j4

# Tùy chọn: Đóng gói thành file cài đặt .pkg chuẩn của macOS
pkgbuild --install-location /Applications \
         --component VisKey.app \
         VisKey-1.0.0-macOS.pkg
```

### 3.4. Cấp quyền Accessibility và Sử dụng trên macOS
Vì VisKey sử dụng cơ chế `CGEventTap` cấp thấp để triệt tiêu lỗi gạch chân (Preedit Underline) và sửa lỗi mất chữ trên Spotlight/Chrome, macOS yêu cầu bạn cấp quyền **Accessibility (Trợ năng)** ở lần chạy đầu tiên:

1. Mở ứng dụng từ `/Applications/VisKey.app` (hoặc qua Spotlight).
2. Khi hộp thoại xin quyền xuất hiện, vào **System Settings (Cài đặt hệ thống) -> Privacy & Security (Quyền riêng tư & Bảo mật) -> Accessibility (Trợ năng)** và gạt bật công tắc cho **VisKey**.
3. **Lưu ý khi bạn tự biên dịch lại nhiều lần:** Nếu bạn sửa code và build đè `VisKey.app` mới vào `/Applications`, macOS có thể lưu chữ ký (hash) của bản build cũ trong cơ sở dữ liệu TCC khiến bộ gõ không bắt được phím dù công tắc vẫn đang bật. Khi đó chỉ cần chạy lệnh sau trong Terminal để làm mới quyền rồi bật lại:
   ```bash
   tccutil reset Accessibility org.viskey.inputmethod
   open /Applications/VisKey.app
   ```
4. Nhấp vào biểu tượng **`🇻🇳 VI`** trên thanh Menu Bar góc phải màn hình:
   * Nhấn **`Ctrl + Space`** hoặc **`Cmd + Shift + V`** để bật/tắt nhanh chế độ gõ Tiếng Việt (`VI` / `EN`).
   * Chọn **"Bảng điều khiển VisKey..."** (hoặc nhấn `Cmd + ,`) để mở cửa sổ giao diện cài đặt đầy đủ (chọn kiểu gõ Telex/VNI, bật/tắt sửa lỗi Spotlight, thêm/xóa từ Gõ tắt Macro và bật **Tự khởi động VisKey cùng hệ điều hành macOS**).

### 3.5. Bản phát hành macOS: ký Developer ID, notarize và staple
Bản build ở mục 3.2 chỉ được ký ad-hoc, nên khi tải từ Internet về, Gatekeeper sẽ chặn. Bản phát hành chính thức được ký bằng chứng chỉ **Developer ID Application**, bật **hardened runtime**, gửi Apple **notarize** rồi **staple** vé notarize vào cả `VisKey.app` và file `.dmg`. Việc này chỉ chạy **trên máy Mac của người ký**: chứng chỉ và thông tin đăng nhập notarize nằm trong login keychain, không bao giờ nằm trong repo hay CI (CI vẫn chỉ build/test bản ad-hoc).

**Chuẩn bị một lần trên máy người ký:**
1. Nhập chứng chỉ *Developer ID Application* kèm khóa riêng (`.p12`) vào login keychain. Kiểm tra bằng `security find-identity -v -p codesigning`. Nếu báo `0 valid identities` dù đã có chứng chỉ, hãy cài chứng chỉ trung gian `DeveloperIDG2CA.cer` từ <https://www.apple.com/certificateauthority/>.
2. Tạo profile notarize trong keychain (mật khẩu/khóa API chỉ lưu trong keychain):
   ```bash
   xcrun notarytool store-credentials "<tên-profile>" --apple-id <apple-id> --team-id <TEAM_ID>
   ```
3. Tên identity, Team ID, Bundle ID và tên profile nằm trong `macos/release.env` (không chứa bí mật). Có thể ghi đè bằng biến môi trường `VISKEY_SIGN_IDENTITY`, `VISKEY_TEAM_ID`, `VISKEY_NOTARY_PROFILE`.

**Tạo bản phát hành** (từ một commit sạch, thường là tag `v<phiên bản>`; phiên bản lấy theo `scripts/viskey_version.sh`, hoặc đặt `VISKEY_VERSION=1.2.0`):
```bash
git checkout v1.2.0
./scripts/release_macos_signed.sh            # mặc định ra dist/macos-signed/<phiên bản>/
./scripts/release_macos_signed.sh --out ~/VisKey-release
```
Script sẽ từ chối chạy nếu không tìm thấy identity hoặc profile notarize (và in hướng dẫn), rồi:
1. Chạy unit test và build `VisKey.app` Universal (`scripts/build_macos_installer.sh --app-only`).
2. Ký từ trong ra ngoài (mọi Mach-O/bundle lồng bên trong trước, rồi tới app; không dùng `--deep` để ký) với `--options runtime --timestamp` và `macos/VisKey.entitlements`.
3. Nén app bằng `ditto -c -k --keepParent`, `notarytool submit --wait`, `stapler staple` app.
4. Tạo `.dmg` (app + lối tắt `/Applications`), ký `.dmg`, notarize và staple `.dmg`.
5. Kiểm tra: `codesign --verify --deep --strict`, hardened runtime, Team ID, entitlements rỗng, `spctl --assess` cho app và `.dmg` phải ra `source=Notarized Developer ID`, `stapler validate`.

Kết quả: `VisKey-<phiên bản>-macOS.dmg`, `VisKey-<phiên bản>-macOS.zip` (app đã staple), `SHA256SUMS.txt`, `notarization.txt` (mã submission của Apple) và `verification.txt`. Script **không** tải gì lên GitHub: kiểm tra `.dmg` trên một máy Mac sạch rồi mới tự tạo release.

**Về entitlements:** VisKey không cần entitlement nào. `CGEventTap` và Accessibility (`AXUIElement`) được cấp qua TCC khi người dùng bật VisKey trong *Privacy & Security → Accessibility*, không phải qua entitlement. App không gửi Apple Events, không nạp mã chưa ký, không dùng JIT. Nếu sau này cần thêm (ví dụ `com.apple.security.automation.apple-events`), phải thêm cả chuỗi mô tả tương ứng trong `Info.plist` (`NSAppleEventsUsageDescription`) và giải thích trong PR. Script sẽ báo lỗi nếu entitlements của app không còn rỗng, để việc thêm là có chủ ý.

**Lưu ý:** bản ký Developer ID có chữ ký khác bản ad-hoc, nên người dùng đang dùng bản ad-hoc có thể phải bật lại quyền Accessibility một lần (`tccutil reset Accessibility org.viskey.inputmethod`).

### 3.6. Phát hành bản cập nhật tự động (Sparkle 2)

Trên macOS 12 trở lên, VisKey tự cập nhật bằng [Sparkle 2](https://sparkle-project.org): người dùng bấm **Kiểm tra cập nhật…** (menu VisKey, menu chuột phải ở biểu tượng thanh menu, trang *Giới thiệu*) hoặc dòng "Có bản mới" trong popover, rồi **Install Update** → Sparkle tải `.zip`, kiểm tra chữ ký EdDSA và chữ ký Apple, thay `VisKey.app` và khởi động lại. Kiểm tra tự động tối đa 1 lần/24 giờ, bật/tắt bằng công tắc *Tự động kiểm tra cập nhật*; khi tìm thấy bản mới ở chế độ nền, VisKey chỉ báo nhẹ (chấm ở thanh bên + dòng trong popover), không bật cửa sổ đè lên việc đang gõ. Nếu Sparkle không nạp được (macOS 11, hoặc bản build không có Sparkle) app quay về cách cũ (`VKUpdate.mm`: đọc danh sách release trên GitHub và mở trang tải về).

**Thành phần:**

| | |
| :--- | :--- |
| `scripts/fetch_sparkle.sh` | Tải Sparkle **2.10.1** (ghim phiên bản + SHA-256) vào `.deps/` (không commit). `build_macos_installer.sh` nhúng `Sparkle.framework` vào `Contents/Frameworks` (bỏ XPC services vì app không sandbox, theo tài liệu Sparkle). App nạp framework lúc chạy (`NSBundle`), không link trực tiếp. `VISKEY_NO_SPARKLE=1` để build không có Sparkle. |
| `macos/Info.plist` | `SUFeedURL`, `SUPublicEDKey` (khóa **công khai**), `SUEnableAutomaticChecks`, `SUScheduledCheckInterval` = 86400, `SUVerifyUpdateBeforeExtraction`, `SURequireSignedFeed` (appcast phải có chữ ký EdDSA). |
| `CFBundleVersion` | Số build nguyên tăng dần (`scripts/viskey_version.sh --build` = số commit, hoặc `VISKEY_BUILD_NUMBER`). Sparkle so sánh **số này**, không so sánh `1.1.0-beta.6` (bộ so sánh của Sparkle bỏ qua hậu tố pre-release). Phiên bản hiển thị vẫn là `CFBundleShortVersionString`. |
| Appcast | `appcast.xml` trên nhánh **`appcast`** (nhánh mồ côi, chỉ chứa file này), phục vụ qua `https://raw.githubusercontent.com/1vision-work/VisKey/appcast/appcast.xml`. Bản thân file được ký EdDSA (chữ ký nằm trong comment `sparkle-signatures` ở cuối file): sửa tay là hỏng chữ ký, app sẽ từ chối feed. Nhánh được bảo vệ bằng ruleset **`protect-appcast`** (id 28679117): không xóa, không force-push, chỉ admin repo (chủ repo) được cập nhật. |
| Kênh beta | Bản có dấu `-` (vd. `1.1.0-beta.6`) được ghi `<sparkle:channel>beta</sparkle:channel>`. Bản đang chạy là pre-release thì nhận cả kênh beta; bản ổn định chỉ nhận bản ổn định (trừ khi `defaults write org.viskey.inputmethod VKUpdateBetaChannel -bool YES`). |

**Vì sao appcast nằm ở nhánh `appcast` mà không dùng `releases/latest/download/appcast.xml`:** URL "latest" của GitHub bỏ qua pre-release (hiện mọi bản VisKey đều là pre-release, nên URL đó trả 404), và mỗi release lại phải mang một bản appcast đầy đủ. Một file trên nhánh riêng có URL cố định, giữ được nhiều bản và cả kênh beta trong cùng một feed, cập nhật bằng một lệnh `gh api`, không cần bật GitHub Pages. Nhánh này không có code nên không ảnh hưởng `master`. (raw.githubusercontent.com cache khoảng 5 phút.)

**Khóa EdDSA (một lần, trên máy người ký):**
```bash
bash scripts/fetch_sparkle.sh                      # in ra .deps/sparkle-2.10.1
.deps/sparkle-2.10.1/bin/generate_keys -p          # in khóa công khai nếu đã có
```
Khóa riêng nằm trong **login keychain** (mục "Private key for signing Sparkle updates"), **không bao giờ** được commit, in ra hay gửi lên CI. Khóa công khai trong `macos/Info.plist` phải khớp với `generate_keys -p` (script phát hành kiểm tra điều này). Hãy sao lưu khóa riêng ở nơi an toàn (ví dụ trình quản lý mật khẩu, bằng `generate_keys -x <file>` rồi xóa file): **mất khóa này thì các bản đã cài không nhận được cập nhật nữa** (phải phát hành bản mới có khóa mới bằng tay).

**Nhánh `appcast`:** đã được tạo với một feed rỗng (có `<channel>`, chưa có `<item>`) và **chưa ký**. App có `SURequireSignedFeed` sẽ từ chối feed đó một cách êm: lần kiểm tra nền chỉ ghi log, bấm *Kiểm tra cập nhật…* thì Sparkle báo lỗi và trang *Giới thiệu* hiện "Không kiểm tra được cập nhật" (đã kiểm chứng bằng `tests/test_sparkle_feed.sh`). Lần phát hành đầu tiên thay nó bằng feed đã ký. Nếu cần tạo lại nhánh:
```bash
git switch --orphan appcast
git rm -rf --quiet . && git clean -fdq
cp dist/macos-signed/<phiên bản>/appcast.xml .      # file đã ký do script tạo, không sửa tay
git add appcast.xml && git commit -m "appcast: VisKey <phiên bản>"
git push origin appcast && git switch master
```

**Mỗi lần phát hành:** chạy `./scripts/release_macos_signed.sh` như mục 3.5 (clone đầy đủ, không shallow). Ngoài `.dmg`/`.zip`, script còn:
1. Kiểm tra `Sparkle.framework` (Autoupdate, Updater.app, framework) được ký Developer ID, hardened runtime, timestamp, không entitlements; không có XPC services.
2. Ký `VisKey-<phiên bản>-macOS.zip` bằng `sign_update` (khóa trong keychain), tự kiểm tra lại chữ ký.
3. Tải appcast đang phát hành (hoặc `--appcast FILE`; chữ ký cũ trong file bị bỏ), thêm/thay mục của phiên bản này (`sparkle:version` = số build, `shortVersionString`, `minimumSystemVersion`, `fullReleaseNotesLink` = trang release, `channel` beta nếu là pre-release, ghi chú Markdown từ `--notes FILE` nếu có) và ghi `appcast.xml`. Script từ chối nếu số build không lớn hơn mọi bản đã có trong feed.
4. Ký **chính file `appcast.xml`** bằng `sign_update` (chữ ký nhúng vào file) và kiểm tra lại (`sign_update --verify`).
5. **Không tải gì lên**: ghi `release-notes.md` (ghi chú release VI+EN, từ `scripts/release_notes.sh`) và `publish.sh` (script bash, in ra màn hình) để chủ repo xem lại rồi chạy `bash publish.sh`: tải `.dmg` + `.zip` lên release của tag (tạo release với `release-notes.md` nếu chưa có), kiểm tra SHA-256 của `.zip` đã tải lên (sai thì dừng, không đẩy appcast), rồi cập nhật `appcast.xml` trên nhánh `appcast` qua `gh api -X PUT .../contents/appcast.xml`. Chạy bằng `bash`, không phải `zsh`. `publish.sh` **không bao giờ ghi đè** file đã có trên release: file trùng tên mà cùng SHA-256 thì bỏ qua (chạy lại được), khác SHA-256 thì dừng.

Thứ tự quan trọng: `.zip` phải có trên release **trước** khi đẩy appcast trỏ tới nó, và cả `.zip` lẫn `appcast.xml` phải giữ nguyên từng byte (chữ ký EdDSA tính trên đúng các file đó).

**Ai tải file nào lên release (thứ tự nào cũng an toàn):**

| Nguồn | File trên release | Ghi chú |
|---|---|---|
| `publish.sh` (máy người ký) | `VisKey-<phiên bản>-macOS.dmg`, `VisKey-<phiên bản>-macOS.zip` | **Nguồn duy nhất** của file macOS: đã ký Developer ID + notarize; `.zip` là gói Sparkle mà appcast ký. |
| `ci.yml`, job *Release (Linux files)* | `ibus-viskey_<phiên bản deb>_all.deb` | Chỉ tải artifact `viskey-linux-deb`; `.dmg` chưa ký của CI chỉ là artifact của workflow, không bao giờ lên release. |
| `windows.yml`, job *Release (Windows files)* | `VisKey-<phiên bản>-Windows-*` | Chưa ký (SignPath đang chờ duyệt). |

Cả ba dùng `overwrite_files: false` / không `--clobber`, nên không ai ghi đè file của người khác. Ai chạy trước thì tạo release (`scripts/release_create.sh` trong CI, `gh release create` trong `publish.sh`) với cùng tiêu đề `VisKey <phiên bản>`, ghi chú từ `scripts/release_notes.sh` **của tag** (+ danh sách thay đổi tự sinh) và cờ pre-release chỉ khi phiên bản có hậu tố `-` (vd. `-beta.6`; tag ổn định `v1.2.0` thành release thường). Release đã có thì **giữ nguyên tiêu đề, ghi chú và cờ pre-release** (kể cả khi chủ repo đã sửa tay): bước tải file của CI không gửi `name`/`body`/`prerelease`. `tests/test_release_workflow.py` (chạy trong CI) kiểm tra các quy tắc này. Vì vậy có thể:
- **Cách thường dùng:** `git tag vX.Y.Z-beta.N && git push origin vX.Y.Z-beta.N` → đợi CI (Linux + Windows) thêm file → `./scripts/release_macos_signed.sh` (từ tag) → kiểm tra `.dmg` → `bash publish.sh`.
- **Hoặc ngược lại:** đẩy tag, chạy `bash publish.sh` ngay khi có bản ký (trước khi CI xong) → CI tự thêm `.deb` và file Windows vào release đã có.

**Khi hai bên cùng tạo release một lúc** (cả hai cùng thấy "chưa có release"): GitHub chỉ cho một release mỗi tag, nên `gh release create` của bên đến sau thất bại; bên đó kiểm tra lại, thấy release đã có thì chỉ tải file của mình lên và giữ nguyên ghi chú của bên tạo trước (không bên nào ghi đè ghi chú). Tag tạo **trước** khi có thay đổi này (vd. `v1.1.0-beta.6`) vẫn chạy `ci.yml` cũ (tải `.dmg` chưa ký, ghi đè): với các tag đó đừng chạy lại workflow CI của tag.

**Kiểm thử tự động:** `bash tests/test_sparkle_feed.sh` (chạy trong CI macOS) dựng một app thử nhỏ với Sparkle 2.10.1 và khóa tạm (openssl, không đụng keychain), rồi kiểm tra: feed đã ký có bản mới → tìm thấy; feed bị sửa sau khi ký, ký bằng khóa khác, không ký (kể cả feed rỗng) → bị từ chối; feed rỗng đã ký hoặc chỉ có bản cũ → không có cập nhật.

**Quyền Accessibility sau khi cập nhật:** TCC gắn quyền với *designated requirement* của chữ ký (bundle ID + Team ID của Developer ID), không với từng bản build, nên bản cập nhật ký cùng Developer ID **giữ nguyên quyền**, không phải cấp lại. Chỉ khi chuyển từ bản ad-hoc/CI sang bản Developer ID (hoặc đổi Team ID) thì phải cấp lại một lần.

**Thử cập nhật trước khi phát hành (không đăng gì):** build hai bản thử với số build tăng dần, phục vụ appcast + `.zip` bằng HTTP cục bộ trong một máy ảo sạch:
```bash
VISKEY_VERSION=1.1.0-beta.6-test1 VISKEY_BUILD_NUMBER=1001 ./scripts/release_macos_signed.sh --allow-dirty \
    --out /tmp/vk/test1 --appcast /dev/null --download-url-base http://127.0.0.1:8765/
VISKEY_VERSION=1.1.0-beta.6-test2 VISKEY_BUILD_NUMBER=1002 ./scripts/release_macos_signed.sh --allow-dirty \
    --out /tmp/vk/test2 --appcast /tmp/vk/test1/appcast.xml --download-url-base http://127.0.0.1:8765/
# Trong máy ảo: cài test1 vào /Applications, chạy `python3 -m http.server 8765` trong thư mục chứa
# appcast.xml của test2 + VisKey-1.1.0-beta.6-test2-macOS.zip, trỏ feed về đó:
defaults write org.viskey.inputmethod SUFeedURL http://127.0.0.1:8765/appcast.xml
# Mở VisKey → Kiểm tra cập nhật… → Install Update → Install and Relaunch; sau đó:
defaults delete org.viskey.inputmethod SUFeedURL
```

## 4. Hướng dẫn Build và Đóng gói Hoàn chỉnh trên Linux

Trên Linux, ứng dụng hoàn chỉnh của VisKey bao gồm 2 thành phần chạy song song:
1. **Daemon bộ gõ IBus (`ibus-engine-viskey`)**: Tích hợp trực tiếp vào hệ thống nhập liệu của GNOME, KDE Plasma, XFCE, Cinnamon trên cả **X11** và **Wayland**.
2. **Ứng dụng Giao diện Bảng điều khiển (`viskey-settings`)**: Có biểu tượng riêng trong menu ứng dụng của hệ điều hành (`VisKey - Cấu hình Bộ gõ Tiếng Việt`), cho phép chỉnh mọi tùy chọn và quản lý danh sách Gõ tắt (Macro) bằng giao diện đồ họa.

### 4.1. Cách 1: Cài đặt ngay từ gói `ibus-viskey_<phiên bản>_all.deb` (Ubuntu, Debian, Linux Mint, Pop!_OS, Kali)
Trong thư mục giải nén đã có sẵn gói `.deb` hoàn chỉnh. Bạn chỉ cần chạy:

```bash
sudo apt update
sudo apt install -y ibus python3-gi gir1.2-ibus-1.0 python3-tk
sudo dpkg -i ibus-viskey_*_all.deb
ibus restart
```

Nếu bạn sửa mã nguồn Python và muốn **tự đóng gói lại file `.deb` mới**, chỉ cần chạy:

```bash
bash scripts/build_linux_deb.sh
```
File `ibus-viskey_<phiên bản>_all.deb` mới sẽ được xuất ra ngay tại thư mục gốc của dự án.

### 4.2. Cách 2: Cài đặt trên Fedora / RHEL, Arch Linux / Manjaro hoặc openSUSE
Với các bản phân phối không dùng `.deb`, trước tiên hãy cài các gói thư viện hệ thống (`ibus`, `pygobject`, `tkinter`), sau đó chạy script cài đặt tự động `scripts/install_linux.sh`:

```bash
# Trên Fedora / RHEL / CentOS:
sudo dnf install -y ibus python3-gobject python3-tkinter
bash scripts/install_linux.sh

# Trên Arch Linux / Manjaro / EndeavourOS:
sudo pacman -S --needed ibus python-gobject tk
bash scripts/install_linux.sh
```

### 4.3. Kích hoạt bộ gõ và Cấu hình biến môi trường trên Linux
1. **Thêm VisKey vào danh sách bộ gõ:**
   * Trên **GNOME (Ubuntu/Fedora)**: Mở **Settings -> Keyboard -> Input Sources -> Add (+)** -> chọn **Vietnamese (Tiếng Việt)** -> chọn **VisKey (Tiếng Việt)**.
   * Trên **XFCE / Cinnamon / Mate / KDE**: Chạy lệnh `ibus-setup` trong Terminal -> chuyển sang tab **Input Method -> Add -> Vietnamese -> VisKey (Tiếng Việt)**.
   * Hoặc kích hoạt tức thì bằng dòng lệnh:
     ```bash
     ibus engine viskey
     ```
2. **Mở giao diện Bảng điều khiển & Quản lý Gõ tắt (GUI):**
   Tìm ứng dụng **"VisKey - Cấu hình Bộ gõ Tiếng Việt"** trong menu ứng dụng của máy, hoặc gõ lệnh:
   ```bash
   viskey-settings
   ```
   Mọi thay đổi khi nhấn **"Lưu cấu hình & Áp dụng"** sẽ được lưu vào `~/.config/viskey/config.json` và được bộ gõ tự động nạp ngay lập tức khi bạn chuyển về cửa sổ soạn thảo mà không cần khởi động lại máy.
3. **Đảm bảo biến môi trường IBus hoạt động trong mọi ứng dụng (GTK, Qt, Electron, X11, Wayland):**
   Nếu bạn dùng môi trường cửa sổ tối giản (như i3wm, Sway, Hyprland), hãy thêm 3 dòng sau vào `~/.profile` hoặc `~/.bashrc`:
   ```bash
   export GTK_IM_MODULE=ibus
   export QT_IM_MODULE=ibus
   export XMODIFIERS=@im=ibus
   ```


## 5. Hướng dẫn Chạy và Build Hoàn chỉnh trên Windows (Windows 10 & Windows 11)

Phiên bản **VisKey cho Windows** cung cấp **2 lựa chọn linh hoạt**: chạy ngay lập tức không cần cài trình biên dịch C++ (Portable Edition) hoặc biên dịch ra file thực thi gốc **`VisKey.exe`** độc lập (Native Win32 C++17, dung lượng dưới 500 KB, không cần cài `.NET` hay thư viện ngoài).

### 5.1. Cách 1: Chạy trực tiếp bản Portable không cần Build (`Run_VisKey_Windows.bat`)
Nếu máy Windows của bạn đã có sẵn Python 3:
1. Giải nén file `VisKey-macOS-Linux.zip` (hoặc `VisKey-macOS-Linux-Windows.zip`).
2. Nhấp đúp vào **`Run_VisKey_Windows.bat`** (hoặc `windows\VisKey_Windows_Portable.pyw`).
3. Cửa sổ **Bảng Điều Khiển VisKey (Windows 10/11)** sẽ mở lên ngay lập tức và kích hoạt bộ bắt phím `WH_KEYBOARD_LL` toàn hệ thống.

### 5.2. Cách 2: Build ra file thực thi độc lập `VisKey.exe` (`Build_Windows.bat`)
Nếu máy Windows của bạn có **MinGW-w64 (`g++`)** (qua MSYS2 / WinLibs) hoặc **Visual Studio (MSVC `cl.exe`)**:
1. Nhấp đúp vào file **`Build_Windows.bat`** (hoặc chạy trong *Developer Command Prompt for VS* / *PowerShell*).
2. Script sẽ tự động chạy 109 bài Unit Test C++17 và biên dịch `windows\VisKeyWin.cpp` thành file **`VisKey.exe`** ngay tại thư mục gốc:
   ```bat
   :: Biên dịch bằng MinGW-w64 (GCC trên Windows):
   g++ -std=c++17 -O2 -mwindows -municode windows\VisKeyWin.cpp -luser32 -lgdi32 -lshell32 -ladvapi32 -lcomctl32 -o VisKey.exe

   :: Hoặc biên dịch bằng MSVC (Visual Studio):
   cl /std:c++17 /O2 /EHsc /utf-8 /DUNICODE /D_UNICODE windows\VisKeyWin.cpp user32.lib gdi32.lib shell32.lib advapi32.lib comctl32.lib /link /SUBSYSTEM:WINDOWS /OUT:VisKey.exe
   ```
3. Khi chạy `VisKey.exe`, biểu tượng **VisKey** xuất hiện dưới khay hệ thống (System Tray góc dưới bên phải màn hình):
   * Nhấn **`Ctrl + Space`** hoặc **`Alt + Z`** (hoặc click chuột trái vào icon dưới khay hệ thống) để đổi nhanh giữa Tiếng Việt (`VI`) và Tiếng Anh (`EN`).
   * Click đúp (hoặc chuột phải vào icon chọn *"Mở Bảng điều khiển VisKey..."*) để mở cửa sổ cấu hình, thêm/xóa từ Gõ tắt và bật **"Tự khởi động VisKey cùng hệ điều hành Windows"**.
   * Mọi cấu hình được lưu bền vững trong Windows Registry tại `HKEY_CURRENT_USER\Software\VisKey`.
