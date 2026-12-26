import Foundation
import SQLite3

@main struct LocalActivityTests {
    static func main() async throws {
        // Use the same physical WAL path for both connections within this process.
        let tmp = realpath(FileManager.default.temporaryDirectory.path, nil)!
        defer { free(tmp) }
        let base = URL(fileURLWithPath: String(cString: tmp)).appendingPathComponent("Test history " + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: base) }
        let reader = LocalTurnReader(directory: base, since: 100, lookback: 60)
        do { _ = try await reader.changes(at: 100); fatalError("Expected no history") }
        catch LocalTurnReader.Failure.missing {}
        let files = try FileManager.default.contentsOfDirectory(atPath: base.path)
        precondition(files.isEmpty)

        let dbPath = base.appendingPathComponent("thread_history_1.sqlite")
        try FileManager.default.createSymbolicLink(at: dbPath, withDestinationURL: base)
        do { _ = try await reader.changes(at: 100); fatalError("Expected symlink rejection") }
        catch LocalTurnReader.Failure.unavailable {}
        try FileManager.default.removeItem(at: dbPath)
        var db: OpaquePointer?
        precondition(sqlite3_open(base.appendingPathComponent("thread_history_1.sqlite").path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func write(_ sql: String) {
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        }
        write("""
          PRAGMA journal_mode=WAL;
          CREATE TABLE placeholder(id INTEGER);
          ATTACH DATABASE '\(base.appendingPathComponent("state_5.sqlite").path.replacingOccurrences(of:"'",with:"''"))' AS catalog;
          PRAGMA catalog.journal_mode=WAL;
          CREATE TABLE catalog.threads(id TEXT PRIMARY KEY, originator TEXT, thread_source TEXT);
          INSERT INTO catalog.threads VALUES ('A','codex-tui','user'), ('B','Codex Desktop','user'),
            ('C','codex_exec','user'), ('D','codex_work_desktop','user'),
            ('E','codex-tui','guardian_review'), ('F','codex-tui','subagent'), ('G','other','user');
          """)
        do { _ = try await reader.changes(at: 100); fatalError("Expected incompatible schema") }
        catch LocalTurnReader.Failure.incompatible {}
        write("""
          CREATE TABLE thread_turns(thread_id TEXT, turn_id TEXT, status TEXT, started_at INTEGER, completed_at INTEGER);
          INSERT INTO thread_turns VALUES ('A','old','completed',90,99), ('A','stale','inProgress',20,NULL),
             ('E','review','inProgress',99,NULL), ('F','sub','inProgress',99,NULL),
             ('G','unrelated','inProgress',99,NULL), ('A','bad','unknown',99,NULL),
             ('A','first','inProgress',95,NULL);
          """)
        let first = try await reader.changes(at: 100)
        precondition(first.count == 1 && first[0].source == .observed && !first[0].hook)
        precondition(first[0].key == LightSignal.identifier("A") && first[0].turn == LightSignal.identifier("first"))
        let unchanged = try await reader.changes(at: 101)
        precondition(unchanged.isEmpty)
        var events = LightEvents()
        let prefs = LightPreferences()
        func state(_ time: Double) -> Meaning? { events.current(prefs, now: time)?.meaning }
        func hook(_ name: HookName, _ session: String, _ turn: String, _ time: Double) {
            let json = try! JSONSerialization.data(withJSONObject: ["hook_event_name": name.rawValue,
                "session_id": session, "turn_id": turn])
            events.receive(LightSignal.fromHook(json)!, now: time)
        }
        hook(.PermissionRequest,"A","first",100)
        events.receive(first[0], now: 101)
        precondition(state(101) == .waiting && events.agents.count == 1 && events.active[0].last.time == 100)
        var onlyLocal = events
        onlyLocal.disableSource(observation: false)
        precondition(onlyLocal.current(prefs, now: 101)?.meaning == .working && onlyLocal.active[0].last.source == .observed)
        var onlyHooks = events
        onlyHooks.disableSource(observation: true)
        precondition(onlyHooks.current(prefs, now: 101)?.meaning == .waiting)
        hook(.PostToolUse,"A","first",102)
        precondition(state(102) == .working)
        write("INSERT INTO thread_turns VALUES ('B','second','inProgress',102,NULL)")
        let next = try await reader.changes(at: 102)
        precondition(next.count == 1)
        events.receive(next[0], now: 102)
        hook(.UserPromptSubmit,"B","second",103)
        precondition(state(103) == .multiple && events.agents.count == 2)
        hook(.Stop,"A","first",104)
        write("UPDATE thread_turns SET status='completed',completed_at=104 WHERE turn_id='first'")
        let end = try await reader.changes(at: 105)
        precondition(end.count == 1)
        events.receive(end[0], now: 105)
        precondition(state(105) == .working && events.agents.count == 1)
        write("UPDATE thread_turns SET status='completed',completed_at=106 WHERE turn_id='second'")
        let done = try await reader.changes(at: 106)
        events.receive(done[0], now: 106)
        hook(.Stop,"B","second",109)
        events.receive(next[0], now: 110)
        precondition(state(115) == .done && state(116) == .active && events.agents.isEmpty)
        print("PASS read-only detection, missing/changed schema, filtering, overlap, permission priority and duplicate reports")

        write("""
          INSERT INTO thread_turns VALUES ('C','failure','failed',116,117),
            ('D','cancelled','interrupted',117,118),('A','vanish','inProgress',118,NULL);
          """)
        let changes = try await reader.changes(at: 118)
        precondition(changes.map(\.event) == ["error","interrupted","working"])
        events.receive(changes[0], now: 118)
        hook(.Stop,"C","failure",119)
        precondition(state(119) == .error)
        events.receive(changes[1], now: 120)
        precondition(state(120) == .error) // A separate interruption cannot dismiss the failure.
        events.clearAgents()
        events.receive(changes[2], now: 121)
        write("DELETE FROM thread_turns WHERE turn_id='vanish'")
        let vanished = try await reader.changes(at: 122)
        precondition(vanished.isEmpty && state(122) == .working)
        events.disableSource(observation: true)
        precondition(state(123) == .active)
        write("INSERT INTO thread_turns VALUES ('later','late','inProgress',124,NULL)")
        let unknown = try await reader.changes(at: 124)
        precondition(unknown.isEmpty)
        write("INSERT INTO catalog.threads VALUES ('later','codex-tui','user')")
        let delayed = try await reader.changes(at: 125)
        precondition(delayed.count == 1 && delayed[0].event == "working")
        print("PASS explicit terminal states, vanished rows, disabling, late catalog updates")
        try await idleHistory()
        try await integration(base)
    }

    static func idleHistory() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("Idle " + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: base) }
        let history = base.appendingPathComponent("thread_history_1.sqlite").path
        let catalog = base.appendingPathComponent("state_5.sqlite").path
        func open(_ path: String, _ sql: String) -> OpaquePointer {
            var db: OpaquePointer?
            precondition(sqlite3_open(path, &db) == SQLITE_OK)
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            var persist: Int32 = 0
            precondition(sqlite3_file_control(db, "main", SQLITE_FCNTL_PERSIST_WAL, &persist) == SQLITE_OK)
            return db!
        }
        sqlite3_close(open(catalog, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE threads(id TEXT PRIMARY KEY, originator TEXT, thread_source TEXT);
            INSERT INTO threads VALUES ('idle','codex-tui','user');
            """))
        sqlite3_close(open(history, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE thread_turns(thread_id TEXT, turn_id TEXT, status TEXT, started_at INTEGER, completed_at INTEGER);
            """))
        let reader = LocalTurnReader(directory: base, since: 100, lookback: 0)
        let initial = try await reader.changes(at: 100)
        let files = try FileManager.default.contentsOfDirectory(atPath: base.path)
        precondition(initial.isEmpty && files.count == 2)
        // A task can start and exit between polls, leaving no WAL.
        sqlite3_close(open(history, "INSERT INTO thread_turns VALUES ('idle','brief','completed',101,101)"))
        let brief = try await reader.changes(at: 102)
        precondition(brief.map(\.event) == ["done"])
        let writer = open(history, "INSERT INTO thread_turns VALUES ('idle','live','inProgress',103,NULL)")
        defer { sqlite3_close(writer) }
        let working = try await reader.changes(at: 103)
        precondition(working.map(\.event) == ["working"])
        precondition(sqlite3_exec(writer, "UPDATE thread_turns SET status='completed',completed_at=104 WHERE turn_id='live'",
                                  nil, nil, nil) == SQLITE_OK)
        let end = try await reader.changes(at: 104)
        precondition(end.map(\.event) == ["done"])
        print("PASS idle history without sidecars, brief task between polls and transition to live WAL")
    }

    @MainActor static func integration(_ directory: URL) async throws {
        let channel = UUID().uuidString
        guard setenv("SUPERCRUISE_TEST_CHANNEL", channel, 1) == 0,
              EventPipe.directory.hasSuffix(".test-" + channel) else { fatalError("Test pipe unavailable") }
        defer { rmdir(EventPipe.directory) }
        let name = "test.supercruise." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var prefs = LightPreferences()
        prefs.agentEvents = false
        precondition(prefs.detectLocal)
        prefs.detectLocal = true
        defaults.set(try JSONEncoder().encode(prefs), forKey: "Supercruise.lighting.v1")
        var writer: OpaquePointer?
        precondition(sqlite3_open(directory.appendingPathComponent("thread_history_1.sqlite").path, &writer) == SQLITE_OK)
        defer { sqlite3_close(writer) }
        precondition(sqlite3_exec(writer, "INSERT INTO thread_turns VALUES ('A','live','inProgress',unixepoch()-2,NULL)",nil,nil,nil) == SQLITE_OK)
        var now: TimeInterval = 100
        let controller = LightController(defaults: defaults, activityDirectory: directory, clock: { now },
            volumeNotifications: NotificationCenter(),
            applyVisibility: { _ in .missing }, access: { _ in throw DeviceError.missing })
        func tick() { controller.update(closed: false, battery: nil, thermal: .nominal) }
        tick()
        for _ in 0..<100 where controller.events.active.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        precondition(controller.detecting && !controller.listening && controller.chosenRule?.meaning == .working)
        precondition(controller.lastHook == nil && controller.events.active.first?.last.source == .observed)
        prefs.agentEvents = true
        controller.save(prefs)
        precondition(controller.listening && controller.events.localHistoryAvailable)
        func post(_ name: HookName, _ session: String, _ turn: String) {
            EventPipe.post(.init(event: name.meaning.rawValue, key: LightSignal.identifier(session), hook: true,
                                 name: name, turn: LightSignal.identifier(turn), source: .hook))
            tick()
        }
        now = 120
        post(.Stop, "A", "live")
        precondition(controller.chosenRule?.meaning == .done)
        precondition(sqlite3_exec(writer, "UPDATE thread_turns SET status='completed',completed_at=unixepoch() WHERE turn_id='live'",nil,nil,nil) == SQLITE_OK)
        now = 121
        post(.UserPromptSubmit, "extra", "brief")
        precondition(controller.chosenRule?.meaning == .done && controller.events.active.isEmpty)
        now = 124
        post(.Interrupt, "extra", "brief")
        precondition(controller.lastHook?.contains("Filtered") == true && controller.chosenRule?.meaning == .done)
        now = 130
        tick()
        precondition(controller.chosenRule?.meaning == .active)
        print("PASS local history plus isolated hook pipe preserves original completion and timer")
        controller.clearAgents()
        tick()
        try await Task.sleep(for: .milliseconds(150))
        precondition(controller.events.active.isEmpty)
        tick()
        prefs.detectLocal = false
        controller.save(prefs)
        try await Task.sleep(for: .milliseconds(100))
        precondition(!controller.detecting && controller.events.active.isEmpty)
        controller.stop(warning: false)
        await controller.drain(shutdown: true)
        print("PASS opt-in persistence, detection with receiver off, clear and shutdown isolation")
    }
}
