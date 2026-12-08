# MASip Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Xây dựng hoàn chỉnh ứng dụng gọi điện SIP native trên macOS mang tên **MASip**, đầy đủ tính năng tổng đài CSKH tương đương MicroSIP, tối ưu tổng đài Cloud VN và đóng gói Universal (`arm64` + `x86_64`) ra `.dmg`.

**Architecture:** Ứng dụng chia làm 3 tầng tách biệt: (1) `CPjBridge` bọc lõi thoại C `pjproject` (`pjsua-lib`, audio-only + OpenSSL 3 + Opus + `bcg729`) kèm chế độ stub cho unit test không cần PJSIP biên dịch; (2) `MASipCore` bằng Swift xử lý state machine đa line (`CallManager`), lưu trữ Keychain/SQLite, tách riêng 3 thiết bị CoreAudio, ghi âm 2 chiều nén `.m4a` và tự phục hồi mạng; (3) `MASipApp` bằng SwiftUI + AppKit cung cấp cửa sổ chính `330×540 pt`, Menu Bar, popup `NSPanel` không cướp focus và bắt scheme `tel:`/`sip:`.

**Tech Stack:** Swift 5.9+, Swift Package Manager, SwiftUI, AppKit, AVFoundation, CoreAudio, Network (`NWPathMonitor`), Security (Keychain), SQLite3 (`libsqlite3`), C (`CPjBridge` + `pjproject 2.15.x`), OpenSSL 3, Opus, `bcg729`, Python 3 (Mock SIP Server), GitHub Actions (`macos-14` + `macos-15-intel` / `lipo`).

**Spec:** `docs/superpowers/specs/2026-12-08-masip-design.md`

---

## Global Constraints

- Tên ứng dụng chính thức: **MASip**; Bundle Identifier: `com.ma.masip`.
- Hệ điều hành tối thiểu: **macOS 13 (Ventura)** trở lên (`platforms: [.macOS(.v13)]`).
- Kiến trúc phân phối: Hỗ trợ native `arm64` (Apple Silicon), `x86_64` (Intel) và Universal Binary (`arm64 + x86_64`) không phụ thuộc thư viện động Homebrew trên máy đồng nghiệp.
- Phạm vi lõi: Chỉ thoại thuần túy (**audio-only**); không Video, không BLF/Presence, không SIP Chat; không bật App Sandbox (phân phối nội bộ `.app` / `.dmg`).
- Bảo mật thông tin đăng nhập: Mật khẩu SIP **chỉ** lưu trong macOS Keychain; tuyệt đối không lưu trong SQLite hoặc xuất ra file JSON backup.
- Dữ liệu cục bộ: SQLite lưu tại `~/Library/Application Support/MASip/masip.sqlite`; file WAV tạm lưu tại `~/Library/Application Support/MASip/TempRec/`.
- Ghi âm cuộc gọi: Có nút bật/tắt thủ công trong cuộc gọi (`Cmd+Shift+R`) và công tắc Auto-Record trong Cài đặt (**mặc định `false` / TẮT**); lưu tại `~/Documents/MASip/Recordings/YYYY-MM-DD/YYYYMMDD_HHmmss_<in|out>_<SDT>.m4a` (AAC 64 kbps), có công tắc giữ lại file `.wav` gốc.
- Tối ưu tổng đài Cloud VN: Tách riêng SIP Server / Domain / Outbound Proxy, bật `rport`, `Allow IP Rewrite`, `UDP Keep-Alive = 20s`, codec ưu tiên mặc định `PCMA, PCMU, Opus, G.729, G.722, GSM, iLBC`, hỗ trợ `SIP REFER` lẫn fallback mã DTMF (`*2`/`##`).
- Giao diện CSKH: Cửa sổ chính `330 × 540 pt` hỗ trợ Always on Top; popup cuộc gọi đến `IncomingCallPanel` dùng `NSPanel` mức `.floating` với `.nonactivatingPanel` (không cướp focus bàn phím); hỗ trợ tối thiểu 8 line song song.

---

## Review Focus

1. **Số điện thoại copy bẩn từ CRM/Excel/Web VN:** Chuỗi dạng `"+84 (090) 123-45.67\u{200B}"`, `"tel:+84901234567"`, `"sip:101@pbx.vn;transport=tcp"` phải được `DialPlan.normalize` xử lý sạch ký tự ẩn/khoảng trắng/ngoặc và áp đúng tiền tố tổng đài — *Test pinned in Task 1 (`DialPlanTests.testNormalizeDirtyCRMNumbersAndSchemes`).*
2. **Attended Transfer thất bại hoặc người dùng bấm Hủy:** Khi Line A đang giữ khách (On Hold) và Line B gọi đồng nghiệp thất bại (486/404) hoặc bị hủy, `CallManager` phải ngắt Line B và **bảo toàn Line A** ở trạng thái `.localHold` để nhân viên quay lại nói tiếp với khách — *Test pinned in Task 4 (`CallManagerTests.testAttendedTransferFailurePreservesHeldCustomerCall`).*
3. **Tổng đài Cloud VN chặn `SIP REFER`:** Khi tài khoản đặt `transferMode = .dtmfCode("*2")`, lệnh Blind Transfer phải gửi DTMF `*2<target>` trên cuộc gọi đang kết nối thay vì gọi `SIP REFER` — *Test pinned in Task 4 (`CallManagerTests.testBlindTransferUsesDTMFFallbackWhenConfigured`).*
4. **Rò rỉ mật khẩu SIP khi lưu DB hoặc Export JSON:** `DatabaseService` không có cột password và `ConfigBackupService.exportJSON` tuyệt đối không chứa chuỗi mật khẩu dù truyền tài khoản đầy đủ — *Test pinned in Task 2 (`CSVAndConfigBackupTests.testExportJSONStripsAllPasswords`).*
5. **Tên file ghi âm chứa ký tự cấm trên macOS APFS:** Caller ID hoặc SIP URI dạng `"sip:+84/901:234@pbx.vn"` khi tạo tên file ghi âm phải được sanitize sạch `/`, `:`, `@`, `*`, `?` để `RecordingService` không bao giờ fail khi lưu `.m4a` — *Test pinned in Task 5 (`RecordingServiceTests.testRecordingFilenameSanitizesSpecialURICharacters`).*

---

## File Structure

