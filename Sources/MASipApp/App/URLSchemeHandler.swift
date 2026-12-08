import Foundation
import MASipCore

enum URLSchemeHandler {
    static func extractDialTarget(from url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased() else {
            return nil
        }

        switch scheme {
        case "tel":
            return extractTelTarget(from: url)
        case "sip", "sips":
            return extractSIPTarget(from: url, scheme: scheme)
        default:
            return nil
        }
    }

    private static func extractTelTarget(from url: URL) -> String? {
        let raw = url.absoluteString
        guard let colonIndex = raw.firstIndex(of: ":") else {
            return nil
        }

        var remainder = String(raw[raw.index(after: colonIndex)...])
        if remainder.hasPrefix("//") {
            remainder = String(remainder.dropFirst(2))
        }
        if let queryIndex = remainder.firstIndex(of: "?") {
            remainder = String(remainder[..<queryIndex])
        }
        if let fragmentIndex = remainder.firstIndex(of: "#") {
            remainder = String(remainder[..<fragmentIndex])
        }
        if let semiIndex = remainder.firstIndex(of: ";") {
            remainder = String(remainder[..<semiIndex])
        }

        let decoded = remainder.removingPercentEncoding ?? remainder
        let trimmed = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "/").union(.whitespacesAndNewlines))
        let normalized = DialPlan.normalize(input: trimmed)
        return normalized.isEmpty ? nil : normalized
    }

    private static func extractSIPTarget(from url: URL, scheme: String) -> String? {
        let raw = url.absoluteString
        guard let colonIndex = raw.firstIndex(of: ":") else {
            return nil
        }

        var remainder = String(raw[raw.index(after: colonIndex)...])
        if remainder.hasPrefix("//") {
            remainder = String(remainder.dropFirst(2))
        }
        if let fragmentIndex = remainder.firstIndex(of: "#") {
            remainder = String(remainder[..<fragmentIndex])
        }

        let decoded = remainder.removingPercentEncoding ?? remainder
        var trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }

        let compact = trimmed.filter { !$0.isWhitespace && !$0.isNewline }
        guard !compact.isEmpty else {
            return nil
        }

        return "\(scheme):\(compact)"
    }
}
