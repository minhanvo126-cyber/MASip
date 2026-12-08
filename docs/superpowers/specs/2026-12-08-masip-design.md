# Tài liệu Thiết kế: MASip — Phần mềm gọi điện SIP Native cho macOS (Universal: Apple Silicon & Intel)

**Ngày tạo:** 2026-12-08  
**Người dùng:** An  
**Trạng thái:** Đã phê duyệt (Approved)  
**Bundle Identifier:** `com.ma.masip`  
**Nền tảng mục tiêu:** macOS 13 (Ventura) trở lên — Universal Binary (`arm64` cho Apple Silicon M1/M2/M3/M4 và `x86_64` cho máy Mac Intel)

---

## 1. Tóm tắt & Động lực (Intent & Why)

### Mục đích
Xây dựng **MASip**, ứng dụng softphone SIP chạy native trên macOS với triết lý thiết kế tương tự **MicroSIP** trên Windows: siêu nhẹ, khởi động nhanh, giao diện gọn gàng trực quan, sử dụng lõi thoại mã nguồn mở **PJSIP**, và mở khóa hoàn toàn các tính năng tổng đài CSKH vốn bị khóa sau gói trả phí ở các phần mềm như Zoiper Pro.

### Động lực thực tế
- Nhu cầu chính là **gọi tổng đài công ty (tổng đài Cloud VN) / chăm sóc khách hàng (CSKH)** hàng ngày trên MacBook M1 và **gửi bản cài đặt cho đồng nghiệp dùng chung** (bao gồm cả máy Mac chip Apple Silicon lẫn máy Mac chip Intel).
- Các app miễn phí trên macOS thường thiếu hoặc khóa các tính năng thiết yếu cho CSKH: chuyển cuộc gọi có tham vấn (Attended Transfer), ghi âm cuộc gọi 2 chiều (bật/tắt linh hoạt), giữ nhiều cuộc gọi song song (multi-line), tự động bắt máy (Auto-Answer), cấu hình đa tài khoản SIP, hỗ trợ TLS/SRTP và codec G.729.
- Làm chủ hoàn toàn mã nguồn giúp tùy biến linh hoạt (phím tắt, bật/tắt ghi âm, quản lý file ghi âm, bắt link `tel:`/`sip:` từ CRM/trình duyệt), tối ưu sẵn cho tổng đài Cloud VN và miễn phí 100% bản quyền cho cả team.

---

## 2. Quy mô dự án (Project Size)

Đây là một **dự án ứng dụng desktop hoàn chỉnh (Full Project)**, được tổ chức thành 2 tầng kỹ thuật chính và hệ thống build/đóng gói đa kiến trúc:

1. **Lõi thoại C (`CPjBridge` + `pjproject`):** Biên dịch tĩnh thư viện PJSIP (chỉ phần audio, tắt hoàn toàn video) cùng OpenSSL 3, Opus, và `bcg729` cho cả `arm64` và `x86_64`, bọc lại thành API C phẳng an toàn để giao tiếp trực tiếp với Swift.
2. **Ứng dụng macOS Native (`MASipCore` + `MASipApp`):** Viết bằng Swift (`SwiftUI` kết hợp `AppKit` cho Menu Bar, popup không cướp focus và tích hợp hệ thống CoreAudio/Keychain/SQLite).
3. **Bộ script build, đóng gói & kiểm thử (`scripts/build_pjsip.sh`, `scripts/build_macos.sh`, `.github/workflows/build-macos.yml`, `scripts/mock_sip_server.py`):** Hỗ trợ build nhanh native `arm64` ngay trên MacBook M1 của An, hoặc build Universal Binary (`arm64 + x86_64`) ra `MASip.app` / `MASip.dmg` để gửi cho đồng nghiệp dùng cả máy Intel lẫn chip M.

---

## 3. Phạm vi: Mục tiêu (Goals), Ngoài phạm vi (Non-goals) & Tránh tuyệt đối (Anti-goals)

### 3.1. Mục tiêu (Goals — Đầy đủ tính năng thoại MicroSIP cho CSKH)