- `Package.swift` — Định nghĩa 3 targets (`CPjBridge`, `MASipCore`, `MASipApp`) và `MASipCoreTests`, hỗ trợ biến môi trường `MASIP_USE_REAL_PJSIP=1` để liên kết tĩnh `pjproject` + `openssl@3` + `opus` + `bcg729`.
- `Sources/CPjBridge/include/module.modulemap` — Export header C `pj_bridge.h` cho SwiftPM.
- `Sources/CPjBridge/include/pj_bridge.h` — Khai báo struct C thuần và API C phẳng cho vòng đời PJSUA, tài khoản, cuộc gọi, conference, recorder 2 port, codec, thiết bị âm thanh.
- `Sources/CPjBridge/pj_bridge.c` — Triển khai cầu nối `pjsua-lib` (`#ifdef MASIP_REAL_PJSIP`) cùng stub an toàn khi build test Swift thuần không cần PJSIP.
- `Sources/MASipCore/Models/SIPAccount.swift` — Models `SIPAccount`, `SIPTransportType`, `SRTPMode`, `DTMFMode`, `TransferMode`, `CodecPriority`, `RegistrationState`.
- `Sources/MASipCore/Models/CallSession.swift` — Models `CallSession`, `CallDirection`, `CallState`, `CallLogEntry`, `ContactEntry`, `AppSettings`, `AudioDeviceInfo`.
- `Sources/MASipCore/Engine/DialPlan.swift` — Chuẩn hóa số ĐT từ CRM/Excel/`tel:`/`sip:`, áp dụng dial prefix và tạo SIP URI đích chuẩn.
- `Sources/MASipCore/Services/KeychainService.swift` — Protocol `SecretStore` + `KeychainService` (`Security.framework`) và `InMemorySecretStore` phục vụ test.
- `Sources/MASipCore/Services/DatabaseService.swift` — Lớp SQLite3 (`libsqlite3`) quản lý schema, migration, CRUD `accounts`, `call_logs`, `contacts`, `settings`.
- `Sources/MASipCore/Services/CSVContactCodec.swift` — Import/Export danh bạ CSV (tương thích cột MicroSIP).
- `Sources/MASipCore/Services/ConfigBackupService.swift` — Export/Import cấu hình JSON loại bỏ hoàn toàn mật khẩu.
- `Sources/MASipCore/Engine/SIPTransportDriver.swift` — Protocol `SIPTransportDriver` và `SIPEvent` tách biệt tầng Swift khỏi C/PJSIP.
- `Sources/MASipCore/Engine/PJSIPTransportDriver.swift` — Adapter gọi `CPjBridge` trên serial queue riêng và đẩy sự kiện qua `AsyncStream`.
- `Sources/MASipCore/Engine/MockSIPTransportDriver.swift` — Driver giả lập phục vụ unit test `CallManager` và chạy UI preview.
- `Sources/MASipCore/Engine/CallManager.swift` — State machine đa line (tối đa 8 line), Hold, Mute, DTMF, Blind/Attended Transfer (+ DTMF fallback), Conference, Auto-Answer, DND, ghi nhận Call Log.
- `Sources/MASipCore/Audio/AudioDeviceManager.swift` — Liệt kê CoreAudio Input/Output/Ring, phát nhạc chuông độc lập trên `Ring Device` qua `AVAudioEngine`/`AudioUnit`, lắng nghe hot-plug tai nghe/AirPods.
- `Sources/MASipCore/Audio/RecordingService.swift` — Bật/tắt ghi âm 2 chiều (chủ động trong cuộc gọi hoặc Auto-Record), sanitize tên file, nén nền WAV → `.m4a` AAC 64 kbps qua `AVFoundation`.
- `Sources/MASipCore/Network/NetworkResilienceMonitor.swift` — `NWPathMonitor` + `NSWorkspace.didWakeNotification` debounce 1.5s gọi re-register khi đổi Wi-Fi/VPN/Sleep.
- `Sources/MASipApp/App/MASipContainer.swift` — Dependency container khởi tạo toàn bộ service, settings, Keychain, SQLite và kết nối `CallManager` ↔ UI.
- `Sources/MASipApp/App/MASipApp.swift` — Entry point SwiftUI + cấu hình cửa sổ `330×540 pt`, phím tắt ứng dụng (`Cmd+M`, `Cmd+H`, `Cmd+D`, `Cmd+Shift+R`, `Cmd+1..4`).
- `Sources/MASipApp/App/AppDelegate.swift` — Quản lý vòng đời chạy nền Menu Bar khi đóng cửa sổ, khởi tạo `MenuBarController`, `IncomingCallPanel`, `URLSchemeHandler`.
- `Sources/MASipApp/App/MenuBarController.swift` — `NSStatusItem` kèm chấm màu trạng thái (Xanh/Vàng/Đỏ/Tím), badge cuộc gọi nhỡ, menu chuột phải nhanh.
- `Sources/MASipApp/App/IncomingCallPanel.swift` — `NSPanel` nổi góc trên phải (`.nonactivatingPanel`, `.floating`), nút Trả lời / Từ chối / Im lặng.
- `Sources/MASipApp/App/URLSchemeHandler.swift` — Xử lý Apple Event `kInternetEventClass` cho `tel:` và `sip:`.
- `Sources/MASipApp/Views/MainWindowView.swift` — Thanh tài khoản + nút DND/Always on Top, 4 tab điều hướng, thanh chỉnh Mic/Loa và khu vực Line đang hoạt động.
- `Sources/MASipApp/Views/DialpadView.swift` — Ô nhập số thông minh gợi ý danh bạ tức thì, bàn phím T9 + DTMF trong cuộc gọi, nút Gọi.
- `Sources/MASipApp/Views/ActiveCallsView.swift` — Danh sách các line đang gọi/hold, nút Hold, Mute, bật/tắt Rec, Blind/Attended Transfer sheet, Hoàn tất nối máy A↔B, Merge Conference, End.
- `Sources/MASipApp/Views/CallHistoryView.swift` — Bảng lịch sử (lọc Tất cả/Nhỡ, tìm kiếm), sửa ghi chú nhanh, trình phát ghi âm mini + mở Finder.
- `Sources/MASipApp/Views/ContactsView.swift` — Danh bạ CRUD, tìm kiếm, Import/Export CSV, nút đồng bộ đọc macOS Contacts tùy chọn.
- `Sources/MASipApp/Views/SettingsView.swift` — Form cấu hình đa tài khoản Cloud VN (gồm mTLS & TransferMode), chọn 3 thiết bị âm thanh, sắp xếp codec, cài đặt ghi âm bật/tắt & thư mục, Export/Import JSON.
- `Resources/Info.plist` — Khai báo `com.ma.masip`, `LSMinimumSystemVersion = 13.0`, `NSMicrophoneUsageDescription`, `NSContactsUsageDescription`, `CFBundleURLTypes` (`tel`, `sip`).
- `Resources/HUONG_DAN_CAI_DAT.txt` — Hướng dẫn mở app qua Gatekeeper macOS cho đồng nghiệp.
- `scripts/build_pjsip.sh` — Tải và biên dịch tĩnh `pjproject 2.15.x` (audio-only, OpenSSL 3, Opus, `bcg729`) theo `--arch arm64|x86_64`.
- `scripts/build_macos.sh` — Script build một lệnh hỗ trợ `--arch arm64`, `--arch x86_64`, `--universal` (ghép `lipo`), ký chứng chỉ `MASip Local Dev` hoặc `APPLE_DEVELOPER_ID` và đóng gói `dist/MASip.dmg`.
- `scripts/mock_sip_server.py` — Máy chủ SIP mini cục bộ (UDP/TCP) để test đăng ký và gọi thử không cần tài khoản tổng đài công ty.
- `.github/workflows/build-macos.yml` — GitHub Actions build song song Apple Silicon & Intel rồi ghép thành `MASip-Universal.dmg`.
- `README.md` — Tài liệu hướng dẫn build, chạy mock SIP server test và cấu hình tổng đài Cloud VN.
- `Tests/MASipCoreTests/*` — Bộ unit test cho toàn bộ logic cốt lõi.

---

### Task 1: Khởi tạo SwiftPM Package, Models & `DialPlan`

**Files:**
- Create: `Package.swift`
- Create: `Sources/MASipCore/Models/SIPAccount.swift`
- Create: `Sources/MASipCore/Models/CallSession.swift`
- Create: `Sources/MASipCore/Engine/DialPlan.swift`
- Test: `Tests/MASipCoreTests/DialPlanTests.swift`

