import Combine
import Foundation

public enum CallManagerError: Error, LocalizedError, Equatable, Sendable {
    case maxLinesReached(limit: Int)
    case noActiveAccount
    case accountNotRegisteredInDriver(UUID)
    case callNotFound(UUID)
    case invalidCallState(String)
    case transferTargetEmpty
    case conferenceRequiresMultipleCalls
    case conferenceMediaUnavailable

    public var errorDescription: String? {
        switch self {
        case .maxLinesReached(let limit):
            return CoreL10n.t(
                "Maximum limit of \(limit) concurrent calls reached.",
                vi: "Đã đạt giới hạn tối đa \(limit) cuộc gọi đồng thời."
            )
        case .noActiveAccount:
            return CoreL10n.t(
                "No active SIP account enabled to place the call.",
                vi: "Chưa có tài khoản SIP nào đang bật để thực hiện cuộc gọi."
            )
        case .accountNotRegisteredInDriver:
            return CoreL10n.t(
                "SIP account is not synced with the voice engine yet.",
                vi: "Tài khoản SIP chưa được đồng bộ vào lõi thoại."
            )
        case .callNotFound:
            return CoreL10n.t(
                "Matching active call not found.",
                vi: "Không tìm thấy cuộc gọi tương ứng."
            )
        case .invalidCallState(let message):
            return message
        case .transferTargetEmpty:
            return CoreL10n.t(
                "Transfer extension or SIP URI is empty.",
                vi: "Số máy nhánh hoặc SIP URI chuyển cuộc gọi đang trống."
            )
        case .conferenceRequiresMultipleCalls:
            return CoreL10n.t(
                "At least 2 active calls are required to merge into conference.",
                vi: "Cần ít nhất 2 cuộc gọi đang hoạt động để gộp hội nghị."
            )
        case .conferenceMediaUnavailable:
            return CoreL10n.t(
                "Audio streams are not ready yet for conference merge.",
                vi: "Luồng âm thanh của các cuộc gọi chưa sẵn sàng để gộp hội nghị."
            )
        }
    }
}

@MainActor
public final class CallManager: ObservableObject {
    public nonisolated static let maxConcurrentCalls = 8

    @Published public private(set) var activeCalls: [CallSession] = []
    @Published public private(set) var registrationStates: [UUID: RegistrationState] = [:]
    @Published public var isDNDEnabled: Bool = false
    @Published public private(set) var isGlobalMicMuted: Bool = false
    @Published public var activeAccountId: UUID?
    @Published public private(set) var missedCallCount: Int = 0
    @Published public private(set) var lastCallErrorMessage: String?

    public var onCallConfirmed: ((CallSession) -> Void)?
    public var onCallEnded: ((CallSession, CallLogEntry) -> Void)?
    public var onIncomingCallRinging: ((CallSession) -> Void)?
    public var onStopRinging: ((UUID) -> Void)?

    private let driver: SIPTransportDriver
    private let database: DatabaseService?
    private let maxLines: Int

    private var accountsById: [UUID: SIPAccount] = [:]
    private var driverAccountIdByUUID: [UUID: Int32] = [:]
    private var uuidByDriverAccountId: [Int32: UUID] = [:]

    private var eventTask: Task<Void, Never>?
    private var autoAnswerTasks: [UUID: Task<Void, Never>] = [:]
    private var dndRejectedCallIds: Set<Int32> = []
    private var lastStatusCodeByCallUUID: [UUID: Int32] = [:]
    private var pendingBlindTransferUUIDs: Set<UUID> = []
    private var pendingAttendedTransfers: [Int32: (customerUUID: UUID, colleagueUUID: UUID)] = [:]
    private var inFlightHoldCallUUIDs: Set<UUID> = []

    public init(
        driver: SIPTransportDriver,
        database: DatabaseService? = nil,
        maxLines: Int = CallManager.maxConcurrentCalls
    ) {
        self.driver = driver
        self.database = database
        self.maxLines = max(1, maxLines)
    }

    public func start() {
        guard eventTask == nil else { return }
        let stream = driver.events
        eventTask = Task { [weak self] in
            for await event in stream {
                if Task.isCancelled { break }
                await self?.handle(event)
            }
        }
    }

    public func stop() {
        eventTask?.cancel()
        eventTask = nil
        for task in autoAnswerTasks.values {
            task.cancel()
        }
        autoAnswerTasks.removeAll()
    }

    public func account(for id: UUID) -> SIPAccount? {
        accountsById[id]
    }

    public func setRecordingState(_ isRecording: Bool, for callUUID: UUID) {
        guard let index = activeCalls.firstIndex(where: { $0.uuid == callUUID }) else {
            return
        }
        activeCalls[index].isRecording = isRecording
    }

