# MASip — Phần mềm gọi điện SIP Native cho macOS

**MASip** (`com.ma.masip`) là ứng dụng softphone SIP chạy native trên macOS (SwiftUI + AppKit + lõi thoại C `PJSIP`), tối ưu cho tác nghiệp CSKH và tổng đài Cloud Việt Nam:

- **Lõi thoại audio-only gọn nhẹ:** `pjproject 2.15.1` liên kết tĩnh cùng `OpenSSL 3` (TLS/SRTP), `Opus`, và `bcg729` (G.729) — **100% độc lập**, máy người dùng cuối không cần cài Homebrew.
- **Đầy đủ tính năng tổng đài CSKH:** Đa tài khoản SIP, tối đa 8 line song song, Hold/Resume, Mute, chỉnh gain Mic/Loa, Blind Transfer & Attended Transfer (nối máy A↔B có bảo toàn khách nếu thất bại), fallback chuyển máy bằng mã DTMF (`*2` / `##`), Conference nhiều bên, Auto-Answer (hỗ trợ header `Call-Info`/`Alert-Info`), DND (`486 Busy`).
- **Âm thanh & Ghi âm chuẩn macOS:** Tách riêng 3 thiết bị `Microphone`, `Speaker`, `Ring Device`, xử lý hot-plug CoreAudio; ghi âm 2 chiều bật/tắt linh hoạt (`Cmd+Shift+R` hoặc công tắc Auto-Record mặc định TẮT) nén nền `.m4a` AAC 64 kbps bằng `AVFoundation`.
- **Trải nghiệm desktop gọn nhẹ:** Cửa sổ chính `330 × 540 pt` hỗ trợ Always on Top, Menu Bar status dot + missed call badge, popup cuộc gọi đến `NSPanel` không cướp focus, xử lý URL scheme `tel:` / `sip:`, mật khẩu lưu macOS Keychain, lịch sử & danh bạ lưu SQLite cục bộ.

---

## Yêu cầu hệ thống

- **Chạy ứng dụng (`MASip.app` / `MASip-Universal.dmg`):**
  - macOS **13.0 (Ventura)** trở lên.
  - Hỗ trợ cả **Apple Silicon** (`arm64`: M1/M2/M3/M4) và **Intel** (`x86_64`).
- **Môi trường tự build từ mã nguồn:**
  - Xcode 15+ hoặc Xcode Command Line Tools (`xcode-select --install`).
  - Homebrew kèm các gói: `openssl@3`, `opus`, `libbcg729`, `cmake`, `pkg-config`, `autoconf`, `automake`.
  - Python 3 (có sẵn qua Xcode CLT) nếu chạy `scripts/mock_sip_server.py`.

---

## Build nhanh trên MacBook M1 (3 lệnh)

```bash
# 1. Cài các thư viện phụ thuộc qua Homebrew (chỉ làm 1 lần)
brew install openssl@3 opus libbcg729 cmake pkg-config autoconf automake

# 2. Cấp quyền thực thi cho script (chỉ làm 1 lần sau khi clone)
chmod +x scripts/build_pjsip.sh scripts/build_macos.sh

# 3. Biên dịch PJSIP tĩnh + build MASip Release + đóng gói dist/MASip.app và dist/MASip.dmg
./scripts/build_macos.sh --arch arm64
```

Tuỳ chọn hữu ích cho các lần build sau:
- Build lại Swift nhanh mà không cần biên dịch lại PJSIP (tái sử dụng `.build-deps/install/arm64`):
  ```bash
  ./scripts/build_macos.sh --arch arm64 --skip-pjsip
  ```
- Chỉ build `.app` chưa cần nén `.dmg`:
  ```bash
  ./scripts/build_macos.sh --arch arm64 --skip-pjsip --skip-dmg
  ```
- Ký ứng dụng bằng Apple Developer ID (tuỳ chọn nếu có chứng chỉ trả phí):
  ```bash
  APPLE_DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" ./scripts/build_macos.sh --arch arm64
  ```
  Nếu không đặt `APPLE_DEVELOPER_ID`, script tự tạo/dùng chứng chỉ tự ký cục bộ `MASip Local Dev` trong Keychain để giữ ổn định quyền Microphone và Keychain qua các lần build.

