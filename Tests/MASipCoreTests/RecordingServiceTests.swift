import XCTest
@testable import MASipCore

final class RecordingServiceTests: XCTestCase {
    func testRecordingFilenameSanitizesSpecialURICharacters() {
        let sanitized = RecordingFilenameFormatter.sanitize("sip:+84/901:234@pbx.vn*?<>")
        XCTAssertFalse(sanitized.contains("/"))
        XCTAssertFalse(sanitized.contains(":"))
        XCTAssertFalse(sanitized.contains("@"))
        XCTAssertFalse(sanitized.contains("*"))
        XCTAssertFalse(sanitized.contains("?"))
        XCTAssertFalse(sanitized.contains("<"))
        XCTAssertFalse(sanitized.contains(">"))
        XCTAssertFalse(sanitized.isEmpty)

        XCTAssertEqual(RecordingFilenameFormatter.sanitize("sip:///???"), "unknown")

        let date = ISO8601DateFormatter().date(from: "2026-12-08T03:30:00Z")!
        let incomingPath = RecordingFilenameFormatter.makeRelativePath(
            date: date,
            direction: .incoming,
            remoteNumber: "sip:+84/901@pbx.vn"
        )
        XCTAssertTrue(incomingPath.hasSuffix(".m4a"))
        XCTAssertTrue(incomingPath.contains("_in_"))
        XCTAssertFalse(incomingPath.contains("@"))
        XCTAssertFalse(incomingPath.contains(":"))

        let outgoingPath = RecordingFilenameFormatter.makeRelativePath(
            date: date,
            direction: .outgoing,
            remoteNumber: "0901234567"
        )
        XCTAssertTrue(outgoingPath.contains("_out_"))
        XCTAssertTrue(outgoingPath.hasSuffix(".m4a"))
    }

    @MainActor
    func testAutoRecordRespectsDisabledDefaultSetting() async throws {
        let driver = MockSIPTransportDriver()
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MASipRecordingTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        var settings = AppSettings()
        settings.recordingsDirectory = tempRoot.appendingPathComponent("Recordings", isDirectory: true).path
        let service = RecordingService(
            driver: driver,
            database: nil,
            tempDirectory: tempRoot.appendingPathComponent("TempRec", isDirectory: true)
        )

        XCTAssertFalse(settings.autoRecordEnabled)

        let call = CallSession(
            uuid: UUID(),
            callId: 1,
            accountId: UUID(),
            direction: .outgoing,
            remoteURI: "0901234567",
            remoteName: nil,
            state: .confirmed
        )

        try await service.startIfAutoRecordEnabled(for: call, settings: settings)
        XCTAssertTrue(service.activeRecorderCallUUIDs.isEmpty)
        XCTAssertTrue(driver.recordedCommands.isEmpty)

        settings.autoRecordEnabled = true
        try await service.startIfAutoRecordEnabled(for: call, settings: settings)
        XCTAssertEqual(service.activeRecorderCallUUIDs, [call.uuid])
        XCTAssertEqual(driver.recordedCommands.count, 1)
        if case let .startCallRecording(callId, filePath) = driver.recordedCommands.first {
            XCTAssertEqual(callId, 1)
            XCTAssertTrue(filePath.hasSuffix(".wav"))
        } else {
            XCTFail("Expected startCallRecording command")
        }
    }

    @MainActor
    func testToggleRecordingStartsAndStopsActiveRecorder() async throws {
        let driver = MockSIPTransportDriver()
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MASipRecordingTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        var settings = AppSettings()
        settings.recordingsDirectory = tempRoot.appendingPathComponent("Recordings", isDirectory: true).path
        let service = RecordingService(
            driver: driver,
            database: nil,
            tempDirectory: tempRoot.appendingPathComponent("TempRec", isDirectory: true)
        )

        let call = CallSession(
            uuid: UUID(),
            callId: 42,
            accountId: UUID(),
            direction: .incoming,
            remoteURI: "sip:0909888777@pbx.vn",
            remoteName: "Khách hàng A",
            state: .confirmed
        )

        try await service.toggleRecording(for: call, settings: settings)
        XCTAssertEqual(service.activeRecorderCallUUIDs, [call.uuid])

        try await service.toggleRecording(for: call, settings: settings)
        XCTAssertTrue(service.activeRecorderCallUUIDs.isEmpty)

        XCTAssertEqual(driver.recordedCommands.count, 2)
        if case let .startCallRecording(callId, _) = driver.recordedCommands[0] {
            XCTAssertEqual(callId, 42)
        } else {
            XCTFail("Expected startCallRecording as first command")
        }
        XCTAssertEqual(driver.recordedCommands[1], .stopCallRecording(recorderId: 1, callId: 42))
    }
}