**Interfaces:**
- Consumes: Không (task nền tảng).
- Produces:
  - `struct SIPAccount: Codable, Identifiable, Equatable, Sendable` (gồm `id: UUID`, `name`, `sipServer`, `outboundProxy`, `domain`, `username`, `authLogin`, `displayName`, `transport: SIPTransportType`, `srtpMode: SRTPMode`, `dtmfMode: DTMFMode`, `transferMode: TransferMode`, `stunServer`, `iceEnabled`, `keepAliveIntervalSec: Int`, `registerRefreshSec: Int`, `allowIPRewrite: Bool`, `useRport: Bool`, `dialPrefix: String`, `autoAnswer: Bool`, `autoAnswerDelaySec: Int`, `autoAnswerHeaderOnly: Bool`, `allowSelfSignedTLS: Bool`, `clientCertPath: String?`, `isEnabled: Bool`, `isDefault: Bool`, kèm preset `static func cloudVNTemplate(...) -> SIPAccount`).
  - `struct CallSession`, `enum CallState`, `struct CallLogEntry`, `struct ContactEntry`, `struct AppSettings` (với `autoRecordEnabled: Bool = false`, `keepOriginalWav: Bool = false`, `codecOrder: [String] = ["PCMA/8000", "PCMU/8000", "opus/48000", "G729/8000", "G722/8000", "GSM/8000", "iLBC/8000"]`), `struct AudioDeviceInfo`.
  - `enum DialPlan` với `static func normalize(input: String) -> String` và `static func buildTargetURI(rawInput: String, account: SIPAccount) throws -> String`.

- [ ] **Step 1: Write the failing test `Tests/MASipCoreTests/DialPlanTests.swift`**

```swift
import XCTest
@testable import MASipCore

final class DialPlanTests: XCTestCase {
    func testNormalizeDirtyCRMNumbersAndSchemes() {
        XCTAssertEqual(DialPlan.normalize(input: "+84 (090) 123-45.67\u{200B}"), "+840901234567")
        XCTAssertEqual(DialPlan.normalize(input: "  tel:+84-912 345 678  "), "+84912345678")
        XCTAssertEqual(DialPlan.normalize(input: "sip:101@pbx.cloud.vn;transport=tcp"), "sip:101@pbx.cloud.vn;transport=tcp")
        XCTAssertEqual(DialPlan.normalize(input: " *2 105 # "), "*2105#")
    }

    func testBuildTargetURIAppliesPrefixAndDomain() throws {
        var acc = SIPAccount.cloudVNTemplate(name: "CSKH", server: "pbx.vn:5060", domain: "pbx.vn", username: "101")
        acc.dialPrefix = "9"
        let uri = try DialPlan.buildTargetURI(rawInput: "0901 234 567", account: acc)
        XCTAssertEqual(uri, "sip:90901234567@pbx.vn")
    }

    func testBuildTargetURIKeepsFullSIPURIAndRejectsEmpty() {
        let acc = SIPAccount.cloudVNTemplate(name: "CSKH", server: "pbx.vn", domain: "pbx.vn", username: "101")
        XCTAssertEqual(try DialPlan.buildTargetURI(rawInput: "sip:102@other.vn", account: acc), "sip:102@other.vn")
        XCTAssertThrowsError(try DialPlan.buildTargetURI(rawInput: "   ---  ", account: acc))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter DialPlanTests`
Expected: FAIL because `Package.swift` and `MASipCore` do not exist yet.

- [ ] **Step 3: Create `Package.swift`, `SIPAccount.swift`, `CallSession.swift`, and `DialPlan.swift`**

- `Package.swift`: khai báo `swift-tools-version: 5.9`, `platforms: [.macOS(.v13)]`, targets `CPjBridge`, `MASipCore`, `MASipApp`, `MASipCoreTests`. Khi biến môi trường `MASIP_USE_REAL_PJSIP=1`, thêm `cSettings: [.define("MASIP_REAL_PJSIP")]` và `linkerSettings` liên kết `.build-deps/install/<arch>/lib/*.a` cùng system frameworks (`AudioToolbox`, `CoreAudio`, `CoreFoundation`, `AVFoundation`, `Security`, `Network`, `AppKit`).
- `SIPAccount.swift`: định nghĩa đầy đủ các enum (`SIPTransportType`, `SRTPMode`, `DTMFMode`, `TransferMode`, `RegistrationState`) và `SIPAccount` (với `cloudVNTemplate` đặt `keepAliveIntervalSec = 20`, `useRport = true`, `allowIPRewrite = true`, `transport = .udp`).
- `CallSession.swift`: định nghĩa `CallSession`, `CallDirection`, `CallState`, `CallLogEntry`, `ContactEntry`, `AppSettings` (`autoRecordEnabled = false`), `AudioDeviceInfo`.
- `DialPlan.swift`: `normalize(input:)` tách bỏ prefix `tel:` (case-insensitive), giữ nguyên nếu bắt đầu bằng `sip:`/`sips:`, còn lại loại bỏ khoảng trắng, dấu gạch, ngoặc, chấm và ký tự zero-width (`\u{200B}`, `\u{FEFF}`), chỉ giữ `[0-9+*#A-Za-z]`. `buildTargetURI` ném `DialPlanError.emptyNumber` nếu rỗng sau normalize, gắn `account.dialPrefix` và `@\(account.effectiveDomain)` (hoặc nối `;transport=tcp|tls` nếu tài khoản không dùng UDP).

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter DialPlanTests` (trên macOS; trên Windows kiểm tra syntax & cấu trúc file, sau đó chạy `swift test` trên macOS).
Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add Package.swift Sources/MASipCore/Models Sources/MASipCore/Engine/DialPlan.swift Tests/MASipCoreTests/DialPlanTests.swift
git commit -m "feat: initialize Package.swift, core SIP models, and DialPlan"
```

---

### Task 2: Lớp lưu trữ bảo mật (`KeychainService`), SQLite (`DatabaseService`), CSV & Backup JSON

**Files:**
- Create: `Sources/MASipCore/Services/KeychainService.swift`
- Create: `Sources/MASipCore/Services/DatabaseService.swift`
- Create: `Sources/MASipCore/Services/CSVContactCodec.swift`
- Create: `Sources/MASipCore/Services/ConfigBackupService.swift`
- Test: `Tests/MASipCoreTests/DatabaseServiceTests.swift`
- Test: `Tests/MASipCoreTests/CSVAndConfigBackupTests.swift`

