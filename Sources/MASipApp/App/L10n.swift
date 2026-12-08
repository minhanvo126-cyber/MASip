import Foundation
import MASipCore

enum L10n {
    nonisolated static func isVietnamese(_ language: AppLanguage) -> Bool {
        switch language {
        case .vi:
            return true
        case .en:
            return false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("vi")
        }
    }

    nonisolated static func t(_ en: String, vi: String, language: AppLanguage) -> String {
        isVietnamese(language) ? vi : en
    }
}

extension MASipContainer {
    var appLanguage: AppLanguage {
        settings.appLanguage
    }

    var isVI: Bool {
        L10n.isVietnamese(settings.appLanguage)
    }

    func t(_ en: String, vi: String) -> String {
        isVI ? vi : en
    }
}
