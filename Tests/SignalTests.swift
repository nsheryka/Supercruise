import Foundation

@main struct Test {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            print("Pass the absolute path of the built Supercruise executable.")
            exit(2)
        }
        let pipeReader = EventPipe()
        precondition(pipeReader.begin())
        defer { pipeReader.end() }
        for event in ["UserPromptSubmit", "PermissionRequest", "Stop"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
            process.arguments = ["--hook"]
            let pipe = Pipe()
            process.standardInput = pipe
            try process.run()
            pipe.fileHandleForWriting.write(
                Data(
                    "{\"hook_event_name\":\"\(event)\",\"session_id\":\"1234\",\"prompt\":\"never echo\"}".utf8)
            )
            pipe.fileHandleForWriting.closeFile()
            process.waitUntilExit()
        }
        let received = pipeReader.messages()
        precondition(received.map(\.event) == ["working", "waiting", "done"])
        precondition(received.allSatisfy { $0.key.count == 32 && $0.key == received.first?.key })
        print("PASS cross-process notification of work, input and completion")
    }
}