**Interfaces:**
- Consumes: `SIPAccount`, `CallLogEntry`, `ContactEntry`, `AppSettings` (Task 1).
- Produces:
  - `protocol SecretStore: Sendable` với `savePassword(_ password: String, forAccountId id: UUID) throws`, `loadPassword(forAccountId id: UUID) throws -> String?`, `deletePassword(forAccountId id: UUID) throws`.
  - `final class KeychainService: SecretStore` (dùng `kSecClassGenericPassword`, service `"com.ma.masip.sip-credentials"`).
  - `final class InMemorySecretStore: SecretStore` (phục vụ test).
  - `final class DatabaseService` với `init(path: String)` (hỗ trợ `":memory:"`), `upsertAccount(_:) throws`, `fetchAccounts() throws -> [SIPAccount]`, `deleteAccount(id: UUID) throws`, `insertCallLog(_:) throws`, `updateCallNote(callId: UUID, note: String) throws`, `updateRecordingPath(callId: UUID, path: String) throws`, `fetchCallLogs(filterMissedOnly: Bool, search: String, limit: Int) throws -> [CallLogEntry]`, `upsertContact(_:) throws`, `searchContacts(query: String) throws -> [ContactEntry]`, `deleteContact(id: UUID) throws`, `saveSettings(_:) throws`, `loadSettings() throws -> AppSettings`.
  - `enum CSVContactCodec` với `exportCSV(contacts: [ContactEntry]) -> String` và `importCSV(_ csv: String) throws -> [ContactEntry]`.
  - `enum ConfigBackupService` với `exportJSON(accounts: [SIPAccount], settings: AppSettings) throws -> Data` và `importJSON(_ data: Data) throws -> (accounts: [SIPAccount], settings: AppSettings)`.

- [ ] **Step 1: Write the failing tests `DatabaseServiceTests.swift` and `CSVAndConfigBackupTests.swift`**

```swift
// DatabaseServiceTests.swift
final class DatabaseServiceTests: XCTestCase {
    func testAccountCallLogContactAndSettingsCRUD() throws {
        let db = try DatabaseService(path: ":memory:")
        let acc = SIPAccount.cloudVNTemplate(name: "Line 1", server: "pbx.vn", domain: "pbx.vn", username: "101")
        try db.upsertAccount(acc)
        XCTAssertEqual(try db.fetchAccounts().map(\.id), [acc.id])

        let log = CallLogEntry(id: UUID(), accountId: acc.id, direction: .missed, remoteURI: "0901234567", remoteName: "Khách A", startedAt: Date(), durationSec: 0, sipStatusCode: 486, note: "", recordingPath: nil)
        try db.insertCallLog(log)
        try db.updateCallNote(callId: log.id, note: "Gọi lại chiều")
        try db.updateRecordingPath(callId: log.id, path: "/tmp/rec.m4a")
        let missed = try db.fetchCallLogs(filterMissedOnly: true, search: "Khách", limit: 50)
        XCTAssertEqual(missed.first?.note, "Gọi lại chiều")
        XCTAssertEqual(missed.first?.recordingPath, "/tmp/rec.m4a")

        var settings = AppSettings()
        settings.autoRecordEnabled = true
        try db.saveSettings(settings)
        XCTAssertTrue(try db.loadSettings().autoRecordEnabled)
    }
}

// CSVAndConfigBackupTests.swift
final class CSVAndConfigBackupTests: XCTestCase {
    func testCSVImportSupportsMicroSIPAndMASipHeaders() throws {
        let csv = "Name,Number,Company,Notes\n\"Nguyễn An, CSKH\",0901234567,Vexere,\"VIP\"\n"
        let contacts = try CSVContactCodec.importCSV(csv)
        XCTAssertEqual(contacts.count, 1)
        XCTAssertEqual(contacts[0].name, "Nguyễn An, CSKH")
        XCTAssertEqual(contacts[0].primaryNumber, "0901234567")
    }

    func testExportJSONStripsAllPasswords() throws {
        let acc = SIPAccount.cloudVNTemplate(name: "CSKH", server: "pbx.vn", domain: "pbx.vn", username: "101")
        let secretStore = InMemorySecretStore()
        try secretStore.savePassword("SuperSecretSIP#2026", forAccountId: acc.id)
        let data = try ConfigBackupService.exportJSON(accounts: [acc], settings: AppSettings())
        let jsonString = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(jsonString.contains("SuperSecretSIP#2026"))
        XCTAssertFalse(jsonString.lowercased().contains("\"password\""))
        let restored = try ConfigBackupService.importJSON(data)
        XCTAssertEqual(restored.accounts.first?.username, "101")
    }
}
```

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --filter "DatabaseServiceTests|CSVAndConfigBackupTests"`
Expected: FAIL with missing types.

- [ ] **Step 3: Implement `KeychainService`, `DatabaseService`, `CSVContactCodec`, and `ConfigBackupService`**

- `DatabaseService.swift`: dùng `import SQLite3` tích hợp sẵn trên macOS; tạo schema 4 bảng (`accounts`, `call_logs`, `contacts`, `settings`) kèm bảng `schema_version` cho migration; bảng `accounts` chỉ lưu JSON/cột cấu hình của `SIPAccount` (không bao giờ có cột password); bật `PRAGMA foreign_keys = ON;`.
- `KeychainService.swift`: dùng `SecItemAdd` / `SecItemUpdate` / `SecItemCopyMatching` / `SecItemDelete` gắn theo `kSecAttrAccount = accountId.uuidString`.
- `CSVContactCodec.swift`: parser CSV chuẩn RFC 4180 hỗ trợ dấu ngoặc kép, ánh xạ linh hoạt header tiếng Anh/tiếng Việt/MicroSIP (`Name`/`Tên`/`Number`/`Phone`/`Primary`/`Secondary`/`Company`/`Notes`).
- `ConfigBackupService.swift`: wrap `BackupEnvelope(version: 1, exportedAt: Date(), accounts: [SIPAccount], settings: AppSettings)` mã hóa `JSONEncoder`/`JSONDecoder` chuẩn ISO-8601.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter "DatabaseServiceTests|CSVAndConfigBackupTests"`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/MASipCore/Services Tests/MASipCoreTests/DatabaseServiceTests.swift Tests/MASipCoreTests/CSVAndConfigBackupTests.swift
git commit -m "feat: add KeychainService, SQLite DatabaseService, CSV codec, and JSON backup"
```

---

### Task 3: Lớp cầu nối C bọc PJSIP (`CPjBridge`) & Protocol `SIPTransportDriver`

**Files:**
- Create: `Sources/CPjBridge/include/module.modulemap`
- Create: `Sources/CPjBridge/include/pj_bridge.h`
- Create: `Sources/CPjBridge/pj_bridge.c`
- Create: `Sources/MASipCore/Engine/SIPTransportDriver.swift`
- Create: `Sources/MASipCore/Engine/PJSIPTransportDriver.swift`
- Create: `Sources/MASipCore/Engine/MockSIPTransportDriver.swift`

**Interfaces:**
- Consumes: `SIPAccount`, `DTMFMode`, `AudioDeviceInfo` (Task 1).
- Produces:
  - C API `pj_bridge_*` trong `pj_bridge.h` (`pj_bridge_init`, `pj_bridge_destroy`, `pj_bridge_add_account`, `pj_bridge_remove_account`, `pj_bridge_make_call`, `pj_bridge_answer_call`, `pj_bridge_hangup_call`, `pj_bridge_set_hold`, `pj_bridge_set_mute`, `pj_bridge_send_dtmf`, `pj_bridge_transfer_call`, `pj_bridge_transfer_replaces`, `pj_bridge_conf_connect`, `pj_bridge_conf_disconnect`, `pj_bridge_start_recording`, `pj_bridge_stop_recording`, `pj_bridge_set_sound_devices`, `pj_bridge_set_codec_priorities`, `pj_bridge_handle_ip_change`, callback struct `PjBridgeCallbacks`).
  - `enum SIPEvent: Sendable` (`registrationChanged`, `incomingCall`, `callStateChanged`, `callMediaReady`, `transferStatusChanged`, `dtmfReceived`).
  - `protocol SIPTransportDriver: AnyObject, Sendable` với `var events: AsyncStream<SIPEvent> { get }`, các method tương ứng với toàn bộ thao tác tổng đài, cộng `conferenceConnect(sourcePort: Int32, sinkPort: Int32)`, `startCallRecording(callId: Int32, filePath: String) throws -> Int32`, `stopCallRecording(recorderId: Int32)`.
  - `final class PJSIPTransportDriver: SIPTransportDriver` (gọi xuống `CPjBridge` trên serial `DispatchQueue(label: "com.ma.masip.pjsip")`).
  - `final class MockSIPTransportDriver: SIPTransportDriver` (ghi lại `recordedCommands` để test `CallManager` mà không cần mạng hay PJSIP thật).

- [ ] **Step 1: Write `Sources/CPjBridge/include/module.modulemap` and `pj_bridge.h`**

Định nghĩa `module CPjBridge { header "pj_bridge.h" export * }` và đầy đủ struct C (`PjBridgeAccountConfig`, `PjBridgeAudioDevice`, `PjBridgeCallbacks`) cùng các hàm `pj_bridge_*` với kiểu nguyên thủy C (`int32_t`, `const char *`, `bool`, `float`).

- [ ] **Step 2: Implement `Sources/CPjBridge/pj_bridge.c` (Real PJSIP + Stub test mode)**

Dùng `#ifdef MASIP_REAL_PJSIP` cho toàn bộ phần gọi `pjsua-lib` (`pjsua_create`, `pjsua_init`, tạo UDP/TCP/TLS transports, `pjsua_acc_add` cấu hình `allow_contact_rewrite`, `ka_interval`, `srtp_use`, `cred_info`, `tls_setting`, `pjsua_call_make_call`, `pjsua_call_xfer`, `pjsua_call_xfer_replaces`, `pjsua_recorder_create` nối 2 port `0` và `call_info.conf_slot` với nhau, `pjsua_handle_ip_change`). Trong nhánh `#else` (dùng khi chạy `swift test` không có thư viện `.a` PJSIP), cung cấp stub trả `0` an toàn để target compile và test chạy được mọi lúc.

