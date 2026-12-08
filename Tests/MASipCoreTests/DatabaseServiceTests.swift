import XCTest
@testable import MASipCore

final class DatabaseServiceTests: XCTestCase {
    func testAccountCallLogContactAndSettingsCRUD() throws {
        let db = try DatabaseService(path: ":memory:")
        let acc = SIPAccount.cloudVNTemplate(name: "Line 1", server: "pbx.vn", domain: "pbx.vn", username: "101")
        try db.upsertAccount(acc)
        XCTAssertEqual(try db.fetchAccounts().map(\.id), [acc.id])

        let log = CallLogEntry(
            id: UUID(),
            accountId: acc.id,
            direction: .missed,
            remoteURI: "0901234567",
            remoteName: "Khách A",
            startedAt: Date(),
            durationSec: 0,
            sipStatusCode: 486,
            note: "",
            recordingPath: nil
        )
        try db.insertCallLog(log)
        try db.updateCallNote(callId: log.id, note: "Gọi lại chiều")
        try db.updateRecordingPath(callId: log.id, path: "/tmp/rec.m4a")
        let missed = try db.fetchCallLogs(filterMissedOnly: true, search: "Khách", limit: 50)
        XCTAssertEqual(missed.count, 1)
        XCTAssertEqual(missed.first?.note, "Gọi lại chiều")
        XCTAssertEqual(missed.first?.recordingPath, "/tmp/rec.m4a")

        let contact = ContactEntry(
            name: "Nguyễn Văn A",
            primaryNumber: "0901234567",
            secondaryNumber: "105",
            company: "CSKH",
            notes: "Khách VIP"
        )
        try db.upsertContact(contact)
        XCTAssertEqual(try db.searchContacts(query: "Nguyễn").map(\.id), [contact.id])

        var settings = AppSettings()
        settings.autoRecordEnabled = true
        try db.saveSettings(settings)
        XCTAssertTrue(try db.loadSettings().autoRecordEnabled)
    }

    func testDeleteAccountAndSearchContacts() throws {
        let db = try DatabaseService(path: ":memory:")
        let acc1 = SIPAccount.cloudVNTemplate(name: "Line 1", server: "pbx1.vn", domain: "pbx1.vn", username: "101")
        let acc2 = SIPAccount.cloudVNTemplate(name: "Line 2", server: "pbx2.vn", domain: "pbx2.vn", username: "102")
        try db.upsertAccount(acc1)
        try db.upsertAccount(acc2)
        XCTAssertEqual(try db.fetchAccounts().count, 2)

        try db.deleteAccount(id: acc1.id)
        let remainingAccounts = try db.fetchAccounts()
        XCTAssertEqual(remainingAccounts.map(\.id), [acc2.id])

        let c1 = ContactEntry(name: "Trần Thị B", primaryNumber: "0912345678", company: "Vexere", notes: "Đối tác")
        let c2 = ContactEntry(name: "Lê Văn C", primaryNumber: "0988777666", secondaryNumber: "202", company: "Kỹ thuật")
        try db.upsertContact(c1)
        try db.upsertContact(c2)

        XCTAssertEqual(try db.searchContacts(query: "").count, 2)
        XCTAssertEqual(try db.searchContacts(query: "trần").map(\.id), [c1.id])
        XCTAssertEqual(try db.searchContacts(query: "202").map(\.id), [c2.id])
        XCTAssertEqual(try db.searchContacts(query: "Đối tác").map(\.id), [c1.id])

        try db.deleteContact(id: c1.id)
        XCTAssertEqual(try db.searchContacts(query: "").map(\.id), [c2.id])
    }

    func testCallLogFilteringDeletionAndClear() throws {
        let db = try DatabaseService(path: ":memory:")
        let accId = UUID()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let answered = CallLogEntry(
            accountId: accId,
            direction: .outgoing,
            outcome: .answered,
            remoteURI: "0909000111",
            remoteName: "Anh Minh",
            startedAt: t0,
            durationSec: 120,
            sipStatusCode: 200
        )
        let missed = CallLogEntry(
            accountId: accId,
            direction: .incoming,
            outcome: .missed,
            remoteURI: "0909000222",
            remoteName: "Chị Lan",
            startedAt: t0.addingTimeInterval(60),
            durationSec: 0,
            sipStatusCode: 487
        )

        try db.insertCallLog(answered)
        try db.insertCallLog(missed)

        let all = try db.fetchCallLogs(filterMissedOnly: false, search: "", limit: 50)
        XCTAssertEqual(all.map(\.id), [missed.id, answered.id])

        let onlyMissed = try db.fetchCallLogs(filterMissedOnly: true, search: "lan", limit: 50)
        XCTAssertEqual(onlyMissed.map(\.id), [missed.id])

        try db.deleteCallLog(id: missed.id)
        XCTAssertEqual(try db.fetchCallLogs(filterMissedOnly: false, search: "", limit: 50).map(\.id), [answered.id])

        try db.clearCallLogs()
        XCTAssertTrue(try db.fetchCallLogs(filterMissedOnly: false, search: "", limit: 50).isEmpty)
    }

    func testInMemorySecretStoreCRUD() throws {
        let store = InMemorySecretStore()
        let id = UUID()
        XCTAssertNil(try store.loadPassword(forAccountId: id))
        try store.savePassword("Secret#123", forAccountId: id)
        XCTAssertEqual(try store.loadPassword(forAccountId: id), "Secret#123")
        try store.deletePassword(forAccountId: id)
        XCTAssertNil(try store.loadPassword(forAccountId: id))
    }

    func testAppSettingsBackwardCompatibilityLoadsDefaultVXRQueues() throws {
        let legacyJSON = """
        {
            "autoRecordEnabled": true,
            "keepOriginalWav": false,
            "recordingsDirectory": "/tmp/rec",
            "aecEnabled": true,
            "singleCallBeepEnabled": true,
            "alwaysOnTop": false,
            "codecOrder": ["PCMA/8000", "PCMU/8000"],
            "disabledCodecs": []
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.autoRecordEnabled)
        XCTAssertEqual(decoded.quickTransferQueues.count, 6)
        XCTAssertEqual(decoded.quickTransferQueues.first?.id, "99001")
        XCTAssertEqual(decoded.quickTransferQueues.first?.name, "VXR Booking")
        XCTAssertEqual(decoded.quickTransferQueues.last?.id, "90075")
        XCTAssertEqual(decoded.quickTransferQueues.last?.name, "VXR Booking BPO")
    }
}