#### A. Quản lý đa tài khoản SIP & Tối ưu tổng đài Cloud VN
- Thêm, sửa, xóa, bật/tắt song song nhiều tài khoản SIP; chọn nhanh tài khoản mặc định để gọi ra ngay trên cửa sổ chính.
- Hỗ trợ đầy đủ tham số tổng đài (đặc biệt các tổng đài Cloud VN):
  - `Account Name` (nhãn hiển thị nội bộ), `SIP Server` (host:port), `SIP Proxy` (Outbound Proxy tách riêng), `Domain`, `Username`, `Auth Login` (tách riêng với Username khi tổng đài yêu cầu), `Password`, `Display Name`.
  - **Cấu hình mặc định tối ưu Cloud VN:** Tách riêng SIP Server / Domain / Outbound Proxy, bật `rport`, `Allow IP Rewrite`, `UDP Keep-Alive` mặc định `20s`, hỗ trợ `STUN Server` và `ICE`.
  - **Transport:** `UDP`, `TCP`, `TLS` (kèm tùy chọn bỏ qua kiểm tra chứng chỉ tự ký của tổng đài nội bộ nếu cần).
  - **Bảo mật media (SRTP):** `Disabled`, `Optional`, `Mandatory` (SDES).
  - **Đăng ký & Giữ kết nối:** `Publish / Register Refresh` (giây), `Keep-Alive` (UDP/TCP CRLF interval).
  - **Quy tắc quay số (Dial Plan / Prefix):** Chuẩn hóa số điện thoại copy từ CRM/Web/Excel (loại bỏ khoảng trắng, ký tự ẩn, dấu ngoặc/gạch ngang, tách `tel:`/`sip:`), thêm tiền tố tự động (ví dụ tự thêm `9` hoặc chuyển `+84` → `0`) theo từng tài khoản.
  - **Chứng chỉ & Xác thực nâng cao (tùy chọn):** Hỗ trợ chọn file chứng chỉ client mTLS (`.p12`/`.pem`) trong cài đặt tài khoản nếu tổng đài doanh nghiệp yêu cầu xác thực TLS hai chiều.
  - **Chế độ chuyển máy linh hoạt (`TransferMode`):** Hỗ trợ chuyển máy chuẩn `SIP REFER` / `Replaces` và chế độ dự phòng gửi chuỗi mã DTMF của tổng đài (ví dụ `*2` hoặc `##`) trong phần cài đặt tài khoản phòng trường hợp tổng đài Cloud VN chặn `SIP REFER`.
- **Bảo mật thông tin đăng nhập:** Toàn bộ mật khẩu SIP được lưu an toàn trong **macOS Keychain**, không lưu dạng văn bản thuần (plaintext) trong SQLite hay file JSON export.

#### B. Điều khiển cuộc gọi toàn diện (Full Call Controls)
- **Đa line song song (Multi-Line & Call Waiting):** Hỗ trợ đồng thời tối thiểu **6–8 cuộc gọi** (ví dụ đang nghe line 1, có cuộc gọi 2 tới hoặc bấm gọi thêm line 2 để hỏi nội bộ). Tự động Hold line cũ khi chuyển sang nghe/gọi line mới.
- **Thao tác trong cuộc gọi:**
  - `Hold / Resume` (Giữ máy / Tiếp tục).
  - `Mute / Unmute` Microphone tức thì.
  - Thanh kéo chỉnh nhanh **âm lượng Mic** và **âm lượng Loa thoại** ngay trong màn hình cuộc gọi (dựa trên conference bridge gain của PJSIP, không làm lệch cài đặt toàn hệ thống macOS).
  - **Blind Transfer (Chuyển mù):** Nhập số nội bộ / chọn từ danh bạ và đẩy thẳng cuộc gọi sang máy khác (`SIP REFER` hoặc mã DTMF cấu hình sẵn).
  - **Attended Transfer (Chuyển có hỏi trước):** Giữ cuộc gọi khách (A) → gọi máy đồng nghiệp (B) để trao đổi trước → bấm nút **Hoàn tất chuyển máy** để nối A với B (`SIP REFER` kèm `Replaces`). Nếu chuyển máy thất bại hoặc người dùng bấm Hủy, **Line A phải được bảo toàn an toàn** (không làm rớt khách).
  - **Conference (Hội nghị nhiều bên):** Gộp các line đang kết nối thành cuộc gọi nhóm 3+ bên ngay trên conference bridge cục bộ của PJSIP.
  - **DTMF:** Hỗ trợ gửi phím bấm IVR (`0–9`, `*`, `#`) theo 3 chế độ `RFC 2833` (mặc định), `SIP INFO`, hoặc `In-band audio`.
- **Auto-Answer & DND:**
  - `Auto-Answer` toàn cục hoặc theo từng tài khoản, hỗ trợ trễ `N` giây (0–10s) hoặc chỉ tự bắt máy khi tổng đài gửi header `Call-Info: answer-after=0` / `Alert-Info: Auto Answer`.
  - `DND (Do Not Disturb)`: Bật/tắt 1 chạm từ cửa sổ chính hoặc Menu Bar; khi bật DND, mọi cuộc gọi đến tự động từ chối với mã `486 Busy Here` và không đổ chuông làm phiền.