- [ ] **Step 3: Implement `SIPTransportDriver.swift`, `PJSIPTransportDriver.swift`, and `MockSIPTransportDriver.swift`**

Đảm bảo `PJSIPTransportDriver` đăng ký callback C dùng `Unmanaged<PJSIPTransportDriver>` truyền `context` an toàn, chuyển mọi event từ callback C vào `AsyncStream<SIPEvent>.Continuation` và thực thi mọi lệnh PJSIP trên serial queue duy nhất.

- [ ] **Step 4: Verify compilation of `CPjBridge` and `MASipCore`**

Run: `swift build`
Expected: Build succeeds without C/Swift bridging warnings or errors.

- [ ] **Step 5: Commit**

```bash
git add Sources/CPjBridge Sources/MASipCore/Engine/SIPTransportDriver.swift Sources/MASipCore/Engine/PJSIPTransportDriver.swift Sources/MASipCore/Engine/MockSIPTransportDriver.swift
git commit -m "feat: add CPjBridge C wrapper, SIPTransportDriver, and Mock driver"
```

---

### Task 4: `CallManager` — State Machine đa line, Transfer, Conference, Auto-Answer & DND

**Files:**
- Create: `Sources/MASipCore/Engine/CallManager.swift`
- Test: `Tests/MASipCoreTests/CallManagerTests.swift`

**Interfaces:**
- Consumes: `SIPTransportDriver`, `MockSIPTransportDriver`, `SIPEvent` (Task 3), `DatabaseService` (Task 2), `DialPlan`, `SIPAccount`, `CallSession` (Task 1).
- Produces:
  - `@MainActor final class CallManager: ObservableObject`
  - Published state: `@Published public private(set) var activeCalls: [CallSession]`, `@Published public private(set) var registrationStates: [UUID: RegistrationState]`, `@Published public var isDNDEnabled: Bool`, `@Published public var activeAccountId: UUID?`, `@Published public private(set) var missedCallCount: Int`.
  - Methods: `start()`, `syncAccounts(_ accounts: [SIPAccount], passwords: [UUID: String]) async`, `makeCall(rawInput: String) async throws -> UUID`, `answer(callUUID: UUID, isAutoAnswer: Bool = false) async throws`, `hangup(callUUID: UUID) async throws`, `toggleHold(callUUID: UUID) async throws`, `toggleMute(callUUID: UUID) async throws`, `sendDTMF(digit: Character, callUUID: UUID) async throws`, `blindTransfer(callUUID: UUID, rawTarget: String) async throws`, `startAttendedTransfer(customerCallUUID: UUID, rawColleagueTarget: String) async throws -> UUID`, `completeAttendedTransfer(customerCallUUID: UUID, colleagueCallUUID: UUID) async throws`, `cancelAttendedTransfer(customerCallUUID: UUID, colleagueCallUUID: UUID) async throws`, `mergeConference() async throws`.

- [ ] **Step 1: Write the failing tests `Tests/MASipCoreTests/CallManagerTests.swift`**

