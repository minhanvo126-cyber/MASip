import CPjBridge
import Foundation

public final class PJSIPTransportDriver: SIPTransportDriver, @unchecked Sendable {
    public let events: AsyncStream<SIPEvent>

    private let continuation: AsyncStream<SIPEvent>.Continuation
    private let queue = DispatchQueue(label: "com.ma.masip.pjsip")
    private var isInitialized = false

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

    public func initialize(stunServer: String?, aecEnabled: Bool) async throws {
        try await performOnQueue {
            if self.isInitialized {
                return
            }

            var callbacks = PjBridgeCallbacks()
            callbacks.context = Unmanaged.passUnretained(self).toOpaque()
            callbacks.on_reg_state = { context, accId, isRegistered, statusCode, reasonPtr in
                guard let context else { return }
                let driver = Unmanaged<PJSIPTransportDriver>.fromOpaque(context).takeUnretainedValue()
                let reason = reasonPtr.map { String(cString: $0) } ?? ""
                driver.continuation.yield(
                    .registrationChanged(
                        accountId: accId,
                        isRegistered: isRegistered,
                        statusCode: statusCode,
                        reason: reason
                    )
                )
            }
            callbacks.on_incoming_call = { context, accId, callId, remoteURIPtr, remoteNamePtr, callInfoPtr, alertInfoPtr in
                guard let context else { return }
                let driver = Unmanaged<PJSIPTransportDriver>.fromOpaque(context).takeUnretainedValue()
                let remoteURI = remoteURIPtr.map { String(cString: $0) } ?? ""
                let remoteName = remoteNamePtr.map { String(cString: $0) }
                let callInfo = callInfoPtr.map { String(cString: $0) }
                let alertInfo = alertInfoPtr.map { String(cString: $0) }
                driver.continuation.yield(
                    .incomingCall(
                        accountId: accId,
                        callId: callId,
                        remoteURI: remoteURI,
                        remoteName: remoteName,
                        callInfoHeader: callInfo,
                        alertInfoHeader: alertInfo
                    )
                )
            }
            callbacks.on_call_state = { context, callId, stateCode, lastStatusCode, stateTextPtr in
                guard let context else { return }
                let driver = Unmanaged<PJSIPTransportDriver>.fromOpaque(context).takeUnretainedValue()
                guard let mappedState = PJSIPTransportDriver.mapCallState(stateCode) else { return }
                let stateText = stateTextPtr.map { String(cString: $0) } ?? ""
                driver.continuation.yield(
                    .callStateChanged(
                        callId: callId,
                        state: mappedState,
                        lastStatusCode: lastStatusCode,
                        stateText: stateText
                    )
                )
            }
            callbacks.on_call_media_state = { context, callId, mediaStatus, confSlot in
                guard let context else { return }
                let driver = Unmanaged<PJSIPTransportDriver>.fromOpaque(context).takeUnretainedValue()
                driver.continuation.yield(
                    .callMediaReady(
                        callId: callId,
                        mediaSlot: confSlot,
                        isActive: mediaStatus == 1,
                        isLocalHold: mediaStatus == 2,
                        isRemoteHold: mediaStatus == 3
                    )
                )
            }
            callbacks.on_dtmf_digit = { context, callId, digit in
                guard let context else { return }
                let driver = Unmanaged<PJSIPTransportDriver>.fromOpaque(context).takeUnretainedValue()
                let scalar = UnicodeScalar(UInt8(bitPattern: digit))
                driver.continuation.yield(.dtmfReceived(callId: callId, digit: Character(scalar)))
            }
            callbacks.on_transfer_status = { context, callId, statusCode, statusTextPtr, isFinal in
                guard let context else { return }
                let driver = Unmanaged<PJSIPTransportDriver>.fromOpaque(context).takeUnretainedValue()
                let statusText = statusTextPtr.map { String(cString: $0) } ?? ""
                driver.continuation.yield(
                    .transferStatusChanged(
                        callId: callId,
                        statusCode: statusCode,
                        statusText: statusText,
                        isFinal: isFinal
                    )
                )
            }

            let rc = Self.withOptionalCString(stunServer) { stunPtr in
                pj_bridge_init(&callbacks, stunPtr, aecEnabled)
            }
            guard rc == 0 else {
                throw SIPTransportError.initializationFailed(rc)
            }
            self.isInitialized = true
        }
    }

    public func shutdown() async {
        await withCheckedContinuation { continuation in
            queue.async {
                if self.isInitialized {
                    pj_bridge_destroy()
                    self.isInitialized = false
                }
                continuation.resume()
            }
        }
    }

