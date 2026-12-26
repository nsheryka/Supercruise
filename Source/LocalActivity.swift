import Foundation
import SQLite3

// One reader per observation session. The actor serializes all SQLite access off the main thread.
// Keep the WAL reader open across CLI exits, but finish each statement before sleeping.
actor LocalTurnReader {
    enum Failure: Error { case missing, unavailable, incompatible }
    static var directory: URL {
        let env = ProcessInfo.processInfo.environment
        for key in ["CODEX_SQLITE_HOME", "CODEX_HOME"] {
            if let path = env[key], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    private let history: URL
    private let catalog: URL
    private let since: Int64
    private let earliestStart: Int64
    private var db: OpaquePointer?
    private var identity: [DatabaseFile] = []
    private var versions: [Int64] = []
    private var previous = [AgentID: Meaning]()

    init(directory: URL, since: Int64, lookback: Int64) {
        history = directory.appendingPathComponent("thread_history_1.sqlite")
        catalog = directory.appendingPathComponent("state_5.sqlite")
        self.since = since
        earliestStart = since - lookback
    }

    deinit { if let db { sqlite3_close_v2(db) } }

    private func close() {
        if let db { sqlite3_close_v2(db) }
        db = nil
        versions.removeAll()
    }

    // A clean CLI exit can checkpoint the database and remove both WAL files.
    // macOS SQLite cannot always reopen that file read-only in normal WAL mode.
    // Only treat a clean, unchanged file as a snapshot. Reconnect on any writer
    // transition, and discard a sample if a snapshot changed during the read.
    private struct DatabaseFile: Equatable {
        let inode: UInt64
        let wal: UInt64?
        let modified: Int
        let nanos: Int

        init(_ url: URL) throws {
            func info(_ suffix: String) throws -> stat? {
                var st = stat()
                if lstat(url.path + suffix, &st) != 0 {
                    if errno == ENOENT { return nil }
                    throw Failure.unavailable
                }
                guard st.st_mode & S_IFMT == S_IFREG, st.st_uid == getuid() else { throw Failure.unavailable }
                return st
            }
            guard let file = try info("") else { throw Failure.missing }
            inode = file.st_ino
            wal = try info("-wal")?.st_ino
            let shared = try info("-shm")
            guard (wal == nil) == (shared == nil), try info("-journal") == nil else { throw Failure.unavailable }
            modified = wal == nil ? file.st_mtimespec.tv_sec : 0
            nanos = wal == nil ? file.st_mtimespec.tv_nsec : 0
        }

        func uri(_ url: URL) -> String {
            url.absoluteString + (wal == nil ? "?mode=ro&immutable=1" : "?mode=ro")
        }
    }

    private func fileIdentity() throws -> [DatabaseFile] {
        try [DatabaseFile(history), DatabaseFile(catalog)]
    }

    private func statement(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        let code = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard code == SQLITE_OK, let stmt else {
            throw code == SQLITE_ERROR ? Failure.incompatible : Failure.unavailable
        }
        return stmt
    }

    private func scalar(_ sql: String) throws -> Int64 {
        let stmt = try statement(sql)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw Failure.unavailable }
        return sqlite3_column_int64(stmt, 0)
    }

    private func connect() throws {
        let files = try fileIdentity()
        if db != nil && files == identity { return }
        close()
        identity = files
        // Foundation can normalize /private/var back to /var, a symlink on macOS.
        // Resolve only the directory. SQLite must still reject symlinked files.
        guard let path = realpath(history.deletingLastPathComponent().path, nil) else { throw Failure.unavailable }
        defer { free(path) }
        let folder = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW
        let main = files[0].uri(folder.appendingPathComponent(history.lastPathComponent))
        guard sqlite3_open_v2(main, &db, flags, nil) == SQLITE_OK else { throw Failure.unavailable }
        sqlite3_busy_timeout(db, 80)
        guard sqlite3_exec(db, "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY;",
                           nil, nil, nil) == SQLITE_OK else { throw Failure.unavailable }
        let stmt = try statement("ATTACH DATABASE ? AS catalog")
        defer { sqlite3_finalize(stmt) }
        let uri = files[1].uri(folder.appendingPathComponent(catalog.lastPathComponent))
        let attached = uri.withCString { path -> Bool in
            sqlite3_bind_text(stmt, 1, path, -1, nil) == SQLITE_OK && sqlite3_step(stmt) == SQLITE_DONE
        }
        guard attached, sqlite3_db_readonly(db, "main") == 1,
              sqlite3_db_readonly(db, "catalog") == 1 else { throw Failure.unavailable }
        guard try scalar("SELECT count(*) FROM main.sqlite_schema WHERE type='table' AND name='thread_turns'") == 1,
              try scalar("SELECT count(*) FROM catalog.sqlite_schema WHERE type='table' AND name='threads'") == 1
        else { throw Failure.incompatible }
    }

    // Only user turns. Never select message, title, path, command or error payload columns.
    // Limit the search even when the user's local history spans years.
    private static let query = """
        SELECT t.thread_id, t.turn_id, t.status
        FROM (SELECT rowid AS n, thread_id, turn_id, status, started_at, completed_at
              FROM main.thread_turns ORDER BY rowid DESC LIMIT 512) t
        JOIN catalog.threads c ON c.id = t.thread_id
        WHERE c.thread_source = 'user'
          AND c.originator IN ('codex-tui','codex_exec','Codex Desktop','codex_work_desktop')
          AND length(t.thread_id) BETWEEN 1 AND 128 AND length(t.turn_id) BETWEEN 1 AND 128
          AND t.started_at >= ?1 AND t.started_at <= ?2
          AND ((t.status IN ('inProgress','in_progress','running') AND t.completed_at IS NULL)
            OR (t.status IN ('completed','interrupted','failed') AND t.completed_at BETWEEN ?3 AND ?2))
        ORDER BY coalesce(t.completed_at,t.started_at),t.n
        """

    func changes(at now: Int64) throws -> [EventPipe.Message] {
        do {
            try connect()
            let current = try [scalar("PRAGMA main.data_version"), scalar("PRAGMA catalog.data_version")]
            guard current != versions else { return [] }
            let stmt = try statement(Self.query)
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, earliestStart)
            sqlite3_bind_int64(stmt, 2, now + 1)
            sqlite3_bind_int64(stmt, 3, max(since, now - 15))
            var snapshot = [AgentID: Meaning]()
            var messages = [EventPipe.Message]()
            while true {
                let result = sqlite3_step(stmt)
                if result == SQLITE_DONE { break }
                guard result == SQLITE_ROW else { throw Failure.unavailable }
                guard let session = sqlite3_column_text(stmt, 0), let turn = sqlite3_column_text(stmt, 1),
                      let status = sqlite3_column_text(stmt, 2) else { continue }
                let meaning: Meaning
                switch String(cString: status) {
                case "inProgress", "in_progress", "running": meaning = .working
                case "completed": meaning = .done
                case "interrupted": meaning = .interrupted
                case "failed": meaning = .error
                default: continue
                }
                let message = EventPipe.Message(event: meaning.rawValue,
                    key: LightSignal.identifier(String(cString: session)), hook: false,
                    turn: LightSignal.identifier(String(cString: turn)), source: .observed)
                let id = AgentID(message)
                snapshot[id] = meaning
                if previous[id] != meaning { messages.append(message) }
            }
            guard try fileIdentity() == identity else { throw Failure.unavailable }
            // A vanished row isn't a successful completion. The idle timeout still applies.
            previous = snapshot
            versions = current
            return messages
        } catch {
            close()
            throw error
        }
    }
}