#### C. Ghi âm cuộc gọi (Call Recording — Bật/Tắt linh hoạt)
- Hỗ trợ **bật/tắt ghi âm thủ công ngay trong cuộc gọi** (nút `Rec` trên từng line hoặc phím tắt `Cmd+Shift+R`) và **công tắc bật/tắt tự động ghi âm mọi cuộc gọi** (Auto-Record) trong phần Cài đặt (**mặc định TẮT** tự động ghi âm để tôn trọng quyền riêng tư cho tới khi người dùng chủ động bật).
- **Thu đủ 2 chiều (Mixed):** Gắn port recorder của PJSIP vào cả 2 luồng trên conference bridge (Mic người dùng + Audio từ tổng đài/khách) để file ghi âm nghe rõ cả 2 phía.
- **Định dạng & Lưu trữ gọn nhẹ:**
  - Trong lúc gọi, PJSIP ghi ra file `.wav` tạm để đảm bảo an toàn dữ liệu nếu rớt cuộc gọi đột ngột.
  - Ngay khi kết thúc cuộc gọi, tác vụ nền dùng `AVFoundation` (native macOS, không cần cài FFmpeg) tự nén sang **`.m4a` (AAC 64 kbps)** giúp dung lượng giảm ~10 lần (khoảng ~0.5 MB/phút). Có công tắc trong Cài đặt để **giữ lại file `.wav` gốc** nếu cần.
  - Đường dẫn mặc định (cho phép đổi thư mục trong Cài đặt): `~/Documents/MASip/Recordings/YYYY-MM-DD/YYYYMMDD_HHmmss_<in|out>_<SDT>.m4a` (tự động sanitize các ký tự đặc biệt `/`, `:`, `@`, `*`, `+` trong tên người gọi/SIP URI để luôn hợp lệ trên macOS APFS).
  - Nghe lại (Play/Pause/Tua thanh tiến trình) hoặc bấm **Mở trong Finder** trực tiếp từ tab Lịch sử.

#### D. Âm thanh, Thiết bị macOS & Codec
- **Tách riêng 3 thiết bị đầu ra/vào độc lập (như MicroSIP):**
  1. `Microphone` (Thiết bị thu).
  2. `Speaker` (Loa thoại khi đang nghe máy).
  3. `Ring Device` (Thiết bị đổ chuông báo cuộc gọi đến — ví dụ chuông phát ra loa MacBook để không bỏ lỡ cuộc gọi khi tháo tai nghe, còn thoại phát qua tai nghe USB/AirPods).
- **Xử lý cắm/rút tai nghe nóng (Hot-plug CoreAudio):** Tự phát hiện khi người dùng cắm tai nghe có dây/USB hoặc chuyển sang AirPods để cập nhật danh sách thiết bị và khôi phục luồng âm thanh PJSIP mượt mà, không bị mất tiếng giữa chừng.
- **Xử lý âm thanh & Chuông:** Hỗ trợ khử vọng (`AEC / Echo Suppressor`), giảm nhiễu cơ bản của PJSIP; phát nhạc chuông mặc định hoặc chọn file `.wav` / `.mp3` / `.m4a` tùy thích; hỗ trợ phát âm báo **Single Call** (báo bíp nhỏ trong tai nghe khi đang bận có cuộc gọi khác chen vào).
- **Codec thoại đầy đủ (tối ưu mặc định cho tổng đài Cloud VN):** Thứ tự ưu tiên mặc định `PCMA (G.711a)` → `PCMU (G.711u)` → `Opus` → `G.729` (qua `bcg729` miễn phí bản quyền tích hợp) → `G.722` (HD Audio) → `GSM` → `iLBC`. Cho phép bật/tắt từng codec và kéo thả sắp xếp thứ tự ưu tiên gửi trong SDP.

#### E. Danh bạ & Lịch sử cuộc gọi
- **Cơ sở dữ liệu cục bộ SQLite:** Lưu tại `~/Library/Application Support/MASip/masip.sqlite`.
- **Lịch sử cuộc gọi (Call Log):**
  - Ghi nhận đầy đủ: Loại (`Đến` / `Đi` / `Nhỡ`), Số ĐT / SIP URI, Tên liên hệ khớp từ danh bạ, Tài khoản sử dụng, Thời điểm bắt đầu, Thời lượng, Trạng thái SIP kết thúc (200, 486, 487...), Ghi chú nhanh sau cuộc gọi (Call Note), Đường dẫn file ghi âm.
  - Lọc theo `Tất cả` / `Cuộc gọi nhỡ`, tìm kiếm tức thì theo số hoặc tên/ghi chú, bấm 1 chạm để gọi lại hoặc copy số.
