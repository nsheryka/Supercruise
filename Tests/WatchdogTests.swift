import Foundation

@main struct WatchdogTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let stub = root.appendingPathComponent("simulator")
        let log = root.appendingPathComponent("actions")
        try Data(#"""
        #!/bin/zsh -f
        if [[ "$1" == -g ]]; then
            [[ "$scenario" == unreadable ]] && exit 1
            if [[ "$scenario" == occupied ]]; then print ' SleepDisabled 1'; else print ' SleepDisabled 0'; fi
            exit 0
        fi
        print "$3" >> actions
        if [[ "$3" == 1 ]]; then
            [[ "$scenario" == denied ]] && exit 1
            if [[ "$scenario" == signal* ]]; then
                kill -TERM "$guard_pid"
                /bin/sleep 0.1
                [[ "$scenario" == signalDenied ]] && exit 1
            fi
        elif [[ "$scenario" == retry && ! -e failed ]]; then
            touch failed
            exit 1
        fi
        exit 0
        """#.utf8).write(to: stub)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        let script = "export guard_pid=$$\n" + watchdog
            .replacingOccurrences(of: "/usr/bin/sudo -n -k /usr/bin/pmset", with: "./simulator")
            .replacingOccurrences(of: "/usr/bin/pmset -g", with: "./simulator -g")
        guard !script.contains("sudo"), !script.contains("pmset") else { fatalError("Unmocked command") }
        for (scenario, expected) in [("cancel", ""), ("occupied", ""), ("unreadable", ""), ("denied", "1"),
                                     ("signalDenied", "1"), ("signal", "10"), ("eof", "10"), ("retry", "100")] {
            try Data().write(to: log)
            let p = Process(), input = Pipe(), output = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.currentDirectoryURL = root
            p.environment = ["PATH": "/usr/bin:/bin", "scenario": scenario]
            p.arguments = ["-f", "-c", script, "test", "lock"]
            p.standardInput = input
            p.standardOutput = output
            p.standardError = output
            try p.run()
            if scenario != "cancel" { input.fileHandleForWriting.write(Data("start\nlive\n".utf8)) }
            input.fileHandleForWriting.closeFile()
            let response = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            let actions = try String(contentsOf: log, encoding: .utf8).filter { !$0.isWhitespace }
            precondition(actions == expected, "\(scenario) got \(actions) • \(response)")
            precondition(response.split(separator: "\n").contains("ready") == ["eof", "retry"].contains(scenario), scenario + response)
        }
        print("PASS mock watchdog ownership, signal during enable, refusal, EOF and restore retry")
    }
}
