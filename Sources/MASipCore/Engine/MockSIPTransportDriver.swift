import Foundation

public struct MockCodecPriorityCommand: Equatable, Sendable {
    public let prefix: String
    public let priority: UInt8

    public init(prefix: String, priority: UInt8) {
        self.prefix = prefix
        self.priority = priority
    }
}

public enum MockDriverCommand: Equatable, Sendable {
    case initialize(stunServer: String?, aecEnabled: Bool)
    case shutdown
    case addAccount(accountId: UUID, username: String)
    case removeAccount(driverAccountId: Int32)
    case reregisterAccount(driverAccountId: Int32)
    case makeCall(driverAccountId: Int32, targetURI: String)
    case answerCall(callId: Int32, statusCode: Int32)
    case hangupCall(callId: Int32, statusCode: Int32)
    case setHold(callId: Int32, onHold: Bool)
    case setMute(callId: Int32, muted: Bool)
    case setGlobalMicMuted(Bool)
    case sendDTMF(callId: Int32, digits: String, mode: DTMFMode)
    case blindTransfer(callId: Int32, targetURI: String)
    case transferWithReplaces(callId: Int32, replacementCallId: Int32)
    case conferenceConnect(sourcePort: Int32, sinkPort: Int32)
    case conferenceDisconnect(sourcePort: Int32, sinkPort: Int32)
    case startCallRecording(callId: Int32, filePath: String)
    case stopCallRecording(recorderId: Int32, callId: Int32)
    case setSoundDevices(captureName: String?, playbackName: String?)
    case setMicGain(Float)
    case setSpeakerGain(Float)
    case setAECEnabled(Bool)
    case setCodecPriorities([MockCodecPriorityCommand])
    case handleIPChange
}

public final class MockSIPTransportDriver: SIPTransportDriver, @unchecked Sendable {
    public let events: AsyncStream<SIPEvent>

    private let continuation: AsyncStream<SIPEvent>.Continuation
    private let lock = NSLock()
    private var _recordedCommands: [MockDriverCommand] = []
    private var _isInitialized = false
    private var _nextAccountId: Int32 = 1
    private var _nextCallId: Int32 = 100
    private var _nextRecorderId: Int32 = 1

    public var shouldFailInitialize = false
    public var shouldFailAddAccount = false
    public var shouldFailMakeCall = false
    public var shouldFailTransfer = false
    public var shouldFailRecording = false

    public var recordedCommands: [MockDriverCommand] {
        lock.lock()
        defer { lock.unlock() }
        return _recordedCommands
    }

    public init() {
        var streamContinuation: AsyncStream<SIPEvent>.Continuation!
        self.events = AsyncStream<SIPEvent> { continuation in
            streamContinuation = continuation
        }
        self.continuation = streamContinuation
    }

    deinit {
        continuation.finish()
    }

    public func emit(_ event: SIPEvent) {
        continuation.yield(event)
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        _recordedCommands.removeAll()
        _nextAccountId = 1
        _nextCallId = 100
        _nextRecorderId = 1
        shouldFailInitialize = false
        shouldFailAddAccount = false
        shouldFailMakeCall = false
        shouldFailTransfer = false
        shouldFailRecording = false
    }

    public func initialize(stunServer: String?, aecEnabled: Bool) async throws {
        try withLock {
            _recordedCommands.append(.initialize(stunServer: stunServer, aecEnabled: aecEnabled))
            if shouldFailInitialize {
                throw SIPTransportError.initializationFailed(-1)
            }
            _isInitialized = true
        }
    }

    public func shutdown() async {
        withLock {
            _recordedCommands.append(.shutdown)
            _isInitialized = false
        }
    }

    public func addAccount(_ account: SIPAccount, password: String) async throws -> Int32 {
        _ = password
        return try withLock {
            _recordedCommands.append(.addAccount(accountId: account.id, username: account.username))
            if shouldFailAddAccount {
                throw SIPTransportError.operationFailed(operation: "addAccount", code: -1)
            }
            let assigned = _nextAccountId
            _nextAccountId += 1
            return assigned
        }
    }

    public func removeAccount(driverAccountId: Int32) async throws {
        withLock {
            _recordedCommands.append(.removeAccount(driverAccountId: driverAccountId))
        }
    }

    public func reregisterAccount(driverAccountId: Int32) async throws {
        withLock {
            _recordedCommands.append(.reregisterAccount(driverAccountId: driverAccountId))
        }
    }

