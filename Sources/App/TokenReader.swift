import Foundation
import SQLite3

/// Adds up the tokens each tool logged on this Mac.
enum TokenReader {
    /// The quota with token counts, or unchanged if the logs can't be read.
    static func addTokens(to quota: SourceQuota, source: QuotaSource) -> SourceQuota {
        guard let start = quota.earliestWindowStart else { return quota }
        do {
            let events: [TokenEvent]
            switch source {
            case .claude: events = try claudeEvents(since: start)
            case .codex: events = try codexEvents(since: start)
            case .gemini: events = try agyEvents(since: start)
            }
            return quota.addingTokens(from: events)
        } catch {
            NSLog("Token count failed for %@: %@", source.displayName, error.localizedDescription)
            return quota
        }
    }

    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    private static func claudeEvents(since start: Date) throws -> [TokenEvent] {
        var byID: [String: TokenEvent] = [:]
        for file in try files(in: ".claude/projects", withExtension: "jsonl", since: start) {
            for line in try lines(of: file, containing: ClaudeTokenLog.marker) {
                if let (id, event) = ClaudeTokenLog.parse(line) { byID[id] = event }
            }
        }
        return Array(byID.values)
    }

    private static func codexEvents(since start: Date) throws -> [TokenEvent] {
        var logs = try files(in: ".codex/sessions", withExtension: "jsonl", since: start)
        // Codex creates this folder only once a session has been archived.
        let archive = ".codex/archived_sessions"
        if FileManager.default.fileExists(atPath: home.appendingPathComponent(archive).path) {
            logs += try files(in: archive, withExtension: "jsonl", since: start)
        }
        return try logs.flatMap { CodexTokenLog.parse(try lines(of: $0, containing: CodexTokenLog.marker)) }
    }

    private static func agyEvents(since start: Date) throws -> [TokenEvent] {
        try files(in: ".gemini/antigravity-cli/conversations", withExtension: "db", since: start)
            .flatMap(agyEvents(in:))
    }

    private static func files(in folder: String, withExtension ext: String, since start: Date) throws -> [URL] {
        let root = home.appendingPathComponent(folder, isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.path),
              let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            throw FetchError.message("Cannot read ~/\(folder)")
        }
        return walker.compactMap { $0 as? URL }.filter { url in
            guard url.pathExtension == ext else { return false }
            // New rows of a live database sit in its -wal file.
            let dates = [url.path, url.path + "-wal"].compactMap {
                try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date
            }
            return dates.contains { $0 >= start }
        }
    }

    /// Lines holding `marker`. Searching the raw bytes skips most of the logs, which run to hundreds of MB.
    private static func lines(of file: URL, containing marker: String) throws -> [Data] {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        let needle = Array(marker.utf8)
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Data] in
            guard let base = raw.baseAddress else { return [] }
            var found: [Data] = []
            var position = 0
            var lineStart = 0
            while position < raw.count,
                  let hit = memmem(base + position, raw.count - position, needle, needle.count) {
                let hitOffset = base.distance(to: UnsafeRawPointer(hit))
                var start = hitOffset
                while start > lineStart, raw[start - 1] != 0x0A { start -= 1 }
                let end = memchr(base + hitOffset, 0x0A, raw.count - hitOffset)
                    .map { base.distance(to: UnsafeRawPointer($0)) } ?? raw.count
                found.append(Data(bytes: base + start, count: end - start))
                position = end + 1
                lineStart = position
            }
            return found
        }
    }

    private static func agyEvents(in file: URL) throws -> [TokenEvent] {
        // Opening an idle WAL database leaves -wal and -shm files in agy's folder; immutable doesn't.
        // A live one needs its -wal read, and there those files already exist.
        let walSize = (try? FileManager.default.attributesOfItem(atPath: file.path + "-wal")[.size] as? Int) ?? 0
        let uri = file.absoluteString + (walSize > 0 ? "?mode=ro" : "?immutable=1")

        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        func check(_ code: Int32, _ expected: Int32 = SQLITE_OK) throws {
            guard code == expected else {
                throw FetchError.message("\(file.lastPathComponent): \(String(cString: sqlite3_errmsg(db)))")
            }
        }
        try check(sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil))
        sqlite3_busy_timeout(db, 1000)

        var generations: OpaquePointer?
        var step: OpaquePointer?
        defer {
            sqlite3_finalize(generations)
            sqlite3_finalize(step)
        }
        try check(sqlite3_prepare_v2(db, "SELECT data FROM gen_metadata", -1, &generations, nil))
        try check(sqlite3_prepare_v2(db, "SELECT metadata FROM steps WHERE idx = ?", -1, &step, nil))

        func blob(_ statement: OpaquePointer?) -> Data {
            guard let bytes = sqlite3_column_blob(statement, 0) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
        }

        var events: [TokenEvent] = []
        var code = sqlite3_step(generations)
        while code == SQLITE_ROW {
            if let (index, usage) = AgyTokenLog.parseGeneration(blob(generations)) {
                sqlite3_reset(step)
                sqlite3_bind_int64(step, 1, Int64(index))
                if sqlite3_step(step) == SQLITE_ROW, let date = AgyTokenLog.parseStepDate(blob(step)) {
                    events.append(TokenEvent(date: date, usage: usage))
                }
            }
            code = sqlite3_step(generations)
        }
        try check(code, SQLITE_DONE)
        return events
    }
}
