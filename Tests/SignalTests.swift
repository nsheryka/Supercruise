import Foundation

@main struct Test {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            print("Pass the absolute path of the built Supercruise executable.")
            exit(2)
        }
        let channel = UUID().uuidString
        guard setenv("SUPERCRUISE_TEST_CHANNEL", channel, 1) == 0,
              EventPipe.directory.hasSuffix(".test-" + channel) else { fatalError("Test pipe unavailable") }
        defer { rmdir(EventPipe.directory) }
        let pipeReader = EventPipe()
        precondition(pipeReader.begin())
        defer { pipeReader.end() }
        func send(_ event: String, session: String?, turn: String?) throws {
            var payload = ["hook_event_name": event, "prompt": "never echo", "tool_response": "sensitive"]
            payload["session_id"] = session
            payload["turn_id"] = turn
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
            process.arguments = ["--hook"]
            var env = ProcessInfo.processInfo.environment
            env["SUPERCRUISE_TEST_CHANNEL"] = channel
            env["TMPDIR"] = "/tmp/"
            env["CODEX_INTERNAL_ORIGINATOR_OVERRIDE"] = "codex_work_desktop"
            process.environment = env
            let pipe = Pipe()
            process.standardInput = pipe
            try process.run()
            pipe.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: payload))
            pipe.fileHandleForWriting.closeFile()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
        }
        for event in ["UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse", "Stop", "Interrupt"] {
            try send(event, session: "private-session", turn: "turn-one")
        }
        let received = pipeReader.messages()
        precondition(received.map(\.event) == ["working", "working", "waiting", "working", "done", "interrupted"])
        precondition(received.allSatisfy { $0.hook && $0.key.count == 32 && $0.key == received.first?.key })
        precondition(received.allSatisfy { $0.turn?.count == 32 && $0.name != nil && $0.source == .desktop })
        let serialized = String(decoding: try JSONEncoder().encode(received), as: UTF8.self)
        for secret in ["private-session", "turn-one", "never echo", "sensitive"] {
            precondition(!serialized.contains(secret))
        }
        var events = LightEvents()
        let prefs = LightPreferences()
        func step(_ name: String, _ session: String?, _ turn: String, _ expected: Meaning) throws {
            try send(name, session: session, turn: turn)
            let messages = pipeReader.messages()
            precondition(messages.count == 1)
            events.receive(messages[0], now: 0)
            let actual = events.current(prefs, now: 0)?.meaning
            precondition(actual == expected)
        }
        try step("UserPromptSubmit", "shared", "first", .working)
        try step("UserPromptSubmit", "shared", "second", .multiple)
        try step("PermissionRequest", "shared", "first", .waiting)
        try step("PreToolUse", "shared", "second", .waiting)
        try step("PostToolUse", "shared", "first", .multiple)
        try step("Stop", "shared", "second", .working)
        try step("Interrupt", "shared", "first", .interrupted)
        try step("UserPromptSubmit", nil, "first", .working)
        try step("UserPromptSubmit", nil, "second", .multiple)
        precondition(events.active.allSatisfy { $0.id.session == nil })
        print("PASS isolated app sender, source, privacy, shared session, missing session and distinct turns")
    }
}
