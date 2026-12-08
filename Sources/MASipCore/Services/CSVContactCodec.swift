import Foundation

public enum CSVContactCodecError: Error, LocalizedError, Equatable, Sendable {
    case emptyInput
    case missingRequiredColumns
    case malformedCSV(line: Int)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return CoreL10n.t("CSV file is empty.", vi: "Tệp CSV rỗng.")
        case .missingRequiredColumns:
            return CoreL10n.t("CSV file is missing required Name or Number column.", vi: "Tệp CSV thiếu cột Tên (Name) hoặc Số điện thoại (Number).")
        case .malformedCSV(let line):
            return CoreL10n.t("Invalid CSV syntax on line \(line) (unclosed quotes).", vi: "Định dạng CSV không hợp lệ ở dòng \(line) (thiếu dấu ngoặc kép đóng).")
        }
    }
}

public enum CSVContactCodec {
    private static let exportHeader = "Name,Number,Secondary,Company,Notes"

    public static func exportCSV(contacts: [ContactEntry]) -> String {
        var lines: [String] = [exportHeader]
        lines.reserveCapacity(contacts.count + 1)

        for contact in contacts {
            let fields = [
                contact.name,
                contact.primaryNumber,
                contact.secondaryNumber ?? "",
                contact.company ?? "",
                contact.notes ?? ""
            ]
            lines.append(fields.map(escapeRFC4180).joined(separator: ","))
        }

        return lines.joined(separator: "\n") + "\n"
    }

    public static func importCSV(_ csv: String) throws -> [ContactEntry] {
        var cleaned = csv
        if cleaned.hasPrefix("\u{FEFF}") {
            cleaned.removeFirst()
        }

        guard !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CSVContactCodecError.emptyInput
        }

        let rows = try parseRFC4180Rows(cleaned)
        guard let headerRow = rows.first else {
            throw CSVContactCodecError.emptyInput
        }

        let mapping = mapHeaderColumns(headerRow)
        guard let nameIdx = mapping.name, let numberIdx = mapping.primaryNumber else {
            throw CSVContactCodecError.missingRequiredColumns
        }

        var contacts: [ContactEntry] = []
        for row in rows.dropFirst() {
            if row.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                continue
            }

            let rawName = fieldValue(row, index: nameIdx)
            let rawPrimary = fieldValue(row, index: numberIdx)

            let primary = rawPrimary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !primary.isEmpty else {
                continue
            }

            let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = trimmedName.isEmpty ? primary : trimmedName

            let secondary = optionalTrimmedField(row, index: mapping.secondaryNumber)
            let company = optionalTrimmedField(row, index: mapping.company)
            let notes = optionalTrimmedField(row, index: mapping.notes)

            contacts.append(
                ContactEntry(
                    name: name,
                    primaryNumber: primary,
                    secondaryNumber: secondary,
                    company: company,
                    notes: notes
                )
            )
        }

        return contacts
    }

    // MARK: - Helpers

    private struct HeaderMapping {
        var name: Int?
        var primaryNumber: Int?
        var secondaryNumber: Int?
        var company: Int?
        var notes: Int?
    }

    private static let nameAliases: Set<String> = [
        "name", "tên", "ten", "display name", "displayname", "họ tên", "ho ten", "full name", "fullname", "contact"
    ]

    private static let primaryAliases: Set<String> = [
        "number", "phone", "primary", "primary number", "primarynumber", "phone number", "phonenumber",
        "số điện thoại", "so dien thoai", "số chính", "so chinh", "sdt", "sđt", "extension", "ext"
    ]

    private static let secondaryAliases: Set<String> = [
        "secondary", "secondary number", "secondarynumber", "mobile", "số phụ", "so phu", "di động", "di dong"
    ]

    private static let companyAliases: Set<String> = [
        "company", "công ty", "cong ty", "nhóm", "nhom", "group", "organization", "org"
    ]

    private static let notesAliases: Set<String> = [
        "notes", "note", "ghi chú", "ghi chu", "comment", "comments", "description"
    ]

    private static func mapHeaderColumns(_ header: [String]) -> HeaderMapping {
        var mapping = HeaderMapping()
        for (index, rawColumn) in header.enumerated() {
            let normalized = rawColumn
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()

            if mapping.name == nil && nameAliases.contains(normalized) {
                mapping.name = index
            } else if mapping.primaryNumber == nil && primaryAliases.contains(normalized) {
                mapping.primaryNumber = index
            } else if mapping.secondaryNumber == nil && secondaryAliases.contains(normalized) {
                mapping.secondaryNumber = index
            } else if mapping.company == nil && companyAliases.contains(normalized) {
                mapping.company = index
            } else if mapping.notes == nil && notesAliases.contains(normalized) {
                mapping.notes = index
            }
        }
        return mapping
    }

    private static func fieldValue(_ row: [String], index: Int?) -> String {
        guard let index, index >= 0, index < row.count else {
            return ""
        }
        return row[index]
    }

    private static func optionalTrimmedField(_ row: [String], index: Int?) -> String? {
        let trimmed = fieldValue(row, index: index).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func escapeRFC4180(_ value: String) -> String {
        let needsQuotes = value.contains(",")
            || value.contains("\"")
            || value.contains("\n")
            || value.contains("\r")
        guard needsQuotes else {
            return value
        }
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private static func parseRFC4180Rows(_ input: String) throws -> [[String]] {
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        var fieldStartLine = 1
        var currentLine = 1

        let chars = Array(input)
        var i = 0

        while i < chars.count {
            let ch = chars[i]

            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 2
                        continue
                    } else {
                        inQuotes = false
                        i += 1
                        continue
                    }
                } else {
                    if ch == "\n" || ch == "\r\n" || ch == "\r" {
                        currentLine += 1
                    }
                    currentField.append(ch)
                    i += 1
                    continue
                }
            } else {
                if ch == "\"" && currentField.isEmpty {
                    inQuotes = true
                    fieldStartLine = currentLine
                    i += 1
                    continue
                } else if ch == "," {
                    currentRow.append(currentField)
                    currentField = ""
                    i += 1
                    continue
                } else if ch == "\r\n" || ch == "\n" || ch == "\r" {
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                    currentLine += 1
                    i += 1
                    continue
                } else {
                    currentField.append(ch)
                    i += 1
                    continue
                }
            }
        }

        if inQuotes {
            throw CSVContactCodecError.malformedCSV(line: fieldStartLine)
        }

        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            rows.append(currentRow)
        }

        return rows
    }
}
