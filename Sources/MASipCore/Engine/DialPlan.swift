import Foundation

public enum DialPlanError: Error, Equatable, LocalizedError, Sendable {
    case emptyNumber

    public var errorDescription: String? {
        switch self {
        case .emptyNumber:
            return CoreL10n.t(
                "Phone number or SIP URI is invalid or empty.",
                vi: "Số điện thoại hoặc SIP URI không hợp lệ hoặc đang trống."
            )
        }
    }
}

public enum DialPlan {
    private static let zeroWidthCharacters: Set<Unicode.Scalar> = [
        "\u{200B}", // Zero-width space
        "\u{200C}", // Zero-width non-joiner
        "\u{200D}", // Zero-width joiner
        "\u{FEFF}"  // Byte order mark / zero-width no-break space
    ]

    public static func normalize(input: String) -> String {
        let strippedHidden = stripZeroWidthAndWhitespace(input)
        let lower = strippedHidden.lowercased()

        if lower.hasPrefix("sip:") || lower.hasPrefix("sips:") {
            return strippedHidden
        }

        var working = strippedHidden
        if lower.hasPrefix("tel:") {
            working = String(working.dropFirst(4))
        }

        let allowed = working.unicodeScalars.filter { scalar in
            let v = scalar.value
            let isDigit = v >= 48 && v <= 57        // 0-9
            let isUpper = v >= 65 && v <= 90        // A-Z
            let isLower = v >= 97 && v <= 122       // a-z
            let isSymbol = scalar == "+" || scalar == "*" || scalar == "#"
            return isDigit || isUpper || isLower || isSymbol
        }
        return String(String.UnicodeScalarView(allowed))
    }

    public static func buildTargetURI(
        rawInput: String,
        account: SIPAccount,
        applyDialPrefix: Bool = true
    ) throws -> String {
        let normalized = normalize(input: rawInput)
        guard !normalized.isEmpty else {
            throw DialPlanError.emptyNumber
        }

        let lower = normalized.lowercased()
        if lower.hasPrefix("sip:") || lower.hasPrefix("sips:") {
            let schemeLength = lower.hasPrefix("sips:") ? 5 : 4
            let remainder = normalized.dropFirst(schemeLength)
            guard !remainder.isEmpty else {
                throw DialPlanError.emptyNumber
            }
            return normalized
        }

        let prefix = applyDialPrefix ? normalize(input: account.dialPrefix) : ""
        let destination = prefix + normalized
        let domain = account.effectiveDomain

        var uri = domain.isEmpty ? "sip:\(destination)" : "sip:\(destination)@\(domain)"
        if account.transport != .udp && !uri.lowercased().contains(";transport=") {
            switch account.transport {
            case .udp:
                break
            case .tcp:
                uri += ";transport=tcp"
            case .tls:
                uri += ";transport=tls"
            }
        }
        return uri
    }

    private static func stripZeroWidthAndWhitespace(_ input: String) -> String {
        let filtered = input.unicodeScalars.filter { scalar in
            if zeroWidthCharacters.contains(scalar) {
                return false
            }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                return false
            }
            return true
        }
        return String(String.UnicodeScalarView(filtered))
    }
}
