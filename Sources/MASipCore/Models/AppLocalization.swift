import Foundation

public enum CoreL10n {
    private final class Storage: @unchecked Sendable {
        let lock = NSLock()
        var language: AppLanguage = .system
    }

    private static let storage = Storage()

    public static func setLanguage(_ language: AppLanguage) {
        storage.lock.lock()
        defer { storage.lock.unlock() }
        storage.language = language
    }

    public static var currentLanguage: AppLanguage {
        storage.lock.lock()
        defer { storage.lock.unlock() }
        return storage.language
    }

    public static func isVietnamese(_ language: AppLanguage? = nil) -> Bool {
        let resolved = language ?? currentLanguage
        switch resolved {
        case .vi:
            return true
        case .en:
            return false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("vi")
        }
    }

    public static func t(_ en: String, vi: String, language: AppLanguage? = nil) -> String {
        isVietnamese(language) ? vi : en
    }
}