Viết 5 unit tests kiểm chứng đầy đủ state machine và các ca trong Review Focus:
1. `testDNDRejectsIncomingCallWith486BusyWithoutRinging` — bật `isDNDEnabled = true`, bơm `SIPEvent.incomingCall`, kiểm tra `MockSIPTransportDriver` gọi `hangup(callId:, statusCode: 486)` và `activeCalls` không giữ cuộc gọi.
2. `testMakingSecondCallAutomaticallyHoldsFirstConfirmedCall` — Line 1 đang `.confirmed`, gọi `makeCall` tạo Line 2, kiểm tra Line 1 chuyển sang `.localHold` và driver nhận `setHold(true)` cho Line 1.
3. `testAttendedTransferFailurePreservesHeldCustomerCall` *(Review Focus #2)* — Line A `.confirmed`, gọi `startAttendedTransfer` → Line A `.localHold`, Line B `.calling`; mô phỏng Line B nhận event disconnected code `486` hoặc gọi `cancelAttendedTransfer`, khẳng định Line A vẫn tồn tại trong `activeCalls` ở trạng thái `.localHold` (không bị ngắt) và ghi chú UI sẵn sàng Resume.
4. `testBlindTransferUsesDTMFFallbackWhenConfigured` *(Review Focus #3)* — tài khoản có `transferMode = .dtmfCode("*2")`, gọi `blindTransfer(callUUID:, rawTarget: "105")`, khẳng định `MockSIPTransportDriver` nhận chuỗi DTMF `"*2105"` và **không** gọi `blindTransfer` (SIP REFER).
5. `testAutoAnswerHeaderOnlyRespectsCallInfoHeader` — tài khoản `autoAnswer = true, autoAnswerHeaderOnly = true`: cuộc gọi thiếu header không tự bắt máy; cuộc gọi có `Call-Info: answer-after=0` tự gọi `answer` sau delay.

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --filter CallManagerTests`
Expected: FAIL because `CallManager` is not defined.

- [ ] **Step 3: Implement `Sources/MASipCore/Engine/CallManager.swift`**

Triển khai event loop lắng nghe `driver.events`, đồng bộ `activeCalls` (tối đa 8 cuộc gọi đồng thời), tự ghi lịch sử `CallLogEntry` vào `DatabaseService` khi cuộc gọi kết thúc (tính chính xác `missed` nếu cuộc gọi đến kết thúc trước khi `.confirmed`), hỗ trợ chuyển đổi `Conference` qua `driver.conferenceConnect` giữa tất cả các port `.confirmed` và port `0`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter CallManagerTests`
Expected: PASS (5 tests).

- [ ] **Step 5: Commit**

```bash
git add Sources/MASipCore/Engine/CallManager.swift Tests/MASipCoreTests/CallManagerTests.swift
git commit -m "feat: implement CallManager multi-line state machine and tests"
```

---

### Task 5: `AudioDeviceManager`, `RecordingService` & `NetworkResilienceMonitor`

**Files:**
- Create: `Sources/MASipCore/Audio/AudioDeviceManager.swift`
- Create: `Sources/MASipCore/Audio/RecordingService.swift`
- Create: `Sources/MASipCore/Network/NetworkResilienceMonitor.swift`
- Test: `Tests/MASipCoreTests/RecordingServiceTests.swift`

**Interfaces:**
- Consumes: `SIPTransportDriver` (Task 3), `CallManager`, `CallSession`, `AudioDeviceInfo`, `AppSettings`, `DatabaseService` (Tasks 1, 2, 4).
- Produces:
  - `@MainActor final class AudioDeviceManager: ObservableObject` với `@Published var inputDevices: [AudioDeviceInfo]`, `@Published var outputDevices: [AudioDeviceInfo]`, `selectedInputId`, `selectedOutputId`, `selectedRingId`, `startHotPlugMonitoring()`, `applyConversationDevices()`, `startRinging(customSoundURL: URL?)`, `stopRinging()`.
  - `enum RecordingFilenameFormatter` với `static func sanitize(_ raw: String) -> String` và `static func makeRelativePath(date: Date, direction: CallDirection, remoteNumber: String) -> String`.
  - `@MainActor final class RecordingService: ObservableObject` với `toggleRecording(for call: CallSession, settings: AppSettings) throws`, `startIfAutoRecordEnabled(for call: CallSession, settings: AppSettings) throws`, `finalizeRecording(for callUUID: UUID, dbCallLogId: UUID?, keepOriginalWav: Bool) async`.
  - `final class NetworkResilienceMonitor` với `start(onNetworkReady: @escaping @Sendable () -> Void)` và `stop()`.

- [ ] **Step 1: Write the failing test `Tests/MASipCoreTests/RecordingServiceTests.swift`**

```swift
import XCTest
@testable import MASipCore

final class RecordingServiceTests: XCTestCase {
    func testRecordingFilenameSanitizesSpecialURICharacters() {
        let sanitized = RecordingFilenameFormatter.sanitize("sip:+84/901:234@pbx.vn*?<>")
        XCTAssertFalse(sanitized.contains("/"))
        XCTAssertFalse(sanitized.contains(":"))
        XCTAssertFalse(sanitized.contains("@"))
        XCTAssertFalse(sanitized.contains("*"))

        let date = ISO8601DateFormatter().date(from: "2026-12-08T03:30:00Z")!
        let path = RecordingFilenameFormatter.makeRelativePath(date: date, direction: .incoming, remoteNumber: "sip:+84/901@pbx.vn")
        XCTAssertTrue(path.hasSuffix(".m4a"))
        XCTAssertTrue(path.contains("_in_"))
    }

    func testAutoRecordRespectsDisabledDefaultSetting() throws {
        let driver = MockSIPTransportDriver()
        let service = RecordingService(driver: driver, database: nil)
        var settings = AppSettings()
        XCTAssertFalse(settings.autoRecordEnabled)
        let call = CallSession(uuid: UUID(), callId: 1, accountId: UUID(), direction: .outgoing, remoteURI: "0901234567", remoteName: nil, state: .confirmed)
        try service.startIfAutoRecordEnabled(for: call, settings: settings)
        XCTAssertNil(service.activeRecorderCallUUIDs.first)
        settings.autoRecordEnabled = true
        try service.startIfAutoRecordEnabled(for: call, settings: settings)
        XCTAssertEqual(service.activeRecorderCallUUIDs, [call.uuid])
    }
}
```

- [ ] **Step 2: Run test to verify failure**

Run: `swift test --filter RecordingServiceTests`
Expected: FAIL with missing `RecordingService` / `RecordingFilenameFormatter`.

- [ ] **Step 3: Implement `AudioDeviceManager.swift`, `RecordingService.swift`, and `NetworkResilienceMonitor.swift`**

- `AudioDeviceManager.swift`: truy vấn CoreAudio (`AudioObjectGetPropertyData` trên `kAudioHardwarePropertyDevices`), lấy tên thiết bị & số kênh input/output; đăng ký `AudioObjectAddPropertyListenerBlock` để hot-plug; khi `Ring Device` khác `Speaker`, cấu hình `AVAudioPlayerNode` / `AudioUnit` (`kAudioOutputUnitProperty_CurrentDevice`) để phát file chuông (hoặc tone mặc định sinh sẵn bằng `AVAudioPCMBuffer`) ra đúng thiết bị chuông.
- `RecordingService.swift`: ghi `.wav` tạm qua `driver.startCallRecording` vào `TempRec/`; khi dừng hoặc kết thúc cuộc gọi, chạy `Task.detached` dùng `AVAssetExportSession(presetName: AVAssetExportPresetAppleM4A)` (hoặc `AVAudioFile` AAC 64 kbps) xuất sang `~/Documents/MASip/Recordings/YYYY-MM-DD/...m4a`, xóa `.wav` trừ khi `keepOriginalWav == true`, rồi gọi `database?.updateRecordingPath`.
- `NetworkResilienceMonitor.swift`: kết hợp `NWPathMonitor` và `NSWorkspace.shared.notificationCenter` (`didWakeNotification`) với bộ đếm debounce 1.5s gọi closure `onNetworkReady` (trỏ tới `driver.handleIPChange()`).

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter RecordingServiceTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/MASipCore/Audio Sources/MASipCore/Network Tests/MASipCoreTests/RecordingServiceTests.swift
git commit -m "feat: add AudioDeviceManager, RecordingService, and NetworkResilienceMonitor"
```

---

### Task 6: Khung ứng dụng macOS Native (`MASipApp`, `MenuBarController`, `IncomingCallPanel`, `URLSchemeHandler`)

**Files:**
- Create: `Resources/Info.plist`
- Create: `Sources/MASipApp/App/MASipContainer.swift`
- Create: `Sources/MASipApp/App/MASipApp.swift`
- Create: `Sources/MASipApp/App/AppDelegate.swift`
- Create: `Sources/MASipApp/App/MenuBarController.swift`
- Create: `Sources/MASipApp/App/IncomingCallPanel.swift`
- Create: `Sources/MASipApp/App/URLSchemeHandler.swift`

**Interfaces:**
- Consumes: Toàn bộ `MASipCore` (Tasks 1–5).
- Produces:
  - `@MainActor final class MASipContainer: ObservableObject` kết nối `DatabaseService`, `KeychainService`, `PJSIPTransportDriver`, `CallManager`, `AudioDeviceManager`, `RecordingService`, `NetworkResilienceMonitor`.
  - `final class MenuBarController` quản lý `NSStatusItem`, chấm màu trạng thái + badge số cuộc gọi nhỡ, menu chuột phải nhanh.
  - `final class IncomingCallPanel` (`NSPanel` cấu hình `styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView]`, `level = .floating`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`) hiển thị góc trên phải không cướp focus.
  - `enum URLSchemeHandler` phân tách `tel:` và `sip:` và gọi `callManager.makeCall`.