    public func addAccount(_ account: SIPAccount, password: String) async throws -> Int32 {
        try await performOnQueue {
            try self.requireInitialized()

            let transportCode: Int32
            switch account.transport {
            case .udp: transportCode = 0
            case .tcp: transportCode = 1
            case .tls: transportCode = 2
            }

            let srtpCode: Int32
            switch account.srtpMode {
            case .disabled: srtpCode = 0
            case .optional: srtpCode = 1
            case .mandatory: srtpCode = 2
            }

            let domain = account.effectiveDomain
            let authLogin = account.effectiveAuthLogin

            let rc: Int32 = account.name.withCString { namePtr in
                account.sipServer.withCString { serverPtr in
                    account.outboundProxy.withCString { proxyPtr in
                        domain.withCString { domainPtr in
                            account.username.withCString { userPtr in
                                authLogin.withCString { authPtr in
                                    password.withCString { passPtr in
                                        account.displayName.withCString { displayPtr in
                                            account.stunServer.withCString { stunPtr in
                                                Self.withOptionalCString(account.clientCertPath) { certPtr in
                                                    var cfg = PjBridgeAccountConfig(
                                                        account_name: namePtr,
                                                        sip_server: serverPtr,
                                                        outbound_proxy: proxyPtr,
                                                        domain: domainPtr,
                                                        username: userPtr,
                                                        auth_login: authPtr,
                                                        password: passPtr,
                                                        display_name: displayPtr,
                                                        stun_server: stunPtr,
                                                        client_cert_path: certPtr,
                                                        transport: transportCode,
                                                        srtp_mode: srtpCode,
                                                        keep_alive_sec: Int32(account.keepAliveIntervalSec),
                                                        reg_timeout_sec: Int32(account.registerRefreshSec),
                                                        ice_enabled: account.iceEnabled,
                                                        allow_ip_rewrite: account.allowIPRewrite,
                                                        use_rport: account.useRport,
                                                        allow_self_signed_tls: account.allowSelfSignedTLS
                                                    )
                                                    return pj_bridge_add_account(&cfg)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            guard rc >= 0 else {
                throw SIPTransportError.operationFailed(operation: "addAccount", code: rc)
            }
            return rc
        }
    }

    public func removeAccount(driverAccountId: Int32) async throws {
        try await performStatusOperation("removeAccount") {
            pj_bridge_remove_account(driverAccountId)
        }
    }

    public func reregisterAccount(driverAccountId: Int32) async throws {
        try await performStatusOperation("reregisterAccount") {
            pj_bridge_reregister_account(driverAccountId)
        }
    }

    public func makeCall(driverAccountId: Int32, targetURI: String) async throws -> Int32 {
        try await performOnQueue {
            try self.requireInitialized()
            let rc = targetURI.withCString { uriPtr in
                pj_bridge_make_call(driverAccountId, uriPtr)
            }
            guard rc >= 0 else {
                throw SIPTransportError.operationFailed(operation: "makeCall", code: rc)
            }
            return rc
        }
    }

    public func answerCall(callId: Int32, statusCode: Int32) async throws {
        try await performStatusOperation("answerCall") {
            pj_bridge_answer_call(callId, statusCode)
        }
    }

    public func hangupCall(callId: Int32, statusCode: Int32) async throws {
        try await performStatusOperation("hangupCall") {
            pj_bridge_hangup_call(callId, statusCode)
        }
    }

    public func setHold(callId: Int32, onHold: Bool) async throws {
        try await performStatusOperation("setHold") {
            pj_bridge_set_hold(callId, onHold)
        }
    }

    public func setMute(callId: Int32, muted: Bool) async throws {
        try await performStatusOperation("setMute") {
            pj_bridge_set_mute(callId, muted)
        }
    }

    public func setGlobalMicMuted(_ muted: Bool) async throws {
        try await performStatusOperation("setGlobalMicMuted") {
            pj_bridge_set_global_mute(muted)
        }
    }

    public func sendDTMF(callId: Int32, digits: String, mode: DTMFMode) async throws {
        let modeCode: Int32
        switch mode {
        case .rfc2833: modeCode = 0
        case .sipInfo: modeCode = 1
        case .inBand: modeCode = 2
        }

        try await performStatusOperation("sendDTMF") {
            digits.withCString { digitsPtr in
                pj_bridge_send_dtmf(callId, digitsPtr, modeCode)
            }
        }
    }

    public func blindTransfer(callId: Int32, targetURI: String) async throws {
        try await performStatusOperation("blindTransfer") {
            targetURI.withCString { uriPtr in
                pj_bridge_transfer_call(callId, uriPtr)
            }
        }
    }

    public func transferWithReplaces(callId: Int32, replacementCallId: Int32) async throws {
        try await performStatusOperation("transferWithReplaces") {
            pj_bridge_transfer_replaces(callId, replacementCallId)
        }
    }

    public func conferenceConnect(sourcePort: Int32, sinkPort: Int32) async throws {
        try await performStatusOperation("conferenceConnect") {
            pj_bridge_conf_connect(sourcePort, sinkPort)
        }
    }

    public func conferenceDisconnect(sourcePort: Int32, sinkPort: Int32) async throws {
        try await performStatusOperation("conferenceDisconnect") {
            pj_bridge_conf_disconnect(sourcePort, sinkPort)
        }
    }

    public func startCallRecording(callId: Int32, filePath: String) async throws -> Int32 {
        try await performOnQueue {
            try self.requireInitialized()
            let rc = filePath.withCString { pathPtr in
                pj_bridge_start_recording(callId, pathPtr)
            }
            guard rc >= 0 else {
                throw SIPTransportError.operationFailed(operation: "startCallRecording", code: rc)
            }
            return rc
        }
    }

    public func stopCallRecording(recorderId: Int32, callId: Int32) async throws {
        try await performStatusOperation("stopCallRecording") {
            pj_bridge_stop_recording(recorderId, callId)
        }
    }

    public func setSoundDevices(captureName: String?, playbackName: String?) async throws {
        try await performStatusOperation("setSoundDevices") {
            Self.withOptionalCString(captureName) { capPtr in
                Self.withOptionalCString(playbackName) { playPtr in
                    pj_bridge_set_sound_devices_by_name(capPtr, playPtr)
                }
            }
        }
    }

    public func setMicGain(_ level: Float) async throws {
        try await performStatusOperation("setMicGain") {
            pj_bridge_set_mic_gain(level)
        }
    }

    public func setSpeakerGain(_ level: Float) async throws {
        try await performStatusOperation("setSpeakerGain") {
            pj_bridge_set_speaker_gain(level)
        }
    }

    public func setAECEnabled(_ enabled: Bool) async throws {
        try await performStatusOperation("setAECEnabled") {
            pj_bridge_set_aec_enabled(enabled)
        }
    }

    public func setCodecPriorities(_ priorities: [(prefix: String, priority: UInt8)]) async throws {
        if priorities.isEmpty {
            try await performOnQueue {
                try self.requireInitialized()
            }
            return
        }
        let prefixes = priorities.map(\.prefix)
        let values = priorities.map(\.priority)
        let count = Int32(priorities.count)

        try await performStatusOperation("setCodecPriorities") {
            Self.withCStringArray(prefixes) { ptrArray in
                var mutablePtrs = ptrArray
                return values.withUnsafeBufferPointer { valBuf in
                    mutablePtrs.withUnsafeMutableBufferPointer { ptrBuf in
                        pj_bridge_set_codec_priorities(
                            ptrBuf.baseAddress,
                            valBuf.baseAddress,
                            count
                        )
                    }
                }
            }
        }
    }

    public func handleIPChange() async throws {
        try await performStatusOperation("handleIPChange") {
            pj_bridge_handle_ip_change()
        }
    }

    // MARK: - Private Helpers

    private func requireInitialized() throws {
        guard isInitialized else {
            throw SIPTransportError.notInitialized
        }
    }

    private func performStatusOperation(
        _ operation: String,
        _ work: @escaping @Sendable () -> Int32
    ) async throws {
        try await performOnQueue {
            try self.requireInitialized()
            let rc = work()
            guard rc == 0 else {
                throw SIPTransportError.operationFailed(operation: operation, code: rc)
            }
        }
    }

    private func performOnQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let result = try work()
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func mapCallState(_ stateCode: Int32) -> CallState? {
        switch stateCode {
        case 1:
            return .calling
        case 2:
            return .incoming
        case 3, 4:
            return .early
        case 5:
            return .confirmed
        case 6:
            return .disconnected
        default:
            return nil
        }
    }

    private static func withOptionalCString<T>(
        _ string: String?,
        _ body: (UnsafePointer<CChar>?) throws -> T
    ) rethrows -> T {
        guard let string else {
            return try body(nil)
        }
        return try string.withCString { ptr in
            try body(ptr)
        }
    }

    private static func withCStringArray<T>(
        _ strings: [String],
        _ body: ([UnsafePointer<CChar>?]) throws -> T
    ) rethrows -> T {
        func recurse(index: Int, accumulated: [UnsafePointer<CChar>?]) throws -> T {
            if index == strings.count {
                return try body(accumulated)
            }
            return try strings[index].withCString { ptr in
                var next = accumulated
                next.append(ptr)
                return try recurse(index: index + 1, accumulated: next)
            }
        }
        return try recurse(index: 0, accumulated: [])
    }
}
