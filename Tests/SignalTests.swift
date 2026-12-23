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
        for event in ["UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse", "Stop", "Interrupt"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
            process.arguments = ["--hook"]
            var env = ProcessInfo.processInfo.environment
            env["SUPERCRUISE_TEST_CHANNEL"] = channel
            env["TMPDIR"] = "/tmp/"
            process.environment = env
            let pipe = Pipe()
            process.standardInput = pipe
            try process.run()
            pipe.fileHandleForWriting.write(
                Data(
                    "{\"hook_event_name\":\"\(event)\",\"session_id\":\"1234\",\"prompt\":\"never echo\"}".utf8)
            )
            pipe.fileHandleForWriting.closeFile()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
        }
        let received = pipeReader.messages()
        precondition(received.map(\.event) == ["working", "working", "waiting", "working", "done", "done"])
        precondition(received.allSatisfy { $0.hook && $0.key.count == 32 && $0.key == received.first?.key })
        print("PASS cross-process notification of work, input and completion")
    }
}