- **Danh bạ (Contacts):**
  - Thêm/sửa/xóa liên hệ (Tên, Số chính, Số phụ/Máy nhánh, Công ty/Nhóm, Ghi chú).
  - Tìm kiếm tức thì ngay từ ô nhập số trên Bàn phím (gõ tên hoặc số đều gợi ý kết quả).
  - **Import / Export CSV** tương thích bảng danh bạ phổ biến (bao gồm hỗ trợ ánh xạ cột CSV từ MicroSIP).
  - Tùy chọn bật đồng bộ đọc **macOS Contacts** (chỉ đọc khi người dùng cấp quyền trong System Settings, không bắt buộc).

#### F. Trải nghiệm CSKH chuyên dụng trên macOS
- **Menu Bar (`NSStatusItem`):** Icon gọn trên thanh trạng thái macOS với chấm màu trạng thái trực quan:
  - Xanh lá: Đã đăng ký (Online / Ready).
  - Vàng: Đang kết nối / Re-registering.
  - Đỏ: Lỗi đăng ký hoặc mất mạng.
  - Tím: Đang bật DND.
  - Kèm badge số cuộc gọi nhỡ chưa xem.
- **Cửa sổ chính nhỏ gọn kiểu MicroSIP:** Kích thước mặc định `330 × 540 pt`, hỗ trợ ghim nổi trên các cửa sổ khác (`Always on Top`) để vừa xem CRM/Excel vừa bấm số.
- **Popup cuộc gọi đến không cướp focus (`IncomingCallPanel`):**
  - Nổi ở góc trên bên phải màn hình (`NSPanel` mức floating, `nonactivatingPanel`), hiển thị Tên/Số khách, Tài khoản nhận cuộc gọi, nút **Trả lời** / **Từ chối (Busy)** / **Im lặng (tắt chuông nhưng vẫn cho reo)**.
  - Quan trọng: **Không cướp focus bàn phím** nếu người dùng đang gõ ghi chú trên trình duyệt hoặc CRM.
- **Bấm để gọi từ trình duyệt / CRM (Click-to-Dial):** Đăng ký URL scheme `tel:` và `sip:` trong `Info.plist` (có thể đặt MASip làm app gọi mặc định trong FaceTime/macOS để bấm số trên web CRM là đổ lệnh sang MASip gọi ngay).
- **Phím tắt & Sao lưu cấu hình:**
  - Phím tắt trong app: `Enter` gọi số, `Esc` tắt popup/hủy số, `Cmd+M` bật/tắt Mute, `Cmd+H` Hold/Resume, `Cmd+D` bật/tắt DND, `Cmd+Shift+R` bật/tắt Ghi âm, `Cmd+1..4` chuyển tab.
  - Export / Import cấu hình dưới dạng file JSON (tự động loại bỏ hoàn toàn mật khẩu, **không** bao giờ xuất mật khẩu dạng rõ).

---

### 3.2. Ngoài phạm vi (Non-goals)
- **Không hỗ trợ gọi Video** (chỉ thoại thuần túy nhằm giữ lõi PJSIP gọn nhẹ, không kéo theo thư viện video codec nặng).
- **Không làm BLF / Presence** (theo xác nhận của An).
- **Không làm SIP Chat / Instant Messaging (SIMPLE)**.
- **Không phát hành lên Mac App Store:** Đóng gói phân phối nội bộ dạng `.app` / `.dmg` trực tiếp (không bật App Sandbox) để không bị Apple chặn quyền tự do ghi âm ra `~/Documents`, đọc/ghi thiết bị CoreAudio và tự động mở cửa sổ nổi ngoài ý muốn.

### 3.3. Tránh tuyệt đối (Anti-goals)
- **Không dùng Electron / WebView:** Tránh tốn hàng trăm MB RAM và độ trễ khởi động khi treo máy cả ngày.
- **Không để mất mạng / đổi Wi-Fi / gập mở nắp máy làm đơ app:** Mọi tác vụ SIP chạy trên background queue riêng; khi đổi mạng hoặc mở máy từ Sleep phải tự tái đăng ký (re-register) mượt mà.
- **Không cướp focus bàn phím khi có cuộc gọi đến:** Tránh làm người dùng gõ nhầm phím `Space` hoặc `Enter` vô tình nhận/tắt cuộc gọi khi đang nhập liệu trên CRM.

---

## 4. Các phương án kiến trúc đã cân nhắc (Approaches)

