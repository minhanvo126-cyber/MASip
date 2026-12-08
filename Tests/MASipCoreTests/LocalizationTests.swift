import XCTest
@testable import MASipCore

final class LocalizationTests: XCTestCase {
    override func tearDown() {
        CoreL10n.setLanguage(.system)
        super.tearDown()
    }

    func testEnglishModeProducesCleanEnglishCoreStrings() {
        CoreL10n.setLanguage(.en)

        XCTAssertEqual(RegistrationState.idle.displayText, "Offline")
        XCTAssertEqual(RegistrationState.registering.displayText, "Registering...")
        XCTAssertEqual(RegistrationState.registered.displayText, "Online")
        XCTAssertEqual(RegistrationState.failed("Timeout").displayText, "Error: Timeout")

        XCTAssertEqual(SRTPMode.disabled.displayName, "Disabled")
        XCTAssertEqual(SRTPMode.optional.displayName, "Optional")
        XCTAssertEqual(SRTPMode.mandatory.displayName, "Mandatory")

        XCTAssertEqual(CallManagerError.noActiveAccount.errorDescription, "No active SIP account enabled to place the call.")
        XCTAssertEqual(DialPlanError.emptyNumber.errorDescription, "Phone number or SIP URI is invalid or empty.")
        XCTAssertEqual(SIPTransportError.notInitialized.errorDescription, "SIP engine is not initialized.")
        XCTAssertEqual(ConfigBackupError.invalidJSON.errorDescription, "Backup JSON file is invalid or corrupted.")
        XCTAssertEqual(CSVContactCodecError.emptyInput.errorDescription, "CSV file is empty.")
        XCTAssertEqual(DatabaseError.encodingFailed.errorDescription, "Unable to encode data to JSON for storage.")
        XCTAssertEqual(KeychainError.decodingFailed.errorDescription, "Unable to decode password from Keychain.")
    }

    func testVietnameseModeProducesCleanVietnameseCoreStrings() {
        CoreL10n.setLanguage(.vi)

        XCTAssertEqual(RegistrationState.idle.displayText, "Chưa đăng ký")
        XCTAssertEqual(RegistrationState.registering.displayText, "Đang kết nối...")
        XCTAssertEqual(RegistrationState.registered.displayText, "Trực tuyến")
        XCTAssertEqual(RegistrationState.failed("Timeout").displayText, "Lỗi: Timeout")

        XCTAssertEqual(SRTPMode.disabled.displayName, "Tắt (Disabled)")
        XCTAssertEqual(SRTPMode.optional.displayName, "Tùy chọn (Optional)")
        XCTAssertEqual(SRTPMode.mandatory.displayName, "Bắt buộc (Mandatory)")

        XCTAssertEqual(CallManagerError.noActiveAccount.errorDescription, "Chưa có tài khoản SIP nào đang bật để thực hiện cuộc gọi.")
        XCTAssertEqual(DialPlanError.emptyNumber.errorDescription, "Số điện thoại hoặc SIP URI không hợp lệ hoặc đang trống.")
        XCTAssertEqual(SIPTransportError.notInitialized.errorDescription, "Lõi SIP chưa được khởi tạo.")
        XCTAssertEqual(ConfigBackupError.invalidJSON.errorDescription, "Tệp sao lưu JSON không hợp lệ hoặc bị hỏng.")
        XCTAssertEqual(CSVContactCodecError.emptyInput.errorDescription, "Tệp CSV rỗng.")
        XCTAssertEqual(DatabaseError.encodingFailed.errorDescription, "Không thể mã hóa dữ liệu sang JSON để lưu trữ.")
        XCTAssertEqual(KeychainError.decodingFailed.errorDescription, "Không thể giải mã mật khẩu từ Keychain.")
    }
}
