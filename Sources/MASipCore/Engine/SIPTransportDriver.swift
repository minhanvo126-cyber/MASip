import Foundation

public enum SIPEvent: Equatable, Sendable {
    case registrationChanged(accountId: Int32, isRegistered: Bool, statusCode: Int32, reason: String)
    case incomingCall(
        accountId: Int32,
        callId: Int32,
        remoteURI: String,
        remoteName: String?,
        callInfoHeader: String?,
        alertInfoHeader: String?
    )
    case callStateChanged(callId: Int32, state: CallState, lastStatusCode: Int32, stateText: String)
    case callMediaReady(
        callId: Int32,
        mediaSlot: Int32,
        isActive: Bool,
        isLocalHold: Bool,
        isRemoteHold: Bool
    )
    case transferStatusChanged(callId: Int32, statusCode: Int32, statusText: String, isFinal: Bool)
    case dtmfReceived(callId: Int32, digit: Character)
}

public enum SIPTransportError: Error, LocalizedError, Equatable, Sendable {
    case notInitialized
    case initializationFailed(Int32)
    case operationFailed(operation: String, code: Int32)
    case invalidArgument(String)

    public var errorDescription: String? {
        switch self {
        case .notInitialized:
            return CoreL10n.t("SIP engine is not initialized.", vi: "Lõi SIP chưa được khởi tạo.")
        case .initializationFailed(let code):
            return CoreL10n.t("Failed to initialize SIP engine (code \(code)).", vi: "Không thể khởi tạo lõi SIP (mã lỗi \(code)).")
        case .operationFailed(let operation, let code):
            if code == -70013 {
                return CoreL10n.t(
                    "PBX is busy processing a prior transaction for '\(operation)' (code -70013). Please retry in 1 second.",
                    vi: "Tổng đài đang bận xử lý giao dịch trước đó cho '\(operation)' (mã -70013). Vui lòng thử lại sau 1 giây."
                )
            }
            return CoreL10n.t(
                "SIP operation '\(operation)' failed (code \(code)).",
                vi: "Thao tác SIP '\(operation)' thất bại (mã lỗi \(code))."
            )
        case .invalidArgument(let message):
            return CoreL10n.t("Invalid argument: \(message)", vi: "Tham số không hợp lệ: \(message)")
        }
    }
}

public protocol SIPTransportDriver: AnyObject, Sendable {
    var events: AsyncStream<SIPEvent> { get }

    func initialize(stunServer: String?, aecEnabled: Bool) async throws
    func shutdown() async

    func addAccount(_ account: SIPAccount, password: String) async throws -> Int32
    func removeAccount(driverAccountId: Int32) async throws
    func reregisterAccount(driverAccountId: Int32) async throws

    func makeCall(driverAccountId: Int32, targetURI: String) async throws -> Int32
    func answerCall(callId: Int32, statusCode: Int32) async throws
    func hangupCall(callId: Int32, statusCode: Int32) async throws
    func setHold(callId: Int32, onHold: Bool) async throws
    func setMute(callId: Int32, muted: Bool) async throws
    func setGlobalMicMuted(_ muted: Bool) async throws
    func sendDTMF(callId: Int32, digits: String, mode: DTMFMode) async throws

    func blindTransfer(callId: Int32, targetURI: String) async throws
    func transferWithReplaces(callId: Int32, replacementCallId: Int32) async throws

    func conferenceConnect(sourcePort: Int32, sinkPort: Int32) async throws
    func conferenceDisconnect(sourcePort: Int32, sinkPort: Int32) async throws

    func startCallRecording(callId: Int32, filePath: String) async throws -> Int32
    func stopCallRecording(recorderId: Int32, callId: Int32) async throws

    func setSoundDevices(captureName: String?, playbackName: String?) async throws
    func setMicGain(_ level: Float) async throws
    func setSpeakerGain(_ level: Float) async throws
    func setAECEnabled(_ enabled: Bool) async throws
    func setCodecPriorities(_ priorities: [(prefix: String, priority: UInt8)]) async throws
    func handleIPChange() async throws
}