| Phương án | Mô tả | Ưu điểm | Đánh đổi / Lý do chọn hoặc loại |
|---|---|---|---|
| **1. Native macOS (`SwiftUI + AppKit`) + lõi `PJSIP` C-API** *(Đã chọn)* | Giao diện native macOS dùng SwiftUI kết hợp AppKit cho Menu Bar/NSPanel, gọi trực tiếp xuống `pjsua-lib` qua lớp wrapper C mỏng. | Siêu nhẹ (~15–25MB file cài, ~30–50MB RAM); CoreAudio & AirPods ổn định nhất; popup không cướp focus chuẩn macOS; mở khóa 100% tính năng tổng đài. | Chỉ chạy trên macOS; cần build trên máy Mac hoặc GitHub Actions macOS để ghép Universal (`arm64 + x86_64`). **Phù hợp nhất với mục tiêu của An.** |
| **2. `Tauri` (Rust + Web UI) + `PJSIP`** *(Loại)* | Viết UI bằng HTML/JS/CSS chạy trong WKWebView, Rust bọc PJSIP. | Giao diện web dễ tùy biến, có thể dùng chung UI nếu sau này làm bản Windows. | Thêm tầng cầu nối Web ↔ Rust ↔ C; hành vi popup `NSPanel` và tích hợp sâu CoreAudio kém mượt hơn app Native. |
| **3. `C++ Qt6` + `PJSIP`** *(Loại)* | Kiến trúc gần giống MicroSIP gốc trên Windows, dùng Qt6 cho UI. | Một codebase cho cả Windows và macOS. | Bộ cài nặng (~70–100MB do nhúng Qt), giao diện không tự nhiên theo chuẩn macOS, xin quyền Mic/Contacts rườm rà hơn Swift. |

---

## 5. Kiến trúc kỹ thuật & Thiết kế chi tiết

### 5.1. Sơ đồ kiến trúc phân tầng

```text
+-------------------------------------------------------------------+
|                    MASipApp (SwiftUI + AppKit)                    |
|  - MenuBarController (NSStatusItem + Status Dot + Missed Badge)   |
|  - MainWindowView (330x540: Dialpad, Active Calls, History,       |
|                    Contacts, Settings)                            |
|  - IncomingCallPanel (Floating NSPanel, non-activating)           |
|  - URLSchemeHandler (tel:, sip:)                                  |
+---------------------------------+---------------------------------+
                                  | ObservableObject / Swift Concurrency
+---------------------------------v---------------------------------+
|                       MASipCore (Swift)                           |
|  - SIPTransportDriver + PJSIPTransportDriver / MockSIPTransport   |
|  - CallManager (State machine đa line, Hold, Blind/Attended Xfer) |
|  - AudioDeviceManager (CoreAudio Input/Output/Ring, Hot-plug)     |
|  - RecordingService (WAV 2 chiều -> AVFoundation AAC .m4a nền)    |
|  - DatabaseService (SQLite3 cục bộ: logs, contacts, settings)     |
|  - KeychainService (Lưu mật khẩu SIP an toàn)                     |
|  - NetworkResilienceMonitor (NWPathMonitor + Sleep/Wake)          |
+---------------------------------+---------------------------------+
                                  | C-Interop (Flat C API + Structs)
+---------------------------------v---------------------------------+
|                     CPjBridge (C Wrapper)                         |
|  - pj_bridge.h / pj_bridge.c (Bọc pjsua-lib, đăng ký callback,    |
|    recorder 2 port, chuyển tiếp sự kiện về Swift + chế độ stub)   |
+---------------------------------+---------------------------------+
                                  | Static Libraries (.a) arm64 + x86_64
+---------------------------------v---------------------------------+
|   PJSIP (pjproject 2.15.x, audio-only) + OpenSSL 3 + Opus + bcg729|
+-------------------------------------------------------------------+
```

### 5.2. Thiết kế từng mô-đun cốt lõi

#### 1. Lõi `PJSIP` & Lớp cầu nối `CPjBridge` (`Sources/CPjBridge/`)
- **Lý do dùng `pjsua` C-API thay vì `PJSUA2` (C++):** Swift tương tác trực tiếp với C header cực kỳ ổn định qua `module.modulemap`, không bị lỗi C++ name mangling/ABI hoặc quản lý ngoại lệ C++.
- **Biên dịch `pjproject` cho `arm64` và `x86_64`:**
  - Tắt video (`--disable-video`, `--disable-ffmpeg`, `--disable-v4l2`, `--disable-sdl`).
  - Bật TLS/SRTP qua Homebrew `openssl@3` (theo prefix kiến trúc tương ứng `/opt/homebrew/opt/openssl@3` trên `arm64` hoặc `/usr/local/opt/openssl@3` trên `x86_64`).
  - Bật codec chất lượng cao & tổng đài: `opus` và `bcg729`.
  - Liên kết tĩnh toàn bộ thành các file `.a` (`libpj*.a`, `libssl.a`, `libcrypto.a`, `libopus.a`, `libbcg729.a`) vào binary `MASip` để ứng dụng gửi sang máy đồng nghiệp **chạy độc lập 100%, không bắt đồng nghiệp cài Homebrew**.