- [ ] **Step 1: Create `Resources/Info.plist`**

Khai báo `CFBundleIdentifier = com.ma.masip`, `CFBundleName = MASip`, `CFBundleDisplayName = MASip`, `LSMinimumSystemVersion = 13.0`, `NSMicrophoneUsageDescription`, `NSContactsUsageDescription`, `CFBundleURLTypes` cho `tel` và `sip`.

- [ ] **Step 2: Implement `MASipContainer.swift` and `URLSchemeHandler.swift`**

`MASipContainer` nạp dữ liệu ban đầu từ `~/Library/Application Support/MASip/masip.sqlite` + `KeychainService`, khởi tạo `CallManager`, gắn observer mở/đóng `IncomingCallPanel` và bắt/dừng `RecordingService` khi trạng thái cuộc gọi chuyển `.confirmed` / `.disconnected`.

- [ ] **Step 3: Implement `MenuBarController.swift`, `IncomingCallPanel.swift`, `AppDelegate.swift`, and `MASipApp.swift`**

- `AppDelegate`: thiết lập `applicationShouldTerminateAfterLastWindowClosed(_:) -> false` để đóng cửa sổ app vẫn chạy nền ở Menu Bar; đăng ký `NSAppleEventManager` cho `kInternetEventClass`/`kAEGetURL`.
- `MASipApp`: tạo cửa sổ chính cố định kích thước mặc định `330 × 540 pt`, hỗ trợ ghim `NSWindow.Level.floating` cho Always on Top, và gắn bộ phím tắt Menu Commands (`Cmd+M`, `Cmd+H`, `Cmd+D`, `Cmd+Shift+R`, `Cmd+1..4`).

- [ ] **Step 4: Verify executable target builds cleanly**

Run: `swift build`
Expected: `MASipApp` compiles with 0 errors.

- [ ] **Step 5: Commit**

```bash
git add Resources/Info.plist Sources/MASipApp/App
git commit -m "feat: add MASipApp shell, MenuBarController, non-activating IncomingCallPanel, and tel/sip handler"
```

---

### Task 7: Giao diện tác nghiệp CSKH (`MainWindowView`, `DialpadView`, `ActiveCallsView`)

**Files:**
- Create: `Sources/MASipApp/Views/MainWindowView.swift`
- Create: `Sources/MASipApp/Views/DialpadView.swift`
- Create: `Sources/MASipApp/Views/ActiveCallsView.swift`

**Interfaces:**
- Consumes: `MASipContainer`, `CallManager`, `AudioDeviceManager`, `RecordingService` (Tasks 4, 5, 6).
- Produces:
  - `struct MainWindowView: View`
  - `struct DialpadView: View`
  - `struct ActiveCallsView: View`

- [ ] **Step 1: Implement `MainWindowView.swift`**

Thanh trên cùng hiển thị chấm trạng thái + tên tài khoản đang chọn (dropdown đổi nhanh tài khoản gọi ra), nút `DND`, nút `Pin` (`Always on Top`), nút mở nhanh Cài đặt; thanh 4 tab (`Bàn phím`, `Lịch sử` kèm badge gọi nhỡ, `Danh bạ`, `Cài đặt`); phần dưới cùng cố định `ActiveCallsView` (chỉ hiện khi có cuộc gọi) + thanh trượt chỉnh âm lượng Mic & Loa thoại.

- [ ] **Step 2: Implement `DialpadView.swift`**

Ô nhập số / tên gợi ý danh bạ tức thì dạng dropdown khi gõ, lưới phím `1..9, *, 0(+), #` (khi đang có cuộc gọi `.confirmed` thì bấm phím tự động gửi DTMF), phím `Enter` gọi số, nút Gọi màu xanh lá nổi bật.

- [ ] **Step 3: Implement `ActiveCallsView.swift`**

Hiển thị danh sách từng line đang hoạt động kèm bộ đếm thời gian `MM:SS`, trạng thái (`Đang đổ chuông`, `Đang nghe`, `Đang giữ`), các nút thao tác trực quan: `Hold/Resume`, `Mute`, **`● Rec` (bật/tắt ghi âm thủ công bất kỳ lúc nào)**, `Xfer` (mở sheet nhập số/chọn danh bạ với 2 lựa chọn **Chuyển ngay - Blind** hoặc **Hỏi trước - Attended**), cặp nút nổi bật **`Nối máy A↔B`** / **`Hủy & Quay lại khách`** khi đang ở bước Attended Transfer, nút `Merge Conference` khi có ≥ 2 cuộc gọi, và nút `End`.

- [ ] **Step 4: Verify compilation**

Run: `swift build`
Expected: PASS with 0 errors.

- [ ] **Step 5: Commit**

```bash
git add Sources/MASipApp/Views/MainWindowView.swift Sources/MASipApp/Views/DialpadView.swift Sources/MASipApp/Views/ActiveCallsView.swift
git commit -m "feat: add MainWindowView, DialpadView, and ActiveCallsView CSKH controls"
```

---

### Task 8: Giao diện `CallHistoryView`, `ContactsView` & `SettingsView`

**Files:**
- Create: `Sources/MASipApp/Views/CallHistoryView.swift`
- Create: `Sources/MASipApp/Views/ContactsView.swift`
- Create: `Sources/MASipApp/Views/SettingsView.swift`

**Interfaces:**
- Consumes: `MASipContainer`, `DatabaseService`, `CSVContactCodec`, `ConfigBackupService`, `AudioDeviceManager` (Tasks 2, 5, 6).
- Produces:
  - `struct CallHistoryView: View`
  - `struct ContactsView: View`
  - `struct SettingsView: View`

- [ ] **Step 1: Implement `CallHistoryView.swift`**

Bộ lọc `Tất cả` / `Cuộc gọi nhỡ`, ô tìm kiếm tức thì theo tên/số/ghi chú; từng dòng hiển thị icon chiều gọi, tên/số, thời lượng, mã trạng thái SIP, nút 1 chạm gọi lại, popover sửa nhanh ghi chú sau cuộc gọi (`Call Note`), và trình phát mini (`AVAudioPlayer`: Play/Pause + thanh tiến trình) kèm nút **Mở trong Finder** khi bản ghi có `recordingPath`.

- [ ] **Step 2: Implement `ContactsView.swift`**

Danh sách liên hệ, modal thêm/sửa/xóa, nút **Import CSV** / **Export CSV** qua `NSOpenPanel` / `NSSavePanel`, và nút tùy chọn bật đọc danh bạ macOS qua `CNContactStore` (xin quyền `Contacts` chỉ khi người dùng chủ động bấm).

- [ ] **Step 3: Implement `SettingsView.swift`**

