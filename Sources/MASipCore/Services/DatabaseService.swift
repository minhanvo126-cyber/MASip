import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum DatabaseError: Error, LocalizedError, Equatable, Sendable {
    case openFailed(path: String, message: String)
    case prepareFailed(message: String)
    case executionFailed(message: String)
    case encodingFailed
    case decodingFailed(message: String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let path, let message):
            return CoreL10n.t("Unable to open database at '\(path)': \(message)", vi: "Không thể mở cơ sở dữ liệu tại '\(path)': \(message)")
        case .prepareFailed(let message):
            return CoreL10n.t("SQLite prepare statement error: \(message)", vi: "Lỗi chuẩn bị câu lệnh SQLite: \(message)")
        case .executionFailed(let message):
            return CoreL10n.t("SQLite execution error: \(message)", vi: "Lỗi thực thi câu lệnh SQLite: \(message)")
        case .encodingFailed:
            return CoreL10n.t("Unable to encode data to JSON for storage.", vi: "Không thể mã hóa dữ liệu sang JSON để lưu trữ.")
        case .decodingFailed(let message):
            return CoreL10n.t("Unable to decode data from database: \(message)", vi: "Không thể giải mã dữ liệu từ cơ sở dữ liệu: \(message)")
        }
    }
}

public final class DatabaseService: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.ma.masip.database")
    private var db: OpaquePointer?

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public init(path: String) throws {
        if path != ":memory:" && !path.hasPrefix("file:") {
            let url = URL(fileURLWithPath: path)
            let parent = url.deletingLastPathComponent()
            if !parent.path.isEmpty {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            }
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let openedDB = handle else {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
            if let handle {
                sqlite3_close_v2(handle)
            }
            throw DatabaseError.openFailed(path: path, message: message)
        }

        self.db = openedDB

        try queue.sync {
            try migrateLocked(isInMemory: path == ":memory:")
        }
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    // MARK: - Accounts

    public func upsertAccount(_ account: SIPAccount) throws {
        let data = try encoder.encode(account)
        guard let payload = String(data: data, encoding: .utf8) else {
            throw DatabaseError.encodingFailed
        }

        try queue.sync {
            let sql = """
            INSERT INTO accounts (id, name, username, sip_server, is_enabled, is_default, payload_json, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                name = excluded.name,
                username = excluded.username,
                sip_server = excluded.sip_server,
                is_enabled = excluded.is_enabled,
                is_default = excluded.is_default,
                payload_json = excluded.payload_json,
                updated_at = excluded.updated_at;
            """

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, index: 1, value: account.id.uuidString)
            bindText(stmt, index: 2, value: account.name)
            bindText(stmt, index: 3, value: account.username)
            bindText(stmt, index: 4, value: account.sipServer)
            sqlite3_bind_int(stmt, 5, account.isEnabled ? 1 : 0)
            sqlite3_bind_int(stmt, 6, account.isDefault ? 1 : 0)
            bindText(stmt, index: 7, value: payload)
            sqlite3_bind_double(stmt, 8, Date().timeIntervalSince1970)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
            }
        }
    }

    public func fetchAccounts() throws -> [SIPAccount] {
        try queue.sync {
            let sql = """
            SELECT payload_json
            FROM accounts
            ORDER BY is_default DESC, name COLLATE NOCASE ASC;
            """

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            var accounts: [SIPAccount] = []
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_ROW {
                    let json = columnString(stmt, index: 0)
                    guard let data = json.data(using: .utf8) else {
                        throw DatabaseError.decodingFailed(message: CoreL10n.t("Account payload is not valid UTF-8.", vi: "Dữ liệu tài khoản không phải UTF-8."))
                    }
                    do {
                        accounts.append(try decoder.decode(SIPAccount.self, from: data))
                    } catch {
                        throw DatabaseError.decodingFailed(message: error.localizedDescription)
                    }
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
                }
            }
            return accounts
        }
    }

    public func deleteAccount(id: UUID) throws {
        try queue.sync {
            let sql = "DELETE FROM accounts WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, index: 1, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
            }
        }
    }

    // MARK: - Call Logs

    public func insertCallLog(_ entry: CallLogEntry) throws {
        try queue.sync {
            let sql = """
            INSERT INTO call_logs (
                id, account_id, direction, outcome, remote_uri, remote_name,
                started_at, duration_sec, sip_status_code, note, recording_path
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                account_id = excluded.account_id,
                direction = excluded.direction,
                outcome = excluded.outcome,
                remote_uri = excluded.remote_uri,
                remote_name = excluded.remote_name,
                started_at = excluded.started_at,
                duration_sec = excluded.duration_sec,
                sip_status_code = excluded.sip_status_code,
                note = excluded.note,
                recording_path = excluded.recording_path;
            """

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, index: 1, value: entry.id.uuidString)
            bindText(stmt, index: 2, value: entry.accountId.uuidString)
            bindText(stmt, index: 3, value: entry.direction.rawValue)
            bindText(stmt, index: 4, value: entry.outcome.rawValue)
            bindText(stmt, index: 5, value: entry.remoteURI)
            bindOptionalText(stmt, index: 6, value: entry.remoteName)
            sqlite3_bind_double(stmt, 7, entry.startedAt.timeIntervalSince1970)
            sqlite3_bind_int(stmt, 8, Int32(entry.durationSec))
            sqlite3_bind_int(stmt, 9, Int32(entry.sipStatusCode))
            bindText(stmt, index: 10, value: entry.note)
            bindOptionalText(stmt, index: 11, value: entry.recordingPath)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
            }
        }
    }

    public func updateCallNote(callId: UUID, note: String) throws {
        try queue.sync {
            let sql = "UPDATE call_logs SET note = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, index: 1, value: note)
            bindText(stmt, index: 2, value: callId.uuidString)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
            }
        }
    }

    public func updateRecordingPath(callId: UUID, path: String) throws {
        try queue.sync {
            let sql = "UPDATE call_logs SET recording_path = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, index: 1, value: path)
            bindText(stmt, index: 2, value: callId.uuidString)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
            }
        }
    }

    public func fetchCallLogs(
        filterMissedOnly: Bool = false,
        search: String = "",
        limit: Int = 200
    ) throws -> [CallLogEntry] {
        guard limit > 0 else { return [] }
        let trimmedSearch = search.trimmingCharacters(in: .whitespacesAndNewlines)

        return try queue.sync {
            var sql = """
            SELECT id, account_id, direction, outcome, remote_uri, remote_name,
                   started_at, duration_sec, sip_status_code, note, recording_path
            FROM call_logs
            """
            if filterMissedOnly {
                sql += " WHERE (direction = 'missed' OR outcome = 'missed')"
            }
            sql += " ORDER BY started_at DESC"
            if trimmedSearch.isEmpty {
                sql += " LIMIT ?"
            }
            sql += ";"

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            if trimmedSearch.isEmpty {
                sqlite3_bind_int(stmt, 1, Int32(limit))
            }

            var results: [CallLogEntry] = []
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_ROW {
                    let idString = columnString(stmt, index: 0)
                    let accountIdString = columnString(stmt, index: 1)
                    let directionRaw = columnString(stmt, index: 2)
                    let outcomeRaw = columnString(stmt, index: 3)
                    let remoteURI = columnString(stmt, index: 4)
                    let remoteName = columnOptionalString(stmt, index: 5)
                    let startedAtEpoch = sqlite3_column_double(stmt, 6)
                    let durationSec = Int(sqlite3_column_int(stmt, 7))
                    let sipStatusCode = Int(sqlite3_column_int(stmt, 8))
                    let note = columnString(stmt, index: 9)
                    let recordingPath = columnOptionalString(stmt, index: 10)

                    guard let id = UUID(uuidString: idString),
                          let accountId = UUID(uuidString: accountIdString),
                          let direction = CallDirection(rawValue: directionRaw),
                          let outcome = CallOutcome(rawValue: outcomeRaw) else {
                        throw DatabaseError.decodingFailed(message: CoreL10n.t("Invalid call log entry.", vi: "Bản ghi lịch sử cuộc gọi không hợp lệ."))
                    }

                    let entry = CallLogEntry(
                        id: id,
                        accountId: accountId,
                        direction: direction,
                        outcome: outcome,
                        remoteURI: remoteURI,
                        remoteName: remoteName,
                        startedAt: Date(timeIntervalSince1970: startedAtEpoch),
                        durationSec: durationSec,
                        sipStatusCode: sipStatusCode,
                        note: note,
                        recordingPath: recordingPath
                    )

                    if !trimmedSearch.isEmpty {
                        let matchesURI = entry.remoteURI.localizedCaseInsensitiveContains(trimmedSearch)
                        let matchesName = entry.remoteName?.localizedCaseInsensitiveContains(trimmedSearch) ?? false
                        let matchesNote = entry.note.localizedCaseInsensitiveContains(trimmedSearch)
                        guard matchesURI || matchesName || matchesNote else {
                            continue
                        }
                    }

                    results.append(entry)
                    if results.count >= limit {
                        break
                    }
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
                }
            }

            return results
        }
    }

    public func deleteCallLog(id: UUID) throws {
        try queue.sync {
            let sql = "DELETE FROM call_logs WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, index: 1, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
            }
        }
    }

    public func clearCallLogs() throws {
        try queue.sync {
            try executeLocked("DELETE FROM call_logs;")
        }
    }

    // MARK: - Contacts

    public func upsertContact(_ contact: ContactEntry) throws {
        try queue.sync {
            let sql = """
            INSERT INTO contacts (
                id, name, primary_number, secondary_number, company, notes, is_system_contact, updated_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                name = excluded.name,
                primary_number = excluded.primary_number,
                secondary_number = excluded.secondary_number,
                company = excluded.company,
                notes = excluded.notes,
                is_system_contact = excluded.is_system_contact,
                updated_at = excluded.updated_at;
            """

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, index: 1, value: contact.id.uuidString)
            bindText(stmt, index: 2, value: contact.name)
            bindText(stmt, index: 3, value: contact.primaryNumber)
            bindOptionalText(stmt, index: 4, value: contact.secondaryNumber)
            bindOptionalText(stmt, index: 5, value: contact.company)
            bindOptionalText(stmt, index: 6, value: contact.notes)
            sqlite3_bind_int(stmt, 7, contact.isSystemContact ? 1 : 0)
            sqlite3_bind_double(stmt, 8, Date().timeIntervalSince1970)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
            }
        }
    }

    public func searchContacts(query: String = "") throws -> [ContactEntry] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        return try queue.sync {
            let sql = """
            SELECT id, name, primary_number, secondary_number, company, notes, is_system_contact
            FROM contacts
            ORDER BY name COLLATE NOCASE ASC;
            """

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            var contacts: [ContactEntry] = []
            while true {
                let step = sqlite3_step(stmt)
                if step == SQLITE_ROW {
                    let idString = columnString(stmt, index: 0)
                    guard let id = UUID(uuidString: idString) else {
                        throw DatabaseError.decodingFailed(message: CoreL10n.t("Invalid contact UUID.", vi: "UUID liên hệ không hợp lệ."))
                    }

                    let entry = ContactEntry(
                        id: id,
                        name: columnString(stmt, index: 1),
                        primaryNumber: columnString(stmt, index: 2),
                        secondaryNumber: columnOptionalString(stmt, index: 3),
                        company: columnOptionalString(stmt, index: 4),
                        notes: columnOptionalString(stmt, index: 5),
                        isSystemContact: sqlite3_column_int(stmt, 6) != 0
                    )

                    if !trimmedQuery.isEmpty {
                        let matchesName = entry.name.localizedCaseInsensitiveContains(trimmedQuery)
                        let matchesPrimary = entry.primaryNumber.localizedCaseInsensitiveContains(trimmedQuery)
                        let matchesSecondary = entry.secondaryNumber?.localizedCaseInsensitiveContains(trimmedQuery) ?? false
                        let matchesCompany = entry.company?.localizedCaseInsensitiveContains(trimmedQuery) ?? false
                        let matchesNotes = entry.notes?.localizedCaseInsensitiveContains(trimmedQuery) ?? false
                        guard matchesName || matchesPrimary || matchesSecondary || matchesCompany || matchesNotes else {
                            continue
                        }
                    }

                    contacts.append(entry)
                } else if step == SQLITE_DONE {
                    break
                } else {
                    throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
                }
            }

            return contacts
        }
    }

    public func deleteContact(id: UUID) throws {
        try queue.sync {
            let sql = "DELETE FROM contacts WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, index: 1, value: id.uuidString)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
            }
        }
    }

    // MARK: - Settings

    public func saveSettings(_ settings: AppSettings) throws {
        let data = try encoder.encode(settings)
        guard let payload = String(data: data, encoding: .utf8) else {
            throw DatabaseError.encodingFailed
        }

        try queue.sync {
            let sql = """
            INSERT INTO settings (id, payload_json, updated_at)
            VALUES (1, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                payload_json = excluded.payload_json,
                updated_at = excluded.updated_at;
            """

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, index: 1, value: payload)
            sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)

            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
            }
        }
    }

    public func loadSettings() throws -> AppSettings {
        try queue.sync {
            let sql = "SELECT payload_json FROM settings WHERE id = 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
            }
            defer { sqlite3_finalize(stmt) }

            let step = sqlite3_step(stmt)
            if step == SQLITE_ROW {
                let json = columnString(stmt, index: 0)
                guard let data = json.data(using: .utf8) else {
                    throw DatabaseError.decodingFailed(message: CoreL10n.t("Settings payload is not valid UTF-8.", vi: "Dữ liệu cài đặt không phải UTF-8."))
                }
                do {
                    return try decoder.decode(AppSettings.self, from: data)
                } catch {
                    throw DatabaseError.decodingFailed(message: error.localizedDescription)
                }
            } else if step == SQLITE_DONE {
                return AppSettings()
            } else {
                throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
            }
        }
    }

    // MARK: - Migrations & Helpers

    private func migrateLocked(isInMemory: Bool) throws {
        try executeLocked("PRAGMA foreign_keys = ON;")
        if !isInMemory {
            try executeLocked("PRAGMA journal_mode = WAL;")
        }

        try executeLocked("""
        CREATE TABLE IF NOT EXISTS schema_version (
            version INTEGER NOT NULL PRIMARY KEY
        );
        """)

        let currentVersion = try querySingleIntLocked("SELECT COALESCE(MAX(version), 0) FROM schema_version;")

        if currentVersion < 1 {
            try executeLocked("""
            CREATE TABLE IF NOT EXISTS accounts (
                id TEXT NOT NULL PRIMARY KEY,
                name TEXT NOT NULL,
                username TEXT NOT NULL,
                sip_server TEXT NOT NULL,
                is_enabled INTEGER NOT NULL,
                is_default INTEGER NOT NULL,
                payload_json TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            """)

            try executeLocked("""
            CREATE TABLE IF NOT EXISTS call_logs (
                id TEXT NOT NULL PRIMARY KEY,
                account_id TEXT NOT NULL,
                direction TEXT NOT NULL,
                outcome TEXT NOT NULL,
                remote_uri TEXT NOT NULL,
                remote_name TEXT,
                started_at REAL NOT NULL,
                duration_sec INTEGER NOT NULL,
                sip_status_code INTEGER NOT NULL,
                note TEXT NOT NULL,
                recording_path TEXT
            );
            """)

            try executeLocked("CREATE INDEX IF NOT EXISTS idx_call_logs_started_at ON call_logs(started_at DESC);")

            try executeLocked("""
            CREATE TABLE IF NOT EXISTS contacts (
                id TEXT NOT NULL PRIMARY KEY,
                name TEXT NOT NULL,
                primary_number TEXT NOT NULL,
                secondary_number TEXT,
                company TEXT,
                notes TEXT,
                is_system_contact INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL
            );
            """)

            try executeLocked("CREATE INDEX IF NOT EXISTS idx_contacts_name ON contacts(name);")

            try executeLocked("""
            CREATE TABLE IF NOT EXISTS settings (
                id INTEGER NOT NULL PRIMARY KEY CHECK (id = 1),
                payload_json TEXT NOT NULL,
                updated_at REAL NOT NULL
            );
            """)

            try executeLocked("INSERT OR REPLACE INTO schema_version (version) VALUES (1);")
        }
    }

    private func executeLocked(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? lastErrorMessageLocked()
            sqlite3_free(errMsg)
            throw DatabaseError.executionFailed(message: message)
        }
    }

    private func querySingleIntLocked(_ sql: String) throws -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw DatabaseError.prepareFailed(message: lastErrorMessageLocked())
        }
        defer { sqlite3_finalize(stmt) }

        let step = sqlite3_step(stmt)
        if step == SQLITE_ROW {
            return Int(sqlite3_column_int(stmt, 0))
        } else if step == SQLITE_DONE {
            return 0
        } else {
            throw DatabaseError.executionFailed(message: lastErrorMessageLocked())
        }
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnString(_ stmt: OpaquePointer?, index: Int32) -> String {
        guard let cString = sqlite3_column_text(stmt, index) else {
            return ""
        }
        return String(cString: cString)
    }

    private func columnOptionalString(_ stmt: OpaquePointer?, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cString = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: cString)
    }

    private func lastErrorMessageLocked() -> String {
        guard let db else { return "Database closed" }
        return String(cString: sqlite3_errmsg(db))
    }
}