---

## Chạy Unit Test (`swift test`)

1. **Chế độ mặc định (Stub C — không cần biên dịch PJSIP, chạy tức thì):**
   ```bash
   swift test
   ```
2. **Chế độ liên kết lõi PJSIP thật (sau khi chạy `./scripts/build_pjsip.sh`):**
   ```bash
   MASIP_USE_REAL_PJSIP=1 MASIP_PJSIP_PREFIX="$PWD/.build-deps/install/$(uname -m)" swift test
   ```

---

## Kiểm thử cục bộ với `scripts/mock_sip_server.py`

Không cần tài khoản nhánh test của công ty, bạn có thể chạy máy chủ SIP giả lập ngay trên máy để kiểm tra luồng `REGISTER`, cuộc gọi đi, cuộc gọi đến và từ chối bận:

```bash
# Chạy mock SIP server ở 127.0.0.1:5060 (UDP)
python3 scripts/mock_sip_server.py --host 127.0.0.1 --port 5060
```

Trong cửa sổ **MASip → Cài đặt → Tài khoản**:
- Tạo tài khoản trỏ về `SIP Server: 127.0.0.1:5060`, `Domain: 127.0.0.1`, `Username: 101`, `Password: test`, `Transport: UDP`.
- Khi trạng thái chuyển **Online**:
  - **Test gọi đi:** Bấm số bất kỳ (ví dụ `102`) → `mock_sip_server.py` tự động trả `100 Trying`, `180 Ringing`, sau `0.4s` trả `200 OK` kèm SDP & bật UDP RTP echo.
  - **Test popup cuộc gọi đến:** Trên terminal đang chạy `mock_sip_server.py`, gõ:
    ```text
    call 0901234567 Khach Hang Test
    ```
    MASip sẽ hiện `IncomingCallPanel` nổi góc trên phải mà không cướp focus bàn phím. Gõ `bye` để mock server ngắt máy.
  - **Test lỗi bận (`486 Busy Here`):**
    ```bash
    python3 scripts/mock_sip_server.py --reject-code 486
    ```

---

## Build Universal Binary (`arm64` + `x86_64`) qua GitHub Actions

Workflow `.github/workflows/build-macos.yml` tự động chạy song song 2 runner:
- `build-arm64` trên `macos-14`
- `build-x86_64` trên `macos-15-intel`
- `package-universal` ghép 2 binary bằng `lipo -create`, đóng gói `MASip.app` kèm `Resources/HUONG_DAN_CAI_DAT.txt` và xuất artifact **`MASip-Universal.dmg`** dùng chung cho cả máy Mac chip M và Intel.

Bạn có thể kích hoạt thủ công trong tab **Actions → Build MASip Universal macOS → Run workflow**, hoặc push lên nhánh `main` / tag `v*`.
Nếu có chứng chỉ Apple Developer, có thể thêm các GitHub Secrets tuỳ chọn: `APPLE_DEVELOPER_ID`, `APPLE_CERT_P12_BASE64`, `APPLE_CERT_PASSWORD`.

---

## Cấu hình tổng đài Cloud Việt Nam

1. Mở **Cài đặt → Tài khoản → Mẫu Cloud VN** để áp sẵn cấu hình tối ưu cho các tổng đài Cloud VN:
   - Tách riêng `SIP Server`, `Domain`, và `Outbound Proxy`.
   - Bật `rport` và `Allow IP Rewrite` (xử lý NAT văn phòng / 4G / VPN).
   - `UDP Keep-Alive`: `20s`, `Register Refresh`: `180s`.
   - Thứ tự codec mặc định: `PCMA/8000` → `PCMU/8000` → `opus/48000` → `G729/8000` → `G722/8000` → `GSM/8000` → `iLBC/8000`.
2. Nếu tổng đài chặn `SIP REFER` khi chuyển máy, đổi mục **Chế độ chuyển máy** của tài khoản sang **Mã DTMF** (ví dụ `*2` hoặc `##`).
3. Để bấm số trực tiếp từ trình duyệt/CRM (`tel:` / `sip:`), mở **FaceTime → Settings → Default for calls** và chọn **MASip**.