- **Quy tắc luồng (Threading):** Mọi hàm gọi vào `pjsua_*` phải chạy trên một `DispatchQueue` tuần tự hoặc đã đăng ký thread với `pj_thread_register`. Mọi callback từ PJSIP (`on_reg_state2`, `on_incoming_call`, `on_call_state`, `on_call_media_state`, `on_dtmf_digit2`, `on_call_transfer_status`) sao chép dữ liệu sang struct C thuần rồi đẩy bất đồng bộ về `PJSIPTransportDriver` của Swift để tránh deadlock conference bridge.

#### 2. `CallManager` & Luồng chuyển cuộc gọi (Attended Transfer / Conference)
- Mỗi cuộc gọi có một bản ghi trạng thái `CallSession`: `callId`, `uuid`, `accountId`, `direction` (`.incoming`/`.outgoing`), `remoteURI`, `remoteName`, `state` (`incoming`, `calling`, `early`, `confirmed`, `localHold`, `remoteHold`, `disconnected`), `isMuted`, `isRecording`, `startTime`, `connectTime`, `mediaSlot`.
- **Luồng Attended Transfer chuẩn CSKH:**
  1. Người dùng đang nói chuyện với Khách (Line A, trạng thái `confirmed`).
  2. Người dùng bấm **Transfer (Có hỏi trước)** và nhập máy nhánh Đồng nghiệp (ví dụ `102`).
  3. `CallManager` tự đặt Line A vào trạng thái `localHold`, sau đó tạo Line B gọi tới `102`.
  4. Khi Đồng nghiệp (Line B) bắt máy, trên giao diện Line B hiện cặp nút nổi bật: **`Nối máy ngay (Complete Transfer)`** và **`Hủy & Quay lại Khách`**.
  5. Khi bấm `Nối máy ngay`, gọi `transferWithReplaces(callId: LineA, replacementCallId: LineB)`. Khi nhận callback transfer thành công (`200 OK` trong NOTIFY `sipfrag`), cả 2 line tự động ngắt sạch sẽ. Nếu transfer thất bại hoặc bấm Hủy, Line B ngắt và Line A vẫn được giữ nguyên (có thể bấm Resume để nói tiếp với khách).
- **Chế độ dự phòng DTMF Transfer:** Nếu tài khoản cấu hình `TransferMode.dtmfCode` (ví dụ `*2` hoặc `##`), khi bấm Blind Transfer sẽ gửi DTMF `prefix + target` trực tiếp trên cuộc gọi đang kết nối thay vì gọi `SIP REFER`.
- **Luồng Conference:** Cho phép chọn nút `Gộp cuộc gọi (Merge)` khi có ≥ 2 cuộc gọi đang mở; `CallManager` bỏ hold các line liên quan và nối chéo các conference port của từng cuộc gọi với nhau lẫn port 0.

#### 3. `AudioDeviceManager` & Đổ chuông riêng thiết bị
- PJSIP mặc định chỉ dùng 1 cặp thiết bị Capture/Playback chính cho toàn bộ conference bridge. Để tách **Loa thoại** và **Thiết bị đổ chuông** độc lập như MicroSIP:
  - **Cặp chính (PJSIP Audio Device):** Dùng cho **Microphone** và **Loa thoại** đang giao tiếp trực tiếp trên conference bridge.
  - **Thiết bị đổ chuông (`Ring Device`):** Khi có cuộc gọi đến, nếu `Ring Device` được chọn khác với `Speaker`, ứng dụng phát âm thanh chuông trực tiếp bằng `AVAudioEngine` / `AudioUnit` (`kAudioOutputUnitProperty_CurrentDevice` trỏ tới `AudioDeviceID` của CoreAudio tương ứng với thiết bị chuông đã chọn).
- **Lắng nghe đổi thiết bị nóng:** Đăng ký `AudioObjectAddPropertyListenerBlock` trên `kAudioHardwarePropertyDevices` và `kAudioHardwarePropertyDefaultInputDevice` / `OutputDevice`. Khi phát hiện thiết bị đang dùng bị rút ra (ví dụ tháo tai nghe hoặc hết pin AirPods), tự động chuyển về thiết bị mặc định hiện hành của macOS và gọi cập nhật lại thiết bị âm thanh cho PJSIP ngay để không bị mất tiếng.

#### 4. `RecordingService` (Ghi âm 2 chiều & Nén nền)
- Khi ghi âm cuộc gọi `callId` được bật (thủ công hoặc tự động nếu người dùng bật Auto-Record):
  - Tạo recorder qua PJSIP ghi vào file tạm `~/Library/Application Support/MASip/TempRec/<uuid>.wav`.
  - Nối **cả 2 chiều** vào recorder (`port 0` mic + `callMediaPort` khách).
