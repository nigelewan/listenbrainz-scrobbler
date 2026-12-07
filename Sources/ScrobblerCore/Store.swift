import Foundation
import SQLite3

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public struct Pending: Equatable {
    public let id: String
    public let payload: String
    public let attempts: Int
}

public struct QueueStatus: Equatable {
    public var pending: Int
    public var blocked: Int
    public var errors: [String]

    public init(pending: Int = 0, blocked: Int = 0, errors: [String] = []) {
        self.pending = pending
        self.blocked = blocked
        self.errors = errors
    }
}

enum Value {
    case int(Int64)
    case double(Double)
    case text(String)
    case null
}

/// SQLite persistence. The schema matches the earlier Python agent's database, so an existing queue carries over.
/// Each thread must use its own instance.
public final class Store {
    private var db: OpaquePointer?

    public init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(db)
            throw ScrobblerError("Cannot open database: \(message)")
        }
        sqlite3_busy_timeout(db, 10_000)
        try exec("PRAGMA journal_mode=WAL")
        try exec(
            """
            CREATE TABLE IF NOT EXISTS checkpoint (id INTEGER PRIMARY KEY CHECK (id = 1), data TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS outbox (
                id TEXT PRIMARY KEY,
                payload TEXT NOT NULL,
                attempts INTEGER NOT NULL DEFAULT 0,
                retry_at REAL NOT NULL DEFAULT 0,
                blocked INTEGER NOT NULL DEFAULT 0,
                error TEXT
            );
            CREATE TABLE IF NOT EXISTS imported (key TEXT PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS library (
                path TEXT PRIMARY KEY,
                mtime REAL NOT NULL,
                size INTEGER NOT NULL,
                recording TEXT,
                mbids TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS library_recording ON library (recording);
            """
        )
    }

    deinit { sqlite3_close(db) }

    // MARK: - Primitives

    private func fail(_ action: String) -> ScrobblerError {
        ScrobblerError("Database \(action) failed: \(String(cString: sqlite3_errmsg(db)))")
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw fail("statement") }
    }

    @discardableResult
    private func run(_ sql: String, _ params: [Value] = []) throws -> [[Value]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw fail("prepare")
        }
        defer { sqlite3_finalize(statement) }

        for (offset, param) in params.enumerated() {
            let index = Int32(offset + 1)
            switch param {
            case .int(let value): sqlite3_bind_int64(statement, index, value)
            case .double(let value): sqlite3_bind_double(statement, index, value)
            case .text(let value): sqlite3_bind_text(statement, index, value, -1, transient)
            case .null: sqlite3_bind_null(statement, index)
            }
        }

        var rows: [[Value]] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw fail("step") }

            var row: [Value] = []
            for column in 0..<sqlite3_column_count(statement) {
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: row.append(.int(sqlite3_column_int64(statement, column)))
                case SQLITE_FLOAT: row.append(.double(sqlite3_column_double(statement, column)))
                case SQLITE_TEXT:
                    row.append(.text(String(cString: sqlite3_column_text(statement, column))))
                default: row.append(.null)
                }
            }
            rows.append(row)
        }
        return rows
    }

    private static func text(_ value: Value?) -> String? {
        if case .text(let string)? = value { return string }
        return nil
    }

    private static func double(_ value: Value?) -> Double {
        switch value {
        case .double(let number)?: return number
        case .int(let number)?: return Double(number)
        default: return 0
        }
    }

    private static func int(_ value: Value?) -> Int {
        if case .int(let number)? = value { return Int(number) }
        return 0
    }

    // MARK: - Operations

    public func restore() -> Tracker {
        guard let rows = try? run("SELECT data FROM checkpoint WHERE id = 1"),
            let data = Store.text(rows.first?.first)?.data(using: .utf8),
            let session = try? JSONDecoder().decode(Session?.self, from: data)
        else { return Tracker() }
        return Tracker(session: session)
    }

    public func checkpoint(_ tracker: Tracker, _ payload: Listen?) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        let session = tracker.session
        let sessionJSON = try session.map { String(decoding: try encoder.encode($0), as: UTF8.self) } ?? "null"

        try exec("BEGIN IMMEDIATE")
        do {
            try run("INSERT OR REPLACE INTO checkpoint (id, data) VALUES (1, ?)", [.text(sessionJSON)])
            if let payload, let session {
                let payloadJSON = String(decoding: try encoder.encode(payload), as: UTF8.self)
                try run(
                    "INSERT OR IGNORE INTO outbox (id, payload) VALUES (?, ?)",
                    [.text(session.id), .text(payloadJSON)]
                )
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    public func next(now: Double) -> Pending? {
        guard
            let rows = try? run(
                """
                SELECT id, payload, attempts FROM outbox
                WHERE blocked = 0 AND retry_at <= ? ORDER BY rowid LIMIT 1
                """,
                [.double(now)]
            ),
            let row = rows.first,
            let id = Store.text(row[0]), let payload = Store.text(row[1])
        else { return nil }
        return Pending(id: id, payload: payload, attempts: Store.int(row[2]))
    }

    public func acknowledge(_ id: String) throws {
        try run("DELETE FROM outbox WHERE id = ?", [.text(id)])
    }

    public func fail(_ id: String, error: String, retryAt: Double, blocked: Bool = false) throws {
        try run(
            """
            UPDATE outbox SET attempts = attempts + 1, retry_at = ?, blocked = ?, error = ?
            WHERE id = ?
            """,
            [.double(retryAt), .int(blocked ? 1 : 0), .text(error), .text(id)]
        )
    }

    public func status() throws -> QueueStatus {
        let counts = try run("SELECT COUNT(*), COALESCE(SUM(blocked), 0) FROM outbox")
        let errors = try run(
            "SELECT DISTINCT error FROM outbox WHERE error IS NOT NULL ORDER BY error LIMIT 5"
        )
        return QueueStatus(
            pending: Store.int(counts.first?[0]),
            blocked: Store.int(counts.first?[1]),
            errors: errors.compactMap { Store.text($0.first) }
        )
    }

    public func retry() throws {
        try run("UPDATE outbox SET blocked = 0, retry_at = 0 WHERE blocked = 1")
    }

    // MARK: - Imported scrobble logs

    public func importedKeys() -> Set<String> {
        guard let rows = try? run("SELECT key FROM imported") else { return [] }
        return Set(rows.compactMap { Store.text($0.first) })
    }

    public func markImported(_ keys: [String]) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            for key in keys {
                try run("INSERT OR IGNORE INTO imported (key) VALUES (?)", [.text(key)])
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    // MARK: - Music library cache

    public func libraryFingerprints() -> [String: LibraryFingerprint] {
        guard let rows = try? run("SELECT path, mtime, size FROM library") else { return [:] }
        var result: [String: LibraryFingerprint] = [:]
        for row in rows {
            if let path = Store.text(row[0]) {
                result[path] = LibraryFingerprint(mtime: Store.double(row[1]), size: Store.int(row[2]))
            }
        }
        return result
    }

    public func upsertLibrary(_ rows: [LibraryRow]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        try exec("BEGIN IMMEDIATE")
        do {
            for row in rows {
                let json = String(decoding: try encoder.encode(row.mbids), as: UTF8.self)
                try run(
                    "INSERT OR REPLACE INTO library (path, mtime, size, recording, mbids) VALUES (?, ?, ?, ?, ?)",
                    [
                        .text(row.path), .double(row.mtime), .int(Int64(row.size)),
                        row.mbids.recordingMbid.map { .text($0) } ?? .null, .text(json),
                    ]
                )
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    public func removeLibrary(_ paths: [String]) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            for path in paths {
                try run("DELETE FROM library WHERE path = ?", [.text(path)])
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// Library tags grouped by recording ID. A field is kept only when every file for that recording agrees,
    /// so a recording on several releases never gets a guessed release.
    public func libraryMatches() -> [String: LibraryMatch] {
        guard let rows = try? run("SELECT recording, mbids FROM library WHERE recording IS NOT NULL")
        else { return [:] }

        var groups: [String: [MBIDs]] = [:]
        for row in rows {
            guard let recording = Store.text(row[0]), let text = Store.text(row[1]),
                let ids = try? JSONDecoder().decode(MBIDs.self, from: Data(text.utf8))
            else { continue }
            groups[recording, default: []].append(ids)
        }

        return groups.mapValues { (candidates: [MBIDs]) -> LibraryMatch in
            func agreed<T: Equatable>(_ path: KeyPath<MBIDs, T>) -> T? {
                let first = candidates[0][keyPath: path]
                return candidates.allSatisfy { $0[keyPath: path] == first } ? first : nil
            }
            let release = agreed(\.releaseMbid) ?? nil
            let anyRelease = candidates.contains { $0.releaseMbid != nil }
            return LibraryMatch(
                ids: MBIDs(
                    recordingMbid: candidates[0].recordingMbid,
                    trackMbid: agreed(\.trackMbid) ?? nil,
                    releaseMbid: release,
                    releaseGroupMbid: agreed(\.releaseGroupMbid) ?? nil,
                    artistMbids: agreed(\.artistMbids) ?? nil
                ),
                releaseAmbiguous: anyRelease && release == nil
            )
        }
    }
}

public struct LibraryFingerprint: Equatable {
    public let mtime: Double
    public let size: Int
}

public struct LibraryRow: Equatable {
    public let path: String
    public let mtime: Double
    public let size: Int
    public let mbids: MBIDs

    public init(path: String, mtime: Double, size: Int, mbids: MBIDs) {
        self.path = path
        self.mtime = mtime
        self.size = size
        self.mbids = mbids
    }
}

public struct LibraryMatch: Equatable {
    public let ids: MBIDs
    public let releaseAmbiguous: Bool
}