Chia 4 nhóm cài đặt rõ ràng:
1. **Tài khoản SIP:** Danh sách đa tài khoản + nút **Tạo nhanh theo mẫu Cloud VN**, form đầy đủ tham số (`Server`, `Outbound Proxy`, `Domain`, `Username`, `Auth Login`, `Password`, `Transport`, `SRTP`, `STUN`, `Keep-Alive`, `rport`, `Allow IP Rewrite`, `Dial Prefix`, `Auto-Answer`, `TransferMode` SIP REFER / DTMF code, chứng chỉ mTLS).
2. **Âm thanh & Codec:** Chọn 3 thiết bị độc lập (`Microphone`, `Speaker`, `Ring Device`), chọn file nhạc chuông tùy chỉnh, bật/tắt AEC & âm báo Single Call, danh sách codec hỗ trợ bật/tắt & kéo thả sắp xếp thứ tự ưu tiên.
3. **Ghi âm cuộc gọi:** Công tắc **Tự động ghi âm mọi cuộc gọi** (mặc định TẮT), công tắc **Giữ lại file .WAV gốc**, chọn thư mục lưu ghi âm.
4. **Hệ thống & Sao lưu:** Đặt MASip làm app gọi mặc định, `Export JSON` / `Import JSON` cấu hình (không lộ mật khẩu).

- [ ] **Step 4: Verify full SwiftPM build and test suite**

Run: `swift build && swift test`
Expected: Build succeeds and all `MASipCoreTests` pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/MASipApp/Views/CallHistoryView.swift Sources/MASipApp/Views/ContactsView.swift Sources/MASipApp/Views/SettingsView.swift
git commit -m "feat: add CallHistoryView, ContactsView, and SettingsView"
```

---

### Task 9: Hệ thống Build Universal (`arm64` + `x86_64`), Đóng gói `.dmg`, CI & Mock SIP Server

**Files:**
- Create: `scripts/build_pjsip.sh`
- Create: `scripts/build_macos.sh`
- Create: `scripts/mock_sip_server.py`
- Create: `.github/workflows/build-macos.yml`
- Create: `Resources/HUONG_DAN_CAI_DAT.txt`
- Create: `README.md`

**Interfaces:**
- Consumes: `Package.swift`, `Resources/Info.plist`, `Sources/CPjBridge/pj_bridge.c` (Tasks 1, 3, 6).
- Produces:
  - `scripts/build_pjsip.sh --arch <arm64|x86_64>` xuất các static library `.a` vào `.build-deps/install/<arch>/`.
  - `scripts/build_macos.sh [--arch arm64|x86_64|--universal] [--skip-pjsip]` xuất `dist/MASip.app` và `dist/MASip.dmg` kèm `HUONG_DAN_CAI_DAT.txt`.
  - `.github/workflows/build-macos.yml` xuất artifact `MASip-Universal.dmg`.
  - `scripts/mock_sip_server.py` chạy SIP Registrar/UAS cục bộ ở `127.0.0.1:5060` để kiểm thử đăng ký và gọi thử không cần tổng đài công ty.

- [ ] **Step 1: Implement `scripts/build_pjsip.sh`**

Kiểm tra công cụ Homebrew cho đúng kiến trúc (`openssl@3`, `opus`, `libbcg729`, `cmake`, `pkg-config`, `autoconf`, `automake`), tải `pjproject 2.15.x` (cache tại `.build-deps/src/`), sinh `config_site.h` (`PJSUA_MAX_CALLS 16`, `PJSUA_MAX_ACC 16`, audio-only), tự build tĩnh `libbcg729.a` qua `cmake` nếu bottle Homebrew chỉ có `.dylib`, chạy `./configure` với `--disable-video` và prefix tĩnh, gộp toàn bộ `.a` (kể cả `libssl.a`, `libcrypto.a`, `libopus.a`, `libbcg729.a`) vào `.build-deps/install/<arch>/lib/libmasip_pjsip.a` để không phụ thuộc `.dylib` ngoài máy người dùng.

- [ ] **Step 2: Implement `scripts/build_macos.sh` and `Resources/HUONG_DAN_CAI_DAT.txt`**

- Hỗ trợ `--arch arm64` (mặc định trên máy M1), `--arch x86_64`, và `--universal` (build cả 2 rồi ghép bằng `lipo -create`).
- Tự phát hiện chứng chỉ ký: nếu có env `APPLE_DEVELOPER_ID` thì ký + hardened runtime (và notarize nếu có `APPLE_NOTARY_KEY`); nếu không có và chạy cục bộ thì tự kiểm tra/tạo chứng chỉ tự ký bền vững `MASip Local Dev` trong Keychain để giữ ổn định quyền Mic/Keychain.
- Tạo `dist/MASip.dmg` bằng `hdiutil create` có sẵn symlink `/Applications` và file `HUONG_DAN_CAI_DAT.txt` hướng dẫn đồng nghiệp mở lần đầu (`Chuột phải → Open` hoặc `xattr -cr /Applications/MASip.app`).

- [ ] **Step 3: Implement `scripts/mock_sip_server.py`, `.github/workflows/build-macos.yml`, and `README.md`**

- `mock_sip_server.py`: server UDP chuẩn Python stdlib (0 dependency ngoài) phản hồi `REGISTER → 200 OK`, `INVITE → 100 Trying → 180 Ringing → 200 OK` (SDP PCMU/PCMA echo test) và `BYE → 200 OK`, cộng lệnh giả lập gọi đến để An test popup ngay trên MacBook M1.
- `.github/workflows/build-macos.yml`: 2 job song song `build-arm64` (`macos-14`) và `build-x86_64` (`macos-15-intel`), sau đó job `package-universal` tải 2 binary dùng `lipo` ghép thành `MASip.app` / `MASip-Universal.dmg` và upload Artifact/Release.

- [ ] **Step 4: Verify shell scripts & Python mock server syntax**

Run on Windows/macOS: `python -m py_compile scripts/mock_sip_server.py` (and `bash -n scripts/build_pjsip.sh scripts/build_macos.sh` on macOS/Git Bash).
Expected: Exit code 0 with no syntax errors.

- [ ] **Step 5: Commit**

```bash
git add scripts .github Resources/HUONG_DAN_CAI_DAT.txt README.md
git commit -m "build: add universal macOS build scripts, GitHub Actions CI, and mock SIP server"
```

---

## Self-Review Checklist

- **Spec coverage:** Toàn bộ mục 3.1.A–F (đa tài khoản Cloud VN, Keychain, đa line, Blind/Attended Transfer + DTMF fallback, Conference, Auto-Answer, DND, ghi âm bật/tắt 2 chiều nén `.m4a`, 3 thiết bị âm thanh + hot-plug, codec `bcg729`/Opus/G.711, SQLite lịch sử/danh bạ/CSV, Menu Bar, popup không cướp focus, `tel:`/`sip:`, JSON backup không lộ password), mục 7 (Universal `arm64 + x86_64`, GitHub Actions, Gatekeeper guide, mock SIP server) đều được phủ đủ qua 9 Tasks.
- **Step scan:** Mỗi task đều có signature, đường dẫn file, câu lệnh kiểm chứng và kết quả mong đợi rõ ràng; không có dòng "TBD" hay "handle edge cases".
- **Type consistency:** Tên `SIPAccount`, `CallSession`, `SecretStore`, `DatabaseService`, `SIPTransportDriver`, `CallManager`, `AudioDeviceManager`, `RecordingService`, `RecordingFilenameFormatter`, `NetworkResilienceMonitor` nhất quán xuyên suốt tất cả các Tasks.
- **Review Focus:** Đủ 5 ca lỗi trọng yếu, mỗi ca đã được neo vào đúng task tương ứng (`Task 1`, `Task 2`, `Task 4`, `Task 5`).