@MainActor
final class LocalActivityMonitor {
    private let directory: URL
    private var reader: LocalTurnReader?
    private(set) var watching = false
    private var pending = false
    private var retryAt: TimeInterval = 0
    private var clearedAt: Int64?

    init(directory: URL) { self.directory = directory }

    func reset(cleared: Bool = false) {
        reader = nil
        watching = false
        retryAt = 0
        clearedAt = cleared ? Int64(Date().timeIntervalSince1970) + 1 : nil
    }

    func poll(now: TimeInterval, timeout: TimeInterval,
              deliver: @escaping @MainActor (String, [EventPipe.Message]) -> Void) {
        guard !pending, now >= retryAt else { return }
        let timestamp = Int64(Date().timeIntervalSince1970)
        if reader == nil {
            reader = LocalTurnReader(directory: directory, since: clearedAt ?? timestamp,
                                     lookback: clearedAt == nil ? Int64(timeout) : 0)
        }
        guard let reader else { return }
        pending = true
        Task(priority: .utility) { [weak self] in
            let messages: [EventPipe.Message]
            let status: String
            let nextPoll: TimeInterval
            do {
                messages = try await reader.changes(at: timestamp)
                nextPoll = 0
                status = "Watching local turns"
            } catch {
                messages = []
                switch error {
                case LocalTurnReader.Failure.missing:
                    nextPoll = now + 2
                    status = "Waiting for local Codex history"
                case LocalTurnReader.Failure.incompatible:
                    nextPoll = now + 10
                    status = "Unsupported Codex history format"
                default:
                    nextPoll = now + 2
                    status = "Local history unavailable"
                }
            }
            guard let self else { return }
            self.pending = false
            guard self.reader === reader else { return }
            self.watching = nextPoll == 0
            self.retryAt = nextPoll
            deliver(status, messages)
        }
    }
}
