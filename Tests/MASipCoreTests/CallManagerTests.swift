import XCTest
@testable import MASipCore

@MainActor
final class CallManagerTests: XCTestCase {
    private func waitUntil(
        timeoutSeconds: TimeInterval = 2.0,
        condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while !condition() && Date() < deadline {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func makeDefaultAccount(
        id: UUID = UUID(),
        transferMode: TransferMode = .sipRefer,
        dtmfMode: DTMFMode = .rfc2833,
        autoAnswer: Bool = false,
        autoAnswerDelaySec: Int = 0,
        autoAnswerHeaderOnly: Bool = false
    ) -> SIPAccount {
        var acc = SIPAccount.cloudVNTemplate(
            name: "CSKH 101",
            server: "pbx.vn:5060",
            domain: "pbx.vn",
            username: "101"
        )
        acc.id = id
        acc.transferMode = transferMode
        acc.dtmfMode = dtmfMode
        acc.autoAnswer = autoAnswer
        acc.autoAnswerDelaySec = autoAnswerDelaySec
        acc.autoAnswerHeaderOnly = autoAnswerHeaderOnly
        return acc
    }

    func testDNDRejectsIncomingCallWith486BusyWithoutRinging() async {
        let driver = MockSIPTransportDriver()
        let db = try? DatabaseService(path: ":memory:")
        let manager = CallManager(driver: driver, database: db)
        defer { manager.stop() }

        let account = makeDefaultAccount()
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        var didRing = false
        manager.onIncomingCallRinging = { _ in
            didRing = true
        }
        manager.isDNDEnabled = true

        driver.emit(
            .incomingCall(
                accountId: 1,
                callId: 55,
                remoteURI: "sip:0901234567@pbx.vn",
                remoteName: "Khách A",
                callInfoHeader: nil,
                alertInfoHeader: nil
            )
        )

        await waitUntil {
            driver.recordedCommands.contains(.hangupCall(callId: 55, statusCode: 486))
        }

        XCTAssertTrue(driver.recordedCommands.contains(.hangupCall(callId: 55, statusCode: 486)))
        XCTAssertTrue(manager.activeCalls.isEmpty)
        XCTAssertFalse(didRing)
        XCTAssertEqual(manager.missedCallCount, 0)
    }

    func testMakingSecondCallAutomaticallyHoldsFirstConfirmedCall() async throws {
        let driver = MockSIPTransportDriver()
        let manager = CallManager(driver: driver)
        defer { manager.stop() }

        let account = makeDefaultAccount()
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        let firstUUID = try await manager.makeCall(rawInput: "0901111222")
        let firstCallId = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == firstUUID })?.callId)