- Khi kết thúc cuộc gọi hoặc bấm Dừng ghi âm:
  - Gỡ kết nối port và đóng file WAV chuẩn.
  - Đẩy job vào hàng đợi nền chuyển `.wav` → `.m4a` (AAC 64 kbps bằng `AVAssetExportSession` / `AVAudioConverter`) sang thư mục `~/Documents/MASip/Recordings/YYYY-MM-DD/YYYYMMDD_HHmmss_<in|out>_<SDT>.m4a` (với `<SDT>` đã qua hàm sanitize tên file an toàn).
  - Xóa file `.wav` tạm sau khi nén thành công (hoặc giữ lại bên cạnh nếu bật tùy chọn "Giữ file WAV gốc"), rồi cập nhật đường dẫn `recordingPath` vào bản ghi SQLite của cuộc gọi đó.

#### 5. `NetworkResilienceMonitor` (Chống rớt kết nối khi đổi mạng / Sleep)
- Dùng `NWPathMonitor` (Network framework) theo dõi thay đổi giao diện mạng (đổi Wi-Fi, bật/tắt VPN công ty, cắm LAN).
- Theo dõi `NSWorkspace.didWakeNotification` (khi mở nắp MacBook sau khi sleep).
- Khi có biến động mạng hoặc thức dậy sau sleep (debounce ~1.5 giây): gọi xử lý đổi IP / re-register các tài khoản đang bật để đảm bảo tài khoản lập tức chuyển về trạng thái **Online**.

---

## 6. Phác thảo giao diện người dùng (UI Sketch)

### 6.1. Cửa sổ chính nhỏ gọn kiểu MicroSIP (`330 × 540 pt`)

```text
+--------------------------------------------------+
| ● 101 - CSKH (Online)  [v]   [DND] [Pin] [⚙]     | <- Thanh tài khoản + nút nhanh
+--------------------------------------------------+
| [ Bàn phím ] [ Lịch sử (2) ] [ Danh bạ ] [ Cài đặt ]
+--------------------------------------------------+
|                                                  |
|  ┌────────────────────────────────────────────┐  |
|  │ Nhập số ĐT / Tên hoặc SIP URI...     [⌫]   │  | <- Gõ tên gợi ý danh bạ ngay
|  └────────────────────────────────────────────┘  |
|                                                  |
|     [ 1 ]       [ 2 ABC ]     [ 3 DEF ]          |
|     [ 4 GHI ]   [ 5 JKL ]     [ 6 MNO ]          |
|     [ 7 PQRS ]  [ 8 TUV ]     [ 9 WXYZ ]         |
|     [ * ]       [ 0 + ]       [ # ]              |
|                                                  |
|        (  📞 Gọi ngay (Enter)  )                 |
|                                                  |
|  ── Cuộc gọi đang hoạt động (2 line) ──────────  |
|  ● Line 1: 0901 234 567 (Khách A)    [02:14]     |
|    [Hold] [Mute] [● Rec] [Xfer] [Conf] [End]     |
|  ○ Line 2: 102 - Kỹ thuật (On Hold)  [00:38]     |
|    [Resume] [Nối máy A↔B] [End]                  |
|                                                  |
|  🎤 Mic [====●---]   🔊 Loa [======●-]           |
+--------------------------------------------------+
```

### 6.2. Popup Cuộc gọi đến (`IncomingCallPanel` — góc trên phải, không cướp focus)

```text
+------------------------------------------+
| 📞 Cuộc gọi đến • Line CSKH (101)        |
|                                          |
| Nguyễn Văn A                             |
| 0912 345 678                             |
|                                          |
| [ ✓ Trả lời ]   [ ✕ Từ chối ]   [ 🔇 ]  |
+------------------------------------------+
```

### 6.3. Hành vi Menu Bar (`NSStatusItem`)
- Bấm chuột trái vào icon Menu Bar: Bật/tắt ẩn hiện nhanh cửa sổ chính.
- Bấm chuột phải vào icon Menu Bar: Menu nhanh gồm chọn tài khoản mặc định, bật/tắt **DND**, bật/tắt **Auto-Answer**, mở thư mục **Ghi âm**, và **Thoát MASip**.

---

## 7. Quy trình Build, Đóng gói Universal (Intel + Chip M) & Kiểm thử