    public func makeCall(driverAccountId: Int32, targetURI: String) async throws -> Int32 {
        try withLock {
            _recordedCommands.append(.makeCall(driverAccountId: driverAccountId, targetURI: targetURI))
            if shouldFailMakeCall {
                throw SIPTransportError.operationFailed(operation: "makeCall", code: -1)
            }
            let assigned = _nextCallId
            _nextCallId += 1
            return assigned
        }
    }

    public func answerCall(callId: Int32, statusCode: Int32) async throws {
        withLock {
            _recordedCommands.append(.answerCall(callId: callId, statusCode: statusCode))
        }
    }

    public func hangupCall(callId: Int32, statusCode: Int32) async throws {
        withLock {
            _recordedCommands.append(.hangupCall(callId: callId, statusCode: statusCode))
        }
    }

    public func setHold(callId: Int32, onHold: Bool) async throws {
        withLock {
            _recordedCommands.append(.setHold(callId: callId, onHold: onHold))
        }
    }

    public func setMute(callId: Int32, muted: Bool) async throws {
        withLock {
            _recordedCommands.append(.setMute(callId: callId, muted: muted))
        }
    }

    public func setGlobalMicMuted(_ muted: Bool) async throws {
        withLock {
            _recordedCommands.append(.setGlobalMicMuted(muted))
        }
    }

    public func sendDTMF(callId: Int32, digits: String, mode: DTMFMode) async throws {
        withLock {
            _recordedCommands.append(.sendDTMF(callId: callId, digits: digits, mode: mode))
        }
    }

    public func blindTransfer(callId: Int32, targetURI: String) async throws {
        try withLock {
            _recordedCommands.append(.blindTransfer(callId: callId, targetURI: targetURI))
            if shouldFailTransfer {
                throw SIPTransportError.operationFailed(operation: "blindTransfer", code: -1)
            }
        }
    }

    public func transferWithReplaces(callId: Int32, replacementCallId: Int32) async throws {
        try withLock {
            _recordedCommands.append(.transferWithReplaces(callId: callId, replacementCallId: replacementCallId))
            if shouldFailTransfer {
                throw SIPTransportError.operationFailed(operation: "transferWithReplaces", code: -1)
            }
        }
    }

    public func conferenceConnect(sourcePort: Int32, sinkPort: Int32) async throws {
        withLock {
            _recordedCommands.append(.conferenceConnect(sourcePort: sourcePort, sinkPort: sinkPort))
        }
    }

    public func conferenceDisconnect(sourcePort: Int32, sinkPort: Int32) async throws {
        withLock {
            _recordedCommands.append(.conferenceDisconnect(sourcePort: sourcePort, sinkPort: sinkPort))
        }
    }

    public func startCallRecording(callId: Int32, filePath: String) async throws -> Int32 {
        try withLock {
            _recordedCommands.append(.startCallRecording(callId: callId, filePath: filePath))
            if shouldFailRecording {
                throw SIPTransportError.operationFailed(operation: "startCallRecording", code: -1)
            }
            let assigned = _nextRecorderId
            _nextRecorderId += 1
            return assigned
        }
    }

    public func stopCallRecording(recorderId: Int32, callId: Int32) async throws {
        withLock {
            _recordedCommands.append(.stopCallRecording(recorderId: recorderId, callId: callId))
        }
    }

    public func setSoundDevices(captureName: String?, playbackName: String?) async throws {
        withLock {
            _recordedCommands.append(.setSoundDevices(captureName: captureName, playbackName: playbackName))
        }
    }

    public func setMicGain(_ level: Float) async throws {
        withLock {
            _recordedCommands.append(.setMicGain(level))
        }
    }

    public func setSpeakerGain(_ level: Float) async throws {
        withLock {
            _recordedCommands.append(.setSpeakerGain(level))
        }
    }

    public func setAECEnabled(_ enabled: Bool) async throws {
        withLock {
            _recordedCommands.append(.setAECEnabled(enabled))
        }
    }

    public func setCodecPriorities(_ priorities: [(prefix: String, priority: UInt8)]) async throws {
        let mapped = priorities.map { MockCodecPriorityCommand(prefix: $0.prefix, priority: $0.priority) }
        withLock {
            _recordedCommands.append(.setCodecPriorities(mapped))
        }
    }

    public func handleIPChange() async throws {
        withLock {
            _recordedCommands.append(.handleIPChange)
        }
    }

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