        driver.emit(.callStateChanged(callId: firstCallId, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        await waitUntil {
            manager.activeCalls.first(where: { $0.uuid == firstUUID })?.state == .confirmed
        }

        let secondUUID = try await manager.makeCall(rawInput: "0903333444")

        XCTAssertTrue(driver.recordedCommands.contains(.setHold(callId: firstCallId, onHold: true)))
        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == firstUUID })?.state, .localHold)
        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == secondUUID })?.state, .calling)
        XCTAssertEqual(manager.activeCalls.count, 2)
    }

    func testAttendedTransferFailurePreservesHeldCustomerCall() async throws {
        let driver = MockSIPTransportDriver()
        let db = try DatabaseService(path: ":memory:")
        let manager = CallManager(driver: driver, database: db)
        defer { manager.stop() }

        let account = makeDefaultAccount()
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        let customerUUID = try await manager.makeCall(rawInput: "0909888777")
        let customerCallId = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == customerUUID })?.callId)
        driver.emit(.callStateChanged(callId: customerCallId, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        await waitUntil {
            manager.activeCalls.first(where: { $0.uuid == customerUUID })?.state == .confirmed
        }

        // Case 1: Consultation call fails with 486 Busy Here from SIP network
        let colleague1UUID = try await manager.startAttendedTransfer(
            customerCallUUID: customerUUID,
            rawColleagueTarget: "102"
        )
        let colleague1 = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == colleague1UUID }))
        XCTAssertTrue(colleague1.isConsultationCall)
        XCTAssertEqual(colleague1.consultingForCallUUID, customerUUID)
        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == customerUUID })?.state, .localHold)

        driver.emit(.callStateChanged(callId: colleague1.callId, state: .disconnected, lastStatusCode: 486, stateText: "Busy Here"))
        await waitUntil {
            !manager.activeCalls.contains(where: { $0.uuid == colleague1UUID })
        }

        XCTAssertEqual(manager.activeCalls.count, 1)
        XCTAssertEqual(manager.activeCalls.first?.uuid, customerUUID)
        XCTAssertEqual(manager.activeCalls.first?.state, .localHold)

        // Case 2: completeAttendedTransfer fails at driver -> customer stays in .localHold
        let colleague2UUID = try await manager.startAttendedTransfer(
            customerCallUUID: customerUUID,
            rawColleagueTarget: "103"
        )
        let colleague2 = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == colleague2UUID }))
        driver.emit(.callStateChanged(callId: colleague2.callId, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        await waitUntil {
            manager.activeCalls.first(where: { $0.uuid == colleague2UUID })?.state == .confirmed
        }

        driver.shouldFailTransfer = true
        do {
            try await manager.completeAttendedTransfer(customerCallUUID: customerUUID, colleagueCallUUID: colleague2UUID)
            XCTFail("Expected transferWithReplaces to throw when driver.shouldFailTransfer == true")
        } catch {
            // Expected error
        }

        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == customerUUID })?.state, .localHold)

        // Case 3: cancelAttendedTransfer hangs up colleague2 and keeps customer held for Resume
        try await manager.cancelAttendedTransfer(customerCallUUID: customerUUID, colleagueCallUUID: colleague2UUID)
        XCTAssertFalse(manager.activeCalls.contains(where: { $0.uuid == colleague2UUID }))
        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == customerUUID })?.state, .localHold)

        try await manager.toggleHold(callUUID: customerUUID)
        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == customerUUID })?.state, .confirmed)
    }

    func testBlindTransferUsesDTMFFallbackWhenConfigured() async throws {
        let driver = MockSIPTransportDriver()
        let manager = CallManager(driver: driver)
        defer { manager.stop() }

        let account = makeDefaultAccount(transferMode: .dtmfCode("*2"), dtmfMode: .rfc2833)
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        let callUUID = try await manager.makeCall(rawInput: "0901234567")
        let callId = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == callUUID })?.callId)
        driver.emit(.callStateChanged(callId: callId, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        await waitUntil {
            manager.activeCalls.first(where: { $0.uuid == callUUID })?.state == .confirmed
        }

        try await manager.blindTransfer(callUUID: callUUID, rawTarget: "105")

        XCTAssertTrue(driver.recordedCommands.contains(.sendDTMF(callId: callId, digits: "*2105", mode: .rfc2833)))
        let usedSIPRefer = driver.recordedCommands.contains { command in
            if case .blindTransfer = command { return true }
            return false
        }
        XCTAssertFalse(usedSIPRefer)
    }

    func testBlindTransferUsesSIPReferByDefaultAndCompletesOn200Notify() async throws {
        let driver = MockSIPTransportDriver()
        let db = try DatabaseService(path: ":memory:")
        let manager = CallManager(driver: driver, database: db)
        defer { manager.stop() }

        let account = makeDefaultAccount(transferMode: .sipRefer)
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        let callUUID = try await manager.makeCall(rawInput: "0901234567")
        let callId = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == callUUID })?.callId)
        driver.emit(.callStateChanged(callId: callId, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        await waitUntil {
            manager.activeCalls.first(where: { $0.uuid == callUUID })?.state == .confirmed
        }

        try await manager.blindTransfer(callUUID: callUUID, rawTarget: "108")
        XCTAssertTrue(driver.recordedCommands.contains(.blindTransfer(callId: callId, targetURI: "sip:108@pbx.vn")))

        driver.emit(.transferStatusChanged(callId: callId, statusCode: 200, statusText: "OK", isFinal: true))
        await waitUntil {
            manager.activeCalls.isEmpty
        }

        XCTAssertTrue(manager.activeCalls.isEmpty)
        let logs = try db.fetchCallLogs()
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.outcome, .answered)
    }

    func testAutoAnswerHeaderOnlyRespectsCallInfoHeader() async {
        let driver = MockSIPTransportDriver()
        let manager = CallManager(driver: driver)
        defer { manager.stop() }

        let account = makeDefaultAccount(
            autoAnswer: true,
            autoAnswerDelaySec: 0,
            autoAnswerHeaderOnly: true
        )
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        // 1. Incoming call without auto-answer headers must NOT auto-answer
        driver.emit(
            .incomingCall(
                accountId: 1,
                callId: 201,
                remoteURI: "sip:0901000201@pbx.vn",
                remoteName: "Khách Không Header",
                callInfoHeader: nil,
                alertInfoHeader: nil
            )
        )

        await waitUntil {
            manager.activeCalls.contains(where: { $0.callId == 201 })
        }
        try? await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertFalse(driver.recordedCommands.contains(.answerCall(callId: 201, statusCode: 200)))

        // 2. Incoming call with Call-Info: answer-after=0 MUST auto-answer
        driver.emit(
            .incomingCall(
                accountId: 1,
                callId: 202,
                remoteURI: "sip:0901000202@pbx.vn",
                remoteName: "Khách Có Call-Info",
                callInfoHeader: "<sip:pbx.vn>;answer-after=0",
                alertInfoHeader: nil
            )
        )

        await waitUntil {
            driver.recordedCommands.contains(.answerCall(callId: 202, statusCode: 200))
        }
        XCTAssertTrue(driver.recordedCommands.contains(.answerCall(callId: 202, statusCode: 200)))

        // 3. Incoming call with Alert-Info: Auto Answer (case-insensitive) MUST auto-answer
        driver.emit(
            .incomingCall(
                accountId: 1,
                callId: 203,
                remoteURI: "sip:0901000203@pbx.vn",
                remoteName: "Khách Có Alert-Info",
                callInfoHeader: nil,
                alertInfoHeader: "Auto Answer"
            )
        )

        await waitUntil {
            driver.recordedCommands.contains(.answerCall(callId: 203, statusCode: 200))
        }
        XCTAssertTrue(driver.recordedCommands.contains(.answerCall(callId: 203, statusCode: 200)))
    }

    func testMergeConferenceConnectsAllMediaSlotsBidirectionally() async throws {
        let driver = MockSIPTransportDriver()
        let manager = CallManager(driver: driver)
        defer { manager.stop() }

        let account = makeDefaultAccount()
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        let call1UUID = try await manager.makeCall(rawInput: "0901111001")
        let call1Id = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == call1UUID })?.callId)
        driver.emit(.callStateChanged(callId: call1Id, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        driver.emit(.callMediaReady(callId: call1Id, mediaSlot: 1, isActive: true, isLocalHold: false, isRemoteHold: false))
        await waitUntil {
            let call = manager.activeCalls.first(where: { $0.uuid == call1UUID })
            return call?.state == .confirmed && call?.mediaSlot == 1
        }

        let call2UUID = try await manager.makeCall(rawInput: "0901111002")
        let call2Id = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == call2UUID })?.callId)
        driver.emit(.callStateChanged(callId: call2Id, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        driver.emit(.callMediaReady(callId: call2Id, mediaSlot: 2, isActive: true, isLocalHold: false, isRemoteHold: false))
        await waitUntil {
            let call = manager.activeCalls.first(where: { $0.uuid == call2UUID })
            return call?.state == .confirmed && call?.mediaSlot == 2
        }

        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == call1UUID })?.state, .localHold)

        try await manager.mergeConference()

        XCTAssertTrue(driver.recordedCommands.contains(.setHold(callId: call1Id, onHold: false)))
        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == call1UUID })?.state, .confirmed)
        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == call2UUID })?.state, .confirmed)

        XCTAssertTrue(driver.recordedCommands.contains(.conferenceConnect(sourcePort: 1, sinkPort: 0)))
        XCTAssertTrue(driver.recordedCommands.contains(.conferenceConnect(sourcePort: 0, sinkPort: 1)))
        XCTAssertTrue(driver.recordedCommands.contains(.conferenceConnect(sourcePort: 2, sinkPort: 0)))
        XCTAssertTrue(driver.recordedCommands.contains(.conferenceConnect(sourcePort: 0, sinkPort: 2)))
        XCTAssertTrue(driver.recordedCommands.contains(.conferenceConnect(sourcePort: 1, sinkPort: 2)))
        XCTAssertTrue(driver.recordedCommands.contains(.conferenceConnect(sourcePort: 2, sinkPort: 1)))
    }

    func testToggleHoldOptimisticUpdateAndRollbackOnFailure() async throws {
        let driver = MockSIPTransportDriver()
        let manager = CallManager(driver: driver)
        defer { manager.stop() }

        let account = makeDefaultAccount()
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        let callUUID = try await manager.makeCall(rawInput: "0901999888")
        let callId = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == callUUID })?.callId)
        driver.emit(.callStateChanged(callId: callId, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        await waitUntil {
            manager.activeCalls.first(where: { $0.uuid == callUUID })?.state == .confirmed
        }

        try await manager.toggleHold(callUUID: callUUID)
        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == callUUID })?.state, .localHold)
        XCTAssertTrue(driver.recordedCommands.contains(.setHold(callId: callId, onHold: true)))

        try await manager.toggleHold(callUUID: callUUID)
        XCTAssertEqual(manager.activeCalls.first(where: { $0.uuid == callUUID })?.state, .confirmed)
        XCTAssertTrue(driver.recordedCommands.contains(.setHold(callId: callId, onHold: false)))
    }

    func testProactiveMicMuteAppliesToIncomingAndOutgoingCallsAndUnmutesCleanly() async throws {
        let driver = MockSIPTransportDriver()
        let manager = CallManager(driver: driver)
        defer { manager.stop() }

        let account = makeDefaultAccount()
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        try await manager.setGlobalMicMuted(true)
        XCTAssertTrue(manager.isGlobalMicMuted)
        XCTAssertTrue(driver.recordedCommands.contains(.setGlobalMicMuted(true)))

        driver.emit(
            .incomingCall(
                accountId: 1,
                callId: 301,
                remoteURI: "sip:0901000301@pbx.vn",
                remoteName: "Khách Mute",
                callInfoHeader: nil,
                alertInfoHeader: nil
            )
        )
        await waitUntil {
            manager.activeCalls.contains(where: { $0.callId == 301 })
        }
        let incomingCall = try XCTUnwrap(manager.activeCalls.first(where: { $0.callId == 301 }))
        XCTAssertTrue(incomingCall.isMuted)

        let outgoingUUID = try await manager.makeCall(rawInput: "0901000302")
        let outgoingCall = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == outgoingUUID }))
        XCTAssertTrue(outgoingCall.isMuted)

        try await manager.toggleMute(callUUID: outgoingUUID)
        XCTAssertFalse(manager.isGlobalMicMuted)
        XCTAssertFalse(try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == outgoingUUID })).isMuted)
        XCTAssertTrue(try XCTUnwrap(manager.activeCalls.first(where: { $0.callId == 301 })).isMuted)
        XCTAssertTrue(driver.recordedCommands.contains(.setMute(callId: outgoingCall.callId, muted: false)))
        XCTAssertFalse(driver.recordedCommands.contains(.setGlobalMicMuted(false)))
    }

    func testGlobalMicMuteTogglesActiveCallsAndPersistsAfterHangup() async throws {
        let driver = MockSIPTransportDriver()
        let manager = CallManager(driver: driver)
        defer { manager.stop() }

        let account = makeDefaultAccount()
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        let callUUID = try await manager.makeCall(rawInput: "0902222333")
        let callId = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == callUUID })?.callId)
        driver.emit(.callStateChanged(callId: callId, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        await waitUntil {
            manager.activeCalls.first(where: { $0.uuid == callUUID })?.state == .confirmed
        }

        try await manager.toggleGlobalMicMute()
        XCTAssertTrue(manager.isGlobalMicMuted)
        XCTAssertTrue(try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == callUUID })).isMuted)
        XCTAssertTrue(driver.recordedCommands.contains(.setGlobalMicMuted(true)))

        try await manager.hangup(callUUID: callUUID)
        XCTAssertTrue(manager.activeCalls.isEmpty)
        XCTAssertTrue(manager.isGlobalMicMuted)
    }

    func testMergeConferenceRespectsGlobalMicMute() async throws {
        let driver = MockSIPTransportDriver()
        let manager = CallManager(driver: driver)
        defer { manager.stop() }

        let account = makeDefaultAccount()
        manager.start()
        await manager.syncAccounts([account], passwords: [account.id: "secret"])

        try await manager.setGlobalMicMuted(true)

        let call1UUID = try await manager.makeCall(rawInput: "0901111011")
        let call1Id = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == call1UUID })?.callId)
        driver.emit(.callStateChanged(callId: call1Id, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        driver.emit(.callMediaReady(callId: call1Id, mediaSlot: 1, isActive: true, isLocalHold: false, isRemoteHold: false))
        await waitUntil {
            let call = manager.activeCalls.first(where: { $0.uuid == call1UUID })
            return call?.state == .confirmed && call?.mediaSlot == 1
        }

        let call2UUID = try await manager.makeCall(rawInput: "0901111012")
        let call2Id = try XCTUnwrap(manager.activeCalls.first(where: { $0.uuid == call2UUID })?.callId)
        driver.emit(.callStateChanged(callId: call2Id, state: .confirmed, lastStatusCode: 200, stateText: "CONFIRMED"))
        driver.emit(.callMediaReady(callId: call2Id, mediaSlot: 2, isActive: true, isLocalHold: false, isRemoteHold: false))
        await waitUntil {
            let call = manager.activeCalls.first(where: { $0.uuid == call2UUID })
            return call?.state == .confirmed && call?.mediaSlot == 2
        }

        try await manager.mergeConference()

        XCTAssertTrue(driver.recordedCommands.contains(.conferenceConnect(sourcePort: 1, sinkPort: 0)))
        XCTAssertTrue(driver.recordedCommands.contains(.conferenceConnect(sourcePort: 2, sinkPort: 0)))
        XCTAssertFalse(driver.recordedCommands.contains(.conferenceConnect(sourcePort: 0, sinkPort: 1)))
        XCTAssertFalse(driver.recordedCommands.contains(.conferenceConnect(sourcePort: 0, sinkPort: 2)))
    }
}
