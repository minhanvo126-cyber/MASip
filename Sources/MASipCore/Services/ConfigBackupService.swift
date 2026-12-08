import Foundation

public struct ConfigBackupEnvelope: Codable, Equatable, Sendable {
    public let version: Int
    public let exportedAt: Date
    public let accounts: [SIPAccount]
    public let settings: AppSettings

    public init(
        version: Int = ConfigBackupService.currentVersion,
        exportedAt: Date = Date(),
        accounts: [SIPAccount],
        settings: AppSettings
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.accounts = accounts
        self.settings = settings
    }
}

public enum ConfigBackupError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedVersion(Int)
    case invalidJSON
    case sensitiveDataDetected

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            return CoreL10n.t("Backup file version (\(version)) is not supported.", vi: "Phiên bản tệp sao lưu (\(version)) không được hỗ trợ.")
        case .invalidJSON:
            return CoreL10n.t("Backup JSON file is invalid or corrupted.", vi: "Tệp sao lưu JSON không hợp lệ hoặc bị hỏng.")
        case .sensitiveDataDetected:
            return CoreL10n.t("Sensitive credential fields detected in exported config.", vi: "Phát hiện trường dữ liệu nhạy cảm trong cấu hình xuất ra.")
        }
    }
}

public enum ConfigBackupService {
    public static let currentVersion = 1

    private static let sensitiveKeyNames: Set<String> = [
        "password",
        "passwd",
        "secret",
        "sippassword"
    ]

    public static func exportJSON(accounts: [SIPAccount], settings: AppSettings) throws -> Data {
        let envelope = ConfigBackupEnvelope(
            version: currentVersion,
            exportedAt: Date(),
            accounts: accounts,
            settings: settings
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let data = try encoder.encode(envelope)
        if let jsonObject = try? JSONSerialization.jsonObject(with: data),
           containsSensitiveKey(in: jsonObject) {
            throw ConfigBackupError.sensitiveDataDetected
        }

        return data
    }

    public static func importJSON(_ data: Data) throws -> (accounts: [SIPAccount], settings: AppSettings) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let envelope: ConfigBackupEnvelope
        do {
            envelope = try decoder.decode(ConfigBackupEnvelope.self, from: data)
        } catch {
            throw ConfigBackupError.invalidJSON
        }

        guard (1...currentVersion).contains(envelope.version) else {
            throw ConfigBackupError.unsupportedVersion(envelope.version)
        }

        return (accounts: envelope.accounts, settings: envelope.settings)
    }

    private static func containsSensitiveKey(in jsonObject: Any) -> Bool {
        if let dict = jsonObject as? [String: Any] {
            for (key, value) in dict {
                if sensitiveKeyNames.contains(key.lowercased()) {
                    return true
                }
                if containsSensitiveKey(in: value) {
                    return true
                }
            }
        } else if let array = jsonObject as? [Any] {
            for item in array where containsSensitiveKey(in: item) {
                return true
            }
        }
        return false
    }
}