### 7.1. Yêu cầu môi trường build
- **Trên MacBook M1 của An (build nhanh để dùng & thử nghiệm):** Chỉ cần Xcode Command Line Tools (`xcode-select --install`) + Homebrew (`openssl@3`, `opus`, `libbcg729`, `cmake`, `pkg-config`, `autoconf`, `automake`).
- **Build Universal Binary (`arm64` + `x86_64`) gửi cho đồng nghiệp:**
  - Chạy qua **GitHub Actions workflow (`.github/workflows/build-macos.yml`)**: chạy song song runner Apple Silicon (`macos-14` / `macos-15`) và runner Intel (`macos-15-intel`), ghép hai binary bằng `lipo -create` thành **1 file `MASip.app` / `MASip.dmg` Universal duy nhất** chạy mượt trên cả máy Intel lẫn chip M mà đồng nghiệp không cần cài bất kỳ thư viện nào.
  - Hoặc chạy trực tiếp `./scripts/build_macos.sh --arch arm64` / `--arch x86_64` / `--universal` ngay trên máy Mac.

### 7.2. Cơ chế Ký ứng dụng & Hướng dẫn mở cho đồng nghiệp (Gatekeeper)
- **Khi An tự build trên máy cá nhân:** Script dùng chứng chỉ tự ký cố định cục bộ `MASip Local Dev` trong Keychain máy An để giữ nguyên định danh ứng dụng (`CDHash`/Designated Requirement), tránh macOS hỏi lại quyền Microphone và Keychain sau mỗi lần build lại.
- **Khi gửi `.dmg` cho đồng nghiệp (khi chưa có Apple Developer ID trả phí):**
  - Trong `MASip.dmg` đính kèm sẵn tệp `HUONG_DAN_CAI_DAT.txt` hướng dẫn đồng nghiệp kéo `MASip.app` vào `/Applications` rồi **Chuột phải → Open (Mở)** lần đầu (hoặc chạy `xattr -cr /Applications/MASip.app` nếu macOS Sequoia báo không xác minh được nhà phát triển).
  - Script build và CI workflow hỗ trợ sẵn biến môi trường `APPLE_DEVELOPER_ID` + `APPLE_NOTARY_KEY` để nếu sau này công ty/An có tài khoản Apple Developer thì chỉ cần điền secret là tự ký & Notarize qua `notarytool`, mở thẳng không hiện cảnh báo Gatekeeper.

### 7.3. Kiểm thử không cần tài khoản nhánh test công ty
- **Unit & Integration Tests (`swift test` — `MASipCoreTests`):** Kiểm thử toàn bộ `DialPlan`, `DatabaseService`, `CSVContactCodec`, `ConfigBackupService`, `CallManager` (multi-line, Hold, Attended Transfer, rollback khi Transfer fail, DTMF fallback), `RecordingFilenameFormatter` mà không phụ thuộc phần cứng hay mạng.
- **Mock SIP Server cục bộ (`scripts/mock_sip_server.py`):** Máy chủ SIP mini bằng Python (hỗ trợ `REGISTER`, `INVITE`/`200 OK`/`BYE`/`CANCEL`, trả `486`/`403`) chạy ngay trên localhost để kiểm thử luồng kết nối PJSIP thật trước khi đăng nhập tài khoản tổng đài Cloud VN thật của An và đồng nghiệp.

---

## 8. Các quyết định đã chốt & Phần để lại cho bước triển khai

### 8.1. Các điểm An đã chốt
- **Tên chính thức:** **MASip** (`com.ma.masip`).
- **Phạm vi người dùng & Phần cứng:** Dùng trên MacBook M1 của An và gửi `.dmg` cho đồng nghiệp (hỗ trợ **Universal Binary `arm64 + x86_64`** cho cả chip M và chip Intel).
- **Tổng đài mục tiêu:** Tổng đài **Cloud VN**, không có nhánh test riêng → tối ưu cấu hình mạng/codec Cloud VN và cung cấp bộ kiểm thử cục bộ (`MASipCoreTests` + `mock_sip_server.py`).
- **Tính năng:** Thoại thuần túy (không Video, không BLF, không SIP Chat); ghi âm cuộc gọi cho phép **bật/tắt** linh hoạt (mặc định tắt Auto-Record); mật khẩu lưu **macOS Keychain**, lịch sử/danh bạ lưu **SQLite**.
- **Hệ điều hành tối thiểu:** **macOS 13 (Ventura)** trở lên.

### 8.2. Phần chi tiết triển khai (đã cụ thể hóa trong Implementation Plan)
- Cấu trúc schema SQLite chi tiết và cơ chế migration.
- Chữ ký API C trong `CPjBridge`, protocol `SIPTransportDriver`, state machine `CallManager`.
- Toàn bộ giao diện `SwiftUI + AppKit`, script `build_pjsip.sh`, `build_macos.sh` và GitHub Actions CI.