    public func resetMissedCallCount() {
        missedCallCount = 0
    }

    public func updateAccountSettingsLocally(_ account: SIPAccount) {
        accountsById[account.id] = account
    }

    public func syncAccounts(_ accounts: [SIPAccount], passwords: [UUID: String]) async {
        let previousAccounts = accountsById
        accountsById = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })

        let enabledIDs = Set(accounts.filter(\.isEnabled).map(\.id))

        for (uuid, driverId) in Array(driverAccountIdByUUID) {
            let shouldRemove: Bool
            if !enabledIDs.contains(uuid) {
                shouldRemove = true
            } else if let prev = previousAccounts[uuid],
                      let next = accountsById[uuid],
                      Self.driverConfigChanged(from: prev, to: next) {
                shouldRemove = true
            } else {
                shouldRemove = false
            }

            if shouldRemove {
                try? await driver.removeAccount(driverAccountId: driverId)
                driverAccountIdByUUID.removeValue(forKey: uuid)
                uuidByDriverAccountId.removeValue(forKey: driverId)
                if !enabledIDs.contains(uuid) {
                    registrationStates.removeValue(forKey: uuid)
                }
            }
        }

        for account in accounts where account.isEnabled {
            if driverAccountIdByUUID[account.id] != nil {
                continue
            }

            registrationStates[account.id] = .registering
            do {
                let password = passwords[account.id] ?? ""
                let driverId = try await driver.addAccount(account, password: password)
                driverAccountIdByUUID[account.id] = driverId
                uuidByDriverAccountId[driverId] = account.id
            } catch {
                registrationStates[account.id] = .failed(error.localizedDescription)
                lastCallErrorMessage = error.localizedDescription
            }
        }

        if let currentId = activeAccountId, enabledIDs.contains(currentId) {
            return
        }

        activeAccountId = accounts.first(where: { $0.isEnabled && $0.isDefault })?.id
            ?? accounts.first(where: { $0.isEnabled })?.id
    }

    public func makeCall(rawInput: String) async throws -> UUID {
        guard activeCalls.count < maxLines else {
            let error = CallManagerError.maxLinesReached(limit: maxLines)
            lastCallErrorMessage = error.localizedDescription
            throw error
        }

        guard let accountId = activeAccountId,
              let account = accountsById[accountId],
              account.isEnabled else {
            let error = CallManagerError.noActiveAccount
            lastCallErrorMessage = error.localizedDescription
            throw error
        }

        guard let driverAccountId = driverAccountIdByUUID[accountId] else {
            let error = CallManagerError.accountNotRegisteredInDriver(accountId)
            lastCallErrorMessage = error.localizedDescription
            throw error
        }

        let targetURI = try DialPlan.buildTargetURI(rawInput: rawInput, account: account)
        try await holdConfirmedCalls(except: nil)

        do {
            let callId = try await driver.makeCall(driverAccountId: driverAccountId, targetURI: targetURI)
            let session = CallSession(
                uuid: UUID(),
                callId: callId,
                accountId: accountId,
                direction: .outgoing,
                remoteURI: targetURI,
                remoteName: lookupContactName(rawInput: rawInput, targetURI: targetURI),
                state: .calling,
                isMuted: isGlobalMicMuted,
                startTime: Date()
            )
            activeCalls.append(session)
            lastCallErrorMessage = nil
            return session.uuid
        } catch {
            lastCallErrorMessage = error.localizedDescription
            throw error
        }
    }

    public func answer(callUUID: UUID, isAutoAnswer: Bool = false) async throws {
        guard let index = activeCalls.firstIndex(where: { $0.uuid == callUUID }) else {
            throw CallManagerError.callNotFound(callUUID)
        }

        autoAnswerTasks[callUUID]?.cancel()
        autoAnswerTasks.removeValue(forKey: callUUID)
        onStopRinging?(callUUID)

        if isAutoAnswer {
            activeCalls[index].autoAnswerRequested = true
        }

        try await holdConfirmedCalls(except: callUUID)

        guard let refreshedIndex = activeCalls.firstIndex(where: { $0.uuid == callUUID }) else {
            throw CallManagerError.callNotFound(callUUID)
        }

        do {
            try await driver.answerCall(callId: activeCalls[refreshedIndex].callId, statusCode: 200)
            lastCallErrorMessage = nil
        } catch {
            lastCallErrorMessage = error.localizedDescription
            throw error
        }
    }

    public func hangup(callUUID: UUID, statusCode: Int32 = 0) async throws {
        guard let index = activeCalls.firstIndex(where: { $0.uuid == callUUID }) else {
            throw CallManagerError.callNotFound(callUUID)
        }

        autoAnswerTasks[callUUID]?.cancel()
        autoAnswerTasks.removeValue(forKey: callUUID)
        onStopRinging?(callUUID)

        let callId = activeCalls[index].callId
        do {
            try await driver.hangupCall(callId: callId, statusCode: statusCode)
            if let currentIndex = activeCalls.firstIndex(where: { $0.uuid == callUUID }) {
                finalizeDisconnectedCall(at: currentIndex, sipStatusCode: Int(statusCode))
            }
            lastCallErrorMessage = nil
        } catch {
            lastCallErrorMessage = error.localizedDescription
            throw error
        }
    }

    public func toggleHold(callUUID: UUID) async throws {
        guard !inFlightHoldCallUUIDs.contains(callUUID) else { return }
        guard let index = activeCalls.firstIndex(where: { $0.uuid == callUUID }) else {
            throw CallManagerError.callNotFound(callUUID)
        }

        let currentState = activeCalls[index].state
        let callId = activeCalls[index].callId

        switch currentState {
        case .confirmed:
            inFlightHoldCallUUIDs.insert(callUUID)
            defer { inFlightHoldCallUUIDs.remove(callUUID) }
            activeCalls[index].state = .localHold
            do {
                try await driver.setHold(callId: callId, onHold: true)
            } catch {
                if let idx = activeCalls.firstIndex(where: { $0.uuid == callUUID }),
                   activeCalls[idx].state == .localHold {
                    activeCalls[idx].state = .confirmed
                }
                throw error
            }
        case .localHold:
            inFlightHoldCallUUIDs.insert(callUUID)
            defer { inFlightHoldCallUUIDs.remove(callUUID) }
            activeCalls[index].state = .confirmed
            do {
                try await holdConfirmedCalls(except: callUUID)
                try await driver.setHold(callId: callId, onHold: false)
            } catch {
                if let idx = activeCalls.firstIndex(where: { $0.uuid == callUUID }),
                   activeCalls[idx].state == .confirmed {
                    activeCalls[idx].state = .localHold
                }
                throw error
            }
        default:
            throw CallManagerError.invalidCallState(
                CoreL10n.t(
                    "Call is not currently in a holdable or resumable state.",
                    vi: "Cuộc gọi hiện không ở trạng thái có thể giữ hoặc tiếp tục."
                )
            )
        }
    }

    public func setGlobalMicMuted(_ muted: Bool) async throws {
        let previousGlobal = isGlobalMicMuted
        let previousCallMuteStates = Dictionary(
            activeCalls.map { ($0.uuid, $0.isMuted) },
            uniquingKeysWith: { _, latest in latest }
        )

        isGlobalMicMuted = muted
        for idx in activeCalls.indices where activeCalls[idx].state != .disconnected {
            activeCalls[idx].isMuted = muted
        }

        do {
            try await driver.setGlobalMicMuted(muted)
        } catch {
            isGlobalMicMuted = previousGlobal
            for idx in activeCalls.indices {
                if let prev = previousCallMuteStates[activeCalls[idx].uuid] {
                    activeCalls[idx].isMuted = prev
                }
            }
            throw error
        }
    }

    public func toggleGlobalMicMute() async throws {
        try await setGlobalMicMuted(!isGlobalMicMuted)
    }

    public func toggleMute(callUUID: UUID) async throws {
        guard let index = activeCalls.firstIndex(where: { $0.uuid == callUUID }) else {
            throw CallManagerError.callNotFound(callUUID)
        }

        let previousMuted = activeCalls[index].isMuted
        let previousGlobal = isGlobalMicMuted
        let nextMuted = !previousMuted
        let callId = activeCalls[index].callId
        activeCalls[index].isMuted = nextMuted
        if !nextMuted && isGlobalMicMuted {
            isGlobalMicMuted = false
        }

        do {
            try await driver.setMute(callId: callId, muted: nextMuted)
        } catch {
            if let refreshedIndex = activeCalls.firstIndex(where: { $0.uuid == callUUID }) {
                activeCalls[refreshedIndex].isMuted = previousMuted
            }
            isGlobalMicMuted = previousGlobal
            throw error
        }
    }

    public func sendDTMF(digit: Character, callUUID: UUID) async throws {
        guard let call = activeCalls.first(where: { $0.uuid == callUUID }) else {
            throw CallManagerError.callNotFound(callUUID)
        }

        let mode = accountsById[call.accountId]?.dtmfMode ?? .rfc2833
        try await driver.sendDTMF(callId: call.callId, digits: String(digit), mode: mode)
    }

    public func blindTransfer(callUUID: UUID, rawTarget: String) async throws {
        guard let call = activeCalls.first(where: { $0.uuid == callUUID }) else {
            throw CallManagerError.callNotFound(callUUID)
        }

        guard let account = accountsById[call.accountId] else {
            throw CallManagerError.noActiveAccount
        }

        switch account.transferMode {
        case .sipRefer:
            let targetURI = try DialPlan.buildTargetURI(rawInput: rawTarget, account: account, applyDialPrefix: false)
            pendingBlindTransferUUIDs.insert(callUUID)
            do {
                try await driver.blindTransfer(callId: call.callId, targetURI: targetURI)
                lastCallErrorMessage = nil
            } catch {
                pendingBlindTransferUUIDs.remove(callUUID)
                lastCallErrorMessage = error.localizedDescription
                throw error
            }

        case .dtmfCode(let prefix):
            let normalized = Self.extractDTMFTargetDigits(from: rawTarget)
            guard !normalized.isEmpty else {
                let error = CallManagerError.transferTargetEmpty
                lastCallErrorMessage = error.localizedDescription
                throw error
            }
            let digits = prefix + normalized
            do {
                try await driver.sendDTMF(callId: call.callId, digits: digits, mode: account.dtmfMode)
                lastCallErrorMessage = nil
            } catch {
                lastCallErrorMessage = error.localizedDescription
                throw error
            }
        }
    }

    public func startAttendedTransfer(customerCallUUID: UUID, rawColleagueTarget: String) async throws -> UUID {
        guard activeCalls.count < maxLines else {
            let error = CallManagerError.maxLinesReached(limit: maxLines)
            lastCallErrorMessage = error.localizedDescription
            throw error
        }

        guard let customerIndex = activeCalls.firstIndex(where: { $0.uuid == customerCallUUID }) else {
            throw CallManagerError.callNotFound(customerCallUUID)
        }

        let customer = activeCalls[customerIndex]
        guard let account = accountsById[customer.accountId] else {
            throw CallManagerError.noActiveAccount
        }

        guard let driverAccountId = driverAccountIdByUUID[customer.accountId] else {
            throw CallManagerError.accountNotRegisteredInDriver(customer.accountId)
        }

        let targetURI = try DialPlan.buildTargetURI(rawInput: rawColleagueTarget, account: account)

        try await holdConfirmedCalls(except: nil)

        do {
            let colleagueCallId = try await driver.makeCall(driverAccountId: driverAccountId, targetURI: targetURI)
            let consultationSession = CallSession(
                uuid: UUID(),
                callId: colleagueCallId,
                accountId: customer.accountId,
                direction: .outgoing,
                remoteURI: targetURI,
                remoteName: lookupContactName(rawInput: rawColleagueTarget, targetURI: targetURI),
                state: .calling,
                isMuted: isGlobalMicMuted,
                startTime: Date(),
                isConsultationCall: true,
                consultingForCallUUID: customerCallUUID
            )
            activeCalls.append(consultationSession)
            lastCallErrorMessage = nil
            return consultationSession.uuid
        } catch {
            lastCallErrorMessage = error.localizedDescription
            throw error
        }
    }

    public func completeAttendedTransfer(customerCallUUID: UUID, colleagueCallUUID: UUID) async throws {
        guard let customer = activeCalls.first(where: { $0.uuid == customerCallUUID }) else {
            throw CallManagerError.callNotFound(customerCallUUID)
        }
        guard let colleague = activeCalls.first(where: { $0.uuid == colleagueCallUUID }) else {
            throw CallManagerError.callNotFound(colleagueCallUUID)
        }

        pendingAttendedTransfers[customer.callId] = (customerUUID: customerCallUUID, colleagueUUID: colleagueCallUUID)
        do {
            try await driver.transferWithReplaces(callId: customer.callId, replacementCallId: colleague.callId)
            lastCallErrorMessage = nil
        } catch {
            pendingAttendedTransfers.removeValue(forKey: customer.callId)
            lastCallErrorMessage = error.localizedDescription
            throw error
        }
    }

    public func cancelAttendedTransfer(customerCallUUID: UUID, colleagueCallUUID: UUID) async throws {
        clearPendingAttendedTransfer(involving: colleagueCallUUID)

        if activeCalls.contains(where: { $0.uuid == colleagueCallUUID }) {
            try await hangup(callUUID: colleagueCallUUID, statusCode: 0)
        } else if !activeCalls.contains(where: { $0.uuid == customerCallUUID }) {
            throw CallManagerError.callNotFound(customerCallUUID)
        }
    }

    public func mergeConference() async throws {
        let participants = activeCalls.filter { call in
            call.state == .confirmed || call.state == .localHold
        }

        guard participants.count >= 2 else {
            let error = CallManagerError.conferenceRequiresMultipleCalls
            lastCallErrorMessage = error.localizedDescription
            throw error
        }

        let heldCallIds = participants
            .filter { $0.state == .localHold }
            .map(\.callId)

        for callId in heldCallIds {
            try await driver.setHold(callId: callId, onHold: false)
            if let refreshed = activeCalls.firstIndex(where: { $0.callId == callId }) {
                activeCalls[refreshed].state = .confirmed
            }
        }

        let slots = activeCalls.compactMap { call -> Int32? in
            guard call.state == .confirmed, let slot = call.mediaSlot, slot > 0 else {
                return nil
            }
            return slot
        }

        guard slots.count >= 2 else {
            let error = CallManagerError.conferenceMediaUnavailable
            lastCallErrorMessage = error.localizedDescription
            throw error
        }

        for slot in slots {
            try await driver.conferenceConnect(sourcePort: slot, sinkPort: 0)
            let callForSlot = activeCalls.first(where: { $0.mediaSlot == slot })
            if !isGlobalMicMuted && !(callForSlot?.isMuted ?? false) {
                try await driver.conferenceConnect(sourcePort: 0, sinkPort: slot)
            }
        }

        for i in 0..<slots.count {
            for j in (i + 1)..<slots.count {
                try await driver.conferenceConnect(sourcePort: slots[i], sinkPort: slots[j])
                try await driver.conferenceConnect(sourcePort: slots[j], sinkPort: slots[i])
            }
        }

        lastCallErrorMessage = nil
    }

    // MARK: - Event Handling

    private func handle(_ event: SIPEvent) async {
        switch event {
        case let .registrationChanged(accountId, isRegistered, statusCode, reason):
            handleRegistrationChanged(
                driverAccountId: accountId,
                isRegistered: isRegistered,
                statusCode: statusCode,
                reason: reason
            )

        case let .incomingCall(accountId, callId, remoteURI, remoteName, callInfoHeader, alertInfoHeader):
            await handleIncomingCall(
                driverAccountId: accountId,
                callId: callId,
                remoteURI: remoteURI,
                remoteName: remoteName,
                callInfoHeader: callInfoHeader,
                alertInfoHeader: alertInfoHeader
            )

        case let .callStateChanged(callId, state, lastStatusCode, _):
            handleCallStateChanged(callId: callId, state: state, lastStatusCode: lastStatusCode)

        case let .callMediaReady(callId, mediaSlot, isActive, isLocalHold, isRemoteHold):
            handleCallMediaReady(
                callId: callId,
                mediaSlot: mediaSlot,
                isActive: isActive,
                isLocalHold: isLocalHold,
                isRemoteHold: isRemoteHold
            )

        case let .transferStatusChanged(callId, statusCode, statusText, isFinal):
            await handleTransferStatusChanged(
                callId: callId,
                statusCode: statusCode,
                statusText: statusText,
                isFinal: isFinal
            )

        case .dtmfReceived:
            break
        }
    }

    private func handleRegistrationChanged(
        driverAccountId: Int32,
        isRegistered: Bool,
        statusCode: Int32,
        reason: String
    ) {
        guard let uuid = uuidByDriverAccountId[driverAccountId] else {
            return
        }

        if isRegistered {
            registrationStates[uuid] = .registered
        } else if (100..<200).contains(statusCode) {
            registrationStates[uuid] = .registering
        } else if statusCode >= 300 {
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            let message = trimmed.isEmpty ? "SIP \(statusCode)" : "\(statusCode) \(trimmed)"
            registrationStates[uuid] = .failed(message)
        } else if statusCode == 0 && !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            registrationStates[uuid] = .failed(reason)
        } else {
            registrationStates[uuid] = .idle
        }
    }

    private func handleIncomingCall(
        driverAccountId: Int32,
        callId: Int32,
        remoteURI: String,
        remoteName: String?,
        callInfoHeader: String?,
        alertInfoHeader: String?
    ) async {
        if isDNDEnabled || activeCalls.count >= maxLines {
            dndRejectedCallIds.insert(callId)
            try? await driver.hangupCall(callId: callId, statusCode: 486)
            return
        }
        dndRejectedCallIds.remove(callId)

        guard let resolvedAccountUUID = uuidByDriverAccountId[driverAccountId]
            ?? activeAccountId
            ?? accountsById.keys.first else {
            try? await driver.hangupCall(callId: callId, statusCode: 486)
            return
        }

        let account = accountsById[resolvedAccountUUID]
        let hasAutoAnswerHeader = Self.matchesAutoAnswerHeader(
            callInfoHeader: callInfoHeader,
            alertInfoHeader: alertInfoHeader
        )
        let shouldAutoAnswer: Bool
        if let account, account.autoAnswer {
            shouldAutoAnswer = account.autoAnswerHeaderOnly ? hasAutoAnswerHeader : true
        } else {
            shouldAutoAnswer = false
        }

        let trimmedRemoteName = remoteName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (trimmedRemoteName?.isEmpty == false ? trimmedRemoteName : nil)
            ?? lookupContactName(rawInput: remoteURI, targetURI: remoteURI)

        let sessionUUID = UUID()
        let session = CallSession(
            uuid: sessionUUID,
            callId: callId,
            accountId: resolvedAccountUUID,
            direction: .incoming,
            remoteURI: remoteURI,
            remoteName: resolvedName,
            state: .incoming,
            isMuted: isGlobalMicMuted,
            startTime: Date(),
            autoAnswerRequested: shouldAutoAnswer
        )
        activeCalls.append(session)
        onIncomingCallRinging?(session)

        if shouldAutoAnswer {
            let delaySec = max(0, account?.autoAnswerDelaySec ?? 0)
            let task = Task { [weak self] in
                if delaySec > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(delaySec) * 1_000_000_000)
                }
                guard !Task.isCancelled else { return }
                try? await self?.answer(callUUID: sessionUUID, isAutoAnswer: true)
            }
            autoAnswerTasks[sessionUUID] = task
        }
    }

    private func handleCallStateChanged(callId: Int32, state: CallState, lastStatusCode: Int32) {
        guard let index = activeCalls.firstIndex(where: { $0.callId == callId }) else {
            if state == .disconnected {
                dndRejectedCallIds.remove(callId)
            }
            return
        }

        let callUUID = activeCalls[index].uuid
        if lastStatusCode > 0 {
            lastStatusCodeByCallUUID[callUUID] = lastStatusCode
        }

        switch state {
        case .calling, .incoming, .early:
            if activeCalls[index].state != .localHold && activeCalls[index].state != .remoteHold {
                activeCalls[index].state = state
            }

        case .confirmed:
            autoAnswerTasks[callUUID]?.cancel()
            autoAnswerTasks.removeValue(forKey: callUUID)
            onStopRinging?(callUUID)

            let firstConfirm = activeCalls[index].connectTime == nil
            if firstConfirm {
                activeCalls[index].connectTime = Date()
            }
            if activeCalls[index].state != .localHold && activeCalls[index].state != .remoteHold {
                activeCalls[index].state = .confirmed
            }
            if firstConfirm {
                onCallConfirmed?(activeCalls[index])
            }

        case .localHold, .remoteHold:
            activeCalls[index].state = state

        case .disconnected:
            finalizeDisconnectedCall(at: index, sipStatusCode: Int(lastStatusCode))
        }
    }

    private func handleCallMediaReady(
        callId: Int32,
        mediaSlot: Int32,
        isActive: Bool,
        isLocalHold: Bool,
        isRemoteHold: Bool
    ) {
        guard let index = activeCalls.firstIndex(where: { $0.callId == callId }) else {
            return
        }

        if mediaSlot >= 0 {
            activeCalls[index].mediaSlot = mediaSlot
        }

        if isLocalHold {
            activeCalls[index].state = .localHold
        } else if isRemoteHold {
            activeCalls[index].state = .remoteHold
        } else if isActive && (activeCalls[index].state == .localHold || activeCalls[index].state == .remoteHold) {
            activeCalls[index].state = .confirmed
        }
    }

    private func handleTransferStatusChanged(
        callId: Int32,
        statusCode: Int32,
        statusText: String,
        isFinal: Bool
    ) async {
        guard isFinal else { return }

        if (200..<300).contains(statusCode) {
            if let pair = pendingAttendedTransfers.removeValue(forKey: callId) {
                if let colleagueIdx = activeCalls.firstIndex(where: { $0.uuid == pair.colleagueUUID }) {
                    let colleagueCallId = activeCalls[colleagueIdx].callId
                    try? await driver.hangupCall(callId: colleagueCallId, statusCode: 0)
                    if let refreshedIdx = activeCalls.firstIndex(where: { $0.uuid == pair.colleagueUUID }) {
                        finalizeDisconnectedCall(at: refreshedIdx, sipStatusCode: Int(statusCode))
                    }
                }
                if let customerIdx = activeCalls.firstIndex(where: { $0.uuid == pair.customerUUID }) {
                    let customerCallId = activeCalls[customerIdx].callId
                    try? await driver.hangupCall(callId: customerCallId, statusCode: 0)
                    if let refreshedIdx = activeCalls.firstIndex(where: { $0.uuid == pair.customerUUID }) {
                        finalizeDisconnectedCall(at: refreshedIdx, sipStatusCode: Int(statusCode))
                    }
                }
                lastCallErrorMessage = nil
                return
            }

            if let callIdx = activeCalls.firstIndex(where: { $0.callId == callId }) {
                let callUUID = activeCalls[callIdx].uuid
                pendingBlindTransferUUIDs.remove(callUUID)
                try? await driver.hangupCall(callId: callId, statusCode: 0)
                if let refreshedIdx = activeCalls.firstIndex(where: { $0.uuid == callUUID }) {
                    finalizeDisconnectedCall(at: refreshedIdx, sipStatusCode: Int(statusCode))
                }
                lastCallErrorMessage = nil
            }
            return
        }

        if statusCode >= 300 {
            pendingAttendedTransfers.removeValue(forKey: callId)
            if let callIdx = activeCalls.firstIndex(where: { $0.callId == callId }) {
                pendingBlindTransferUUIDs.remove(activeCalls[callIdx].uuid)
            }
            let trimmed = statusText.trimmingCharacters(in: .whitespacesAndNewlines)
            if statusCode == 603 {
                lastCallErrorMessage = CoreL10n.t(
                    "Call transfer rejected by PBX (603 Declined). Check Transfer Mode (SIP REFER / DTMF Code) in Settings -> Accounts.",
                    vi: "Chuyển cuộc gọi bị tổng đài từ chối (603 Declined). Hãy kiểm tra chế độ Chuyển máy (SIP REFER / Mã DTMF) trong Cài đặt → Tài khoản."
                )
            } else {
                lastCallErrorMessage = trimmed.isEmpty
                    ? CoreL10n.t("Call transfer failed (SIP \(statusCode)).", vi: "Chuyển cuộc gọi thất bại (SIP \(statusCode)).")
                    : CoreL10n.t("Call transfer failed (\(statusCode) \(trimmed)).", vi: "Chuyển cuộc gọi thất bại (\(statusCode) \(trimmed)).")
            }
        }
    }

    // MARK: - Helpers

    private func holdConfirmedCalls(except excludedUUID: UUID?) async throws {
        let confirmedCallPairs: [(uuid: UUID, callId: Int32)] = activeCalls.compactMap { call in
            guard call.state == .confirmed, call.uuid != excludedUUID else {
                return nil
            }
            return (call.uuid, call.callId)
        }

        for pair in confirmedCallPairs {
            try await driver.setHold(callId: pair.callId, onHold: true)
            if let idx = activeCalls.firstIndex(where: { $0.uuid == pair.uuid }) {
                activeCalls[idx].state = .localHold
            }
        }
    }

    private func finalizeDisconnectedCall(at index: Int, sipStatusCode: Int) {
        var removed = activeCalls.remove(at: index)
        removed.state = .disconnected

        autoAnswerTasks[removed.uuid]?.cancel()
        autoAnswerTasks.removeValue(forKey: removed.uuid)
        onStopRinging?(removed.uuid)

        pendingBlindTransferUUIDs.remove(removed.uuid)
        clearPendingAttendedTransfer(involving: removed.uuid)

        let storedStatus = lastStatusCodeByCallUUID.removeValue(forKey: removed.uuid)
        let effectiveStatus: Int
        if sipStatusCode > 0 {
            effectiveStatus = sipStatusCode
        } else if let storedStatus, storedStatus > 0 {
            effectiveStatus = Int(storedStatus)
        } else {
            effectiveStatus = removed.connectTime != nil ? 200 : 487
        }

        let durationSec: Int
        if let connectTime = removed.connectTime {
            durationSec = max(0, Int(Date().timeIntervalSince(connectTime)))
        } else {
            durationSec = 0
        }

        let isDNDRejected = dndRejectedCallIds.remove(removed.callId) != nil
        let isMissedIncoming = removed.direction == .incoming && removed.connectTime == nil && !isDNDRejected

        let logDirection: CallDirection
        let logOutcome: CallOutcome
        if isMissedIncoming {
            logDirection = .missed
            logOutcome = .missed
            missedCallCount += 1
        } else {
            logDirection = removed.direction
            if removed.connectTime != nil || (200..<300).contains(effectiveStatus) {
                logOutcome = .answered
            } else if effectiveStatus == 486 || effectiveStatus == 603 {
                logOutcome = .rejected
            } else {
                logOutcome = .failed
            }
        }

        if removed.isConsultationCall && effectiveStatus >= 400 {
            lastCallErrorMessage = CoreL10n.t(
                "Consultation call failed to connect (SIP \(effectiveStatus)). Customer call remains on hold.",
                vi: "Cuộc gọi tham vấn không kết nối được (SIP \(effectiveStatus)). Cuộc gọi khách vẫn đang được giữ."
            )
        }

        let entry = CallLogEntry(
            accountId: removed.accountId,
            direction: logDirection,
            outcome: logOutcome,
            remoteURI: removed.remoteURI,
            remoteName: removed.remoteName,
            startedAt: removed.startTime,
            durationSec: durationSec,
            sipStatusCode: effectiveStatus
        )

        try? database?.insertCallLog(entry)
        onCallEnded?(removed, entry)
    }

    private func clearPendingAttendedTransfer(involving callUUID: UUID) {
        let matchingKeys = pendingAttendedTransfers.compactMap { key, pair in
            (pair.customerUUID == callUUID || pair.colleagueUUID == callUUID) ? key : nil
        }
        for key in matchingKeys {
            pendingAttendedTransfers.removeValue(forKey: key)
        }
    }

    private func lookupContactName(rawInput: String, targetURI: String) -> String? {
        guard let database else { return nil }
        let candidates = Self.extractLookupCandidates(rawInput: rawInput, uri: targetURI)
        guard !candidates.isEmpty,
              let contacts = try? database.searchContacts(query: "") else {
            return nil
        }

        for contact in contacts {
            let primary = Self.extractUserComponentIfURI(DialPlan.normalize(input: contact.primaryNumber))
            let secondary = contact.secondaryNumber.map {
                Self.extractUserComponentIfURI(DialPlan.normalize(input: $0))
            }
            if candidates.contains(primary) || (secondary.map { candidates.contains($0) } ?? false) {
                return contact.name
            }
        }
        return nil
    }

    private static func extractLookupCandidates(rawInput: String, uri: String) -> Set<String> {
        var candidates: Set<String> = []
        let normalizedRaw = extractUserComponentIfURI(DialPlan.normalize(input: rawInput))
        if !normalizedRaw.isEmpty {
            candidates.insert(normalizedRaw)
        }
        let normalizedURIUser = extractUserComponentIfURI(DialPlan.normalize(input: uri))
        if !normalizedURIUser.isEmpty {
            candidates.insert(normalizedURIUser)
        }
        return candidates
    }

    private static func extractUserComponentIfURI(_ value: String) -> String {
        let lower = value.lowercased()
        var working = value
        if lower.hasPrefix("sips:") {
            working = String(working.dropFirst(5))
        } else if lower.hasPrefix("sip:") {
            working = String(working.dropFirst(4))
        } else {
            return value
        }

        if let semi = working.firstIndex(of: ";") {
            working = String(working[..<semi])
        }
        if let at = working.firstIndex(of: "@") {
            working = String(working[..<at])
        }
        return working
    }

    private static func extractDTMFTargetDigits(from rawTarget: String) -> String {
        let normalized = DialPlan.normalize(input: rawTarget)
        return extractUserComponentIfURI(normalized)
    }

    private static func matchesAutoAnswerHeader(callInfoHeader: String?, alertInfoHeader: String?) -> Bool {
        if let callInfoHeader, callInfoHeader.localizedCaseInsensitiveContains("answer-after=") {
            return true
        }
        if let alertInfoHeader {
            if alertInfoHeader.localizedCaseInsensitiveContains("auto answer")
                || alertInfoHeader.localizedCaseInsensitiveContains("auto-answer") {
                return true
            }
        }
        return false
    }

    private static func driverConfigChanged(from lhs: SIPAccount, to rhs: SIPAccount) -> Bool {
        lhs.name != rhs.name
            || lhs.sipServer != rhs.sipServer
            || lhs.outboundProxy != rhs.outboundProxy
            || lhs.domain != rhs.domain
            || lhs.username != rhs.username
            || lhs.authLogin != rhs.authLogin
            || lhs.displayName != rhs.displayName
            || lhs.transport != rhs.transport
            || lhs.srtpMode != rhs.srtpMode
            || lhs.stunServer != rhs.stunServer
            || lhs.iceEnabled != rhs.iceEnabled
            || lhs.keepAliveIntervalSec != rhs.keepAliveIntervalSec
            || lhs.registerRefreshSec != rhs.registerRefreshSec
            || lhs.allowIPRewrite != rhs.allowIPRewrite
            || lhs.useRport != rhs.useRport
            || lhs.allowSelfSignedTLS != rhs.allowSelfSignedTLS
            || lhs.clientCertPath != rhs.clientCertPath
    }
}
