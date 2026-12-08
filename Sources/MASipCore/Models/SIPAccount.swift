import Foundation

public enum SIPTransportType: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case udp
    case tcp
    case tls

    public var id: String { rawValue }

    public var displayName: String {
        rawValue.uppercased()
    }
}

public enum SRTPMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case disabled
    case optional
    case mandatory

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .disabled:
            return CoreL10n.t("Disabled", vi: "Tắt (Disabled)")
        case .optional:
            return CoreL10n.t("Optional", vi: "Tùy chọn (Optional)")
        case .mandatory:
            return CoreL10n.t("Mandatory", vi: "Bắt buộc (Mandatory)")
        }
    }
}

public enum DTMFMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case rfc2833
    case sipInfo
    case inBand

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rfc2833:
            return "RFC 2833"
        case .sipInfo:
            return "SIP INFO"
        case .inBand:
            return "In-Band Audio"
        }
    }
}

public enum TransferMode: Codable, Equatable, Hashable, Sendable {
    case sipRefer
    case dtmfCode(String)
}

public enum RegistrationState: Equatable, Hashable, Sendable {
    case idle
    case registering
    case registered
    case failed(String)

    public var isRegistered: Bool {
        if case .registered = self {
            return true
        }
        return false
    }

    public var displayText: String {
        switch self {
        case .idle:
            return CoreL10n.t("Offline", vi: "Chưa đăng ký")
        case .registering:
            return CoreL10n.t("Registering...", vi: "Đang kết nối...")
        case .registered:
            return CoreL10n.t("Online", vi: "Trực tuyến")
        case .failed(let reason):
            return reason.isEmpty
                ? CoreL10n.t("Registration failed", vi: "Lỗi đăng ký")
                : CoreL10n.t("Error: \(reason)", vi: "Lỗi: \(reason)")
        }
    }
}

public struct CodecPriority: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public var isEnabled: Bool
    public var priority: Int

    public init(id: String, isEnabled: Bool = true, priority: Int) {
        self.id = id
        self.isEnabled = isEnabled
        self.priority = priority
    }
}

public struct SIPAccount: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var sipServer: String
    public var outboundProxy: String
    public var domain: String
    public var username: String
    public var authLogin: String
    public var displayName: String
    public var transport: SIPTransportType
    public var srtpMode: SRTPMode
    public var dtmfMode: DTMFMode
    public var transferMode: TransferMode
    public var stunServer: String
    public var iceEnabled: Bool
    public var keepAliveIntervalSec: Int
    public var registerRefreshSec: Int
    public var allowIPRewrite: Bool
    public var useRport: Bool
    public var dialPrefix: String
    public var autoAnswer: Bool
    public var autoAnswerDelaySec: Int
    public var autoAnswerHeaderOnly: Bool
    public var allowSelfSignedTLS: Bool
    public var clientCertPath: String?
    public var isEnabled: Bool
    public var isDefault: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        sipServer: String,
        outboundProxy: String = "",
        domain: String = "",
        username: String,
        authLogin: String = "",
        displayName: String = "",
        transport: SIPTransportType = .udp,
        srtpMode: SRTPMode = .disabled,
        dtmfMode: DTMFMode = .rfc2833,
        transferMode: TransferMode = .sipRefer,
        stunServer: String = "",
        iceEnabled: Bool = false,
        keepAliveIntervalSec: Int = 20,
        registerRefreshSec: Int = 180,
        allowIPRewrite: Bool = true,
        useRport: Bool = true,
        dialPrefix: String = "",
        autoAnswer: Bool = false,
        autoAnswerDelaySec: Int = 0,
        autoAnswerHeaderOnly: Bool = false,
        allowSelfSignedTLS: Bool = false,
        clientCertPath: String? = nil,
        isEnabled: Bool = true,
        isDefault: Bool = false
    ) {
        self.id = id
        self.name = name
        self.sipServer = sipServer
        self.outboundProxy = outboundProxy
        self.domain = domain
        self.username = username
        self.authLogin = authLogin
        self.displayName = displayName
        self.transport = transport
        self.srtpMode = srtpMode
        self.dtmfMode = dtmfMode
        self.transferMode = transferMode
        self.stunServer = stunServer
        self.iceEnabled = iceEnabled
        self.keepAliveIntervalSec = keepAliveIntervalSec
        self.registerRefreshSec = registerRefreshSec
        self.allowIPRewrite = allowIPRewrite
        self.useRport = useRport
        self.dialPrefix = dialPrefix
        self.autoAnswer = autoAnswer
        self.autoAnswerDelaySec = autoAnswerDelaySec
        self.autoAnswerHeaderOnly = autoAnswerHeaderOnly
        self.allowSelfSignedTLS = allowSelfSignedTLS
        self.clientCertPath = clientCertPath
        self.isEnabled = isEnabled
        self.isDefault = isDefault
    }

    public var effectiveDomain: String {
        let trimmedDomain = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDomain.isEmpty {
            return trimmedDomain
        }

        var server = sipServer.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = server.lowercased()
        if lower.hasPrefix("sips:") {
            server = String(server.dropFirst(5))
        } else if lower.hasPrefix("sip:") {
            server = String(server.dropFirst(4))
        }

        if let semiIndex = server.firstIndex(of: ";") {
            server = String(server[..<semiIndex])
        }

        if server.hasPrefix("[") {
            if let closeBracket = server.firstIndex(of: "]") {
                return String(server[...closeBracket])
            }
            return server
        }

        if let colonIndex = server.firstIndex(of: ":") {
            return String(server[..<colonIndex])
        }
        return server
    }

    public var effectiveAuthLogin: String {
        let trimmed = authLogin.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? username : trimmed
    }

    public static func cloudPBXTemplate(
        name: String,
        server: String,
        domain: String,
        username: String
    ) -> SIPAccount {
        SIPAccount(
            id: UUID(),
            name: name,
            sipServer: server,
            outboundProxy: "",
            domain: domain,
            username: username,
            authLogin: "",
            displayName: name,
            transport: .udp,
            srtpMode: .disabled,
            dtmfMode: .rfc2833,
            transferMode: .sipRefer,
            stunServer: "",
            iceEnabled: false,
            keepAliveIntervalSec: 20,
            registerRefreshSec: 180,
            allowIPRewrite: true,
            useRport: true,
            dialPrefix: "",
            autoAnswer: false,
            autoAnswerDelaySec: 0,
            autoAnswerHeaderOnly: false,
            allowSelfSignedTLS: false,
            clientCertPath: nil,
            isEnabled: true,
            isDefault: true
        )
    }

    public static func cloudVNTemplate(
        name: String,
        server: String,
        domain: String,
        username: String
    ) -> SIPAccount {
        cloudPBXTemplate(name: name, server: server, domain: domain, username: username)
    }
}
