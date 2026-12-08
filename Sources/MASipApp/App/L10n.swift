import Foundation
import MASipCore

enum L10n {
    nonisolated static func isVietnamese(_ language: AppLanguage) -> Bool {
        CoreL10n.isVietnamese(language)
    }

    nonisolated static func t(_ en: String, vi: String, language: AppLanguage) -> String {
        CoreL10n.t(en, vi: vi, language: language)
    }
}

extension MASipContainer {
    var appLanguage: AppLanguage {
        settings.appLanguage
    }

    var isVI: Bool {
        CoreL10n.isVietnamese(settings.appLanguage)
    }

    func t(_ en: String, vi: String) -> String {
        CoreL10n.t(en, vi: vi, language: settings.appLanguage)
    }
}
