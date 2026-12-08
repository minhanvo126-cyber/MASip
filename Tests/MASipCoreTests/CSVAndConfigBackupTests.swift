import XCTest
@testable import MASipCore

final class CSVAndConfigBackupTests: XCTestCase {
    func testCSVImportSupportsMicroSIPAndMASipHeaders() throws {
        let csv = "Name,Number,Company,Notes\n\"Nguyễn An, CSKH\",0901234567,Vexere,\"VIP\"\n"
        let contacts = try CSVContactCodec.importCSV(csv)
        XCTAssertEqual(contacts.count, 1)
        XCTAssertEqual(contacts[0].name, "Nguyễn An, CSKH")
        XCTAssertEqual(contacts[0].primaryNumber, "0901234567")
        XCTAssertEqual(contacts[0].company, "Vexere")
        XCTAssertEqual(contacts[0].notes, "VIP")
    }

    func testCSVExportAndImportRoundTrip() throws {
        let original = [
            ContactEntry(
                name: "Nguyễn An, \"CSKH\"",
                primaryNumber: "0901234567",
                secondaryNumber: "105",
                company: "Công ty A",
                notes: "Dòng 1\nDòng 2"
            ),
            ContactEntry(
                name: "Bình",
                primaryNumber: "+84912345678"
            )
        ]

        let exported = CSVContactCodec.exportCSV(contacts: original)
        let imported = try CSVContactCodec.importCSV(exported)

        XCTAssertEqual(imported.count, 2)
        XCTAssertEqual(imported[0].name, original[0].name)
        XCTAssertEqual(imported[0].primaryNumber, original[0].primaryNumber)
        XCTAssertEqual(imported[0].secondaryNumber, original[0].secondaryNumber)
        XCTAssertEqual(imported[0].company, original[0].company)
        XCTAssertEqual(imported[0].notes, original[0].notes)
        XCTAssertEqual(imported[1].name, original[1].name)
        XCTAssertEqual(imported[1].primaryNumber, original[1].primaryNumber)
        XCTAssertNil(imported[1].secondaryNumber)
    }

    func testCSVImportVietnameseHeadersAndCRLF() throws {
        let csv = "\u{FEFF}Tên,Số điện thoại,Số phụ,Công ty,Ghi chú\r\nKhách VIP,0987654321,108,MA Corp,\"Gọi giờ hành chính\"\r\n"
        let contacts = try CSVContactCodec.importCSV(csv)
        XCTAssertEqual(contacts.count, 1)
        XCTAssertEqual(contacts[0].name, "Khách VIP")
        XCTAssertEqual(contacts[0].primaryNumber, "0987654321")
        XCTAssertEqual(contacts[0].secondaryNumber, "108")
        XCTAssertEqual(contacts[0].company, "MA Corp")
        XCTAssertEqual(contacts[0].notes, "Gọi giờ hành chính")
    }

    func testExportJSONStripsAllPasswords() throws {
        let acc = SIPAccount.cloudVNTemplate(name: "CSKH", server: "pbx.vn", domain: "pbx.vn", username: "101")
        let secretStore = InMemorySecretStore()
        try secretStore.savePassword("SuperSecretSIP#2026", forAccountId: acc.id)

        var settings = AppSettings()
        settings.autoRecordEnabled = true
        settings.alwaysOnTop = true

        let data = try ConfigBackupService.exportJSON(accounts: [acc], settings: settings)
        let jsonString = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(jsonString.contains("SuperSecretSIP#2026"))
        XCTAssertFalse(jsonString.lowercased().contains("\"password\""))

        let restored = try ConfigBackupService.importJSON(data)
        XCTAssertEqual(restored.accounts.first?.username, "101")
        XCTAssertEqual(restored.accounts.first?.id, acc.id)
        XCTAssertTrue(restored.settings.autoRecordEnabled)
        XCTAssertTrue(restored.settings.alwaysOnTop)
    }

    func testImportJSONRejectsUnsupportedVersion() throws {
        let envelope = ConfigBackupEnvelope(version: 99, exportedAt: Date(), accounts: [], settings: AppSettings())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(envelope)
        XCTAssertThrowsError(try ConfigBackupService.importJSON(data)) { error in
            XCTAssertEqual(error as? ConfigBackupError, .unsupportedVersion(99))
        }
    }
}
