import Foundation

@main struct RunnerTests {
    static func main() throws {
        let channel = UUID().uuidString
        guard setenv("SUPERCRUISE_TEST_CHANNEL", channel, 1) == 0,
              EventPipe.directory.hasSuffix(".test-" + channel) else { fatalError("No test channel") }
        defer { rmdir(EventPipe.directory) }
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("Supercruise test " + channel)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: home) }
        let defaults = UserDefaults(suiteName: channel)!
        defer { defaults.removePersistentDomain(forName: channel) }
        let helper = URL(fileURLWithPath: CommandLine.arguments[1])
        let setup = RunnerSetup(home: home, helper: helper, defaults: defaults)
        let rc = home.appendingPathComponent(".zshrc")
        let original = Data("export MY_EXISTING_SETTING=ok".utf8)
        try original.write(to: rc)
        precondition(setup.state == .available)
        try setup.install()
        try setup.install()
        precondition(setup.state == .installed && fm.contents(atPath: rc.path) == original)
        try setup.setPathBlock(true)
        try setup.setPathBlock(true)
        precondition(setup.hasPathBlock)
        let zsh = Process()
        zsh.executableURL = URL(fileURLWithPath: "/bin/zsh")
        zsh.environment = ["HOME": home.path, "PATH": "/bin:/usr/bin", "SUPERCRUISE_TEST_CHANNEL":channel]
        zsh.arguments = ["-fc", #"source "$HOME/.zshrc" && [[ "$MY_EXISTING_SETTING" == ok ]] && sc-run /usr/bin/true"#]
        try zsh.run()
        zsh.waitUntilExit()
        precondition(zsh.terminationStatus == 0)
        try setup.setPathBlock(false)
        precondition(!setup.hasPathBlock && fm.contents(atPath: rc.path) == original)
        try setup.setPathBlock(true)
        let edited = original + Data((RunnerSetup.pathBlock + "# added later\n").utf8)
        try edited.write(to: rc)
        do { try setup.setPathBlock(false); fatalError("Removed user edits") } catch RunnerSetup.SetupError.profile {}
        precondition(fm.contents(atPath: rc.path) == edited)
        try fm.removeItem(at: rc)
        try fm.createSymbolicLink(at: rc, withDestinationURL: helper)
        do { try setup.setPathBlock(true); fatalError("Followed profile symlink") } catch RunnerSetup.SetupError.profile {}
        print("PASS private install, repeat install, zsh lookup, PATH reversal, profile edits and symlink protection")

        let receiver = EventPipe()
        precondition(receiver.begin())
        defer { receiver.end() }
        func start(_ args: [String], _ input: String = "", fast: Bool = false) throws -> Process {
            let p = Process()
            p.executableURL = setup.command
            p.arguments = args
            p.currentDirectoryURL = home
            var env = ["SUPERCRUISE_TEST_CHANNEL": channel, "PATH": "/bin:/usr/bin", "FOAM_TEST": "kept"]
            if fast { env["SUPERCRUISE_TEST_FAST_TICK"] = "1" }
            p.environment = env
            let pipe = Pipe()
            p.standardInput = pipe
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            try p.run()
            if !input.isEmpty { pipe.fileHandleForWriting.write(Data(input.utf8)) }
            pipe.fileHandleForWriting.closeFile()
            return p
        }
        func read(_ pipe: Any?) -> String {
            String(decoding: (pipe as! Pipe).fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        func finish(_ p: Process, _ status: Int32) {
            p.waitUntilExit()
            precondition(p.terminationStatus == status, "Unexpected status: \(p.terminationStatus)")
        }
        let script = #"read -r line; printf '%s' "$line/$1/$FOAM_TEST"; printf 'stderr' >&2; test -L .zshrc"#
        let ok = try start(["--name", "CFD run", "--", "sh", "-c", script, "sh", "a b; $(false) CFD_SECRET_VALUE"], "abc\n")
        finish(ok, 0)
        precondition(read(ok.standardOutput) == "abc/a b; $(false) CFD_SECRET_VALUE/kept" && read(ok.standardError) == "stderr")
        let pair = receiver.messages()
        precondition(pair.map(\.event) == ["working","done"] && pair[0].key == pair[1].key)
        precondition(pair.allSatisfy { $0.source == .runner && $0.jobName == "CFD run" && !$0.hook })
        let text = String(decoding: try JSONEncoder().encode(pair), as: UTF8.self)
        for value in ["CFD_SECRET_VALUE","FOAM_TEST","stderr",home.path] {
            precondition(!text.contains(value))
        }
        finish(try start(["sh","-c","exit 42"]), 42)
        let failure = receiver.messages()
        precondition(failure.map(\.event) == ["working","error"] && failure[0].jobName == nil)
        precondition(pair[0].key != failure[0].key)
        finish(try start(["no-such-command-" + channel]), 127)
        precondition(receiver.messages().map(\.event) == ["error"])
        finish(try start(["--name","bad\nname","true"]), 64)
        finish(try start(["--help"]), 0)
        precondition(receiver.messages().isEmpty)
        print("PASS sc-run arguments, working directory, environment, stdin, stdout, stderr, exit codes and private labels")

        var events = LightEvents()
        var prefs = LightPreferences()
        func check(_ time: Double, _ meaning: Meaning, _ commands: Int, _ agents: Int) {
            precondition(events.current(prefs, now: time)?.meaning == meaning)
            precondition(events.commandCount == commands && events.agentCount == agents)
        }
        let p = try start(["--name","CFD run","sleep","6"], fast: true)
        var ticks = [EventPipe.Message]()
        for _ in 0..<100 where ticks.count < 2 {
            usleep(25_000)
            ticks += receiver.messages()
        }
        precondition(ticks.count >= 2 && ticks.allSatisfy { $0.key == ticks[0].key && $0.event == "working" })
        events.receive(ticks[0], now: 0, prefs: prefs)
        events.receive(ticks[1], now: 300, prefs: prefs)
        check(3601, .working, 1, 0)
        precondition(events.active[0].last.jobName == "CFD run")
        let agent = EventPipe.Message(event:"working",key:"agent",hook:false,turn:"turn",source:.observed)
        events.receive(agent, now: 3602, prefs: prefs)
        check(3602, .multiple, 1, 1)
        events.receive(.init(event:"done",key:"agent",hook:true,name:.Stop,turn:"turn"), now:3603,prefs:prefs)
        check(3603, .working, 1, 0)
        p.interrupt()
        finish(p, 130)
        let ended = receiver.messages()
        precondition(ended.last?.event == "interrupted" && ended.last?.key == ticks[0].key)
        events.receive(ended.last!, now:3604,prefs:prefs)
        check(3604, .interrupted, 0, 0)
        let stopped = try start(["sleep","5"])
        for _ in 0..<100 {
            usleep(20_000)
            if !receiver.messages().isEmpty { break }
        }
        stopped.terminate()
        finish(stopped, 143)
        precondition(receiver.messages().last?.event == "interrupted")
        print("PASS runner heartbeat, multi-hour expiry, mixed jobs, completion, interrupt and termination")

        events.clearAgents()
        var special = prefs.match(.working)!
        special.id = UUID()
        special.workingKind = .command
        special.color = RGB(0xFF00AA)
        prefs.rules.insert(special, at: prefs.rules.firstIndex { $0.meaning == .working }!)
        prefs = try JSONDecoder().decode(LightPreferences.self, from: JSONEncoder().encode(prefs))
        events.receive(pair[0], now:1)
        precondition(events.current(prefs, now:1)?.id == special.id)
        let sameName = try start(["--name","CFD run","sh","-c","exit 2"])
        finish(sameName, 2)
        let second = receiver.messages()
        precondition(second.count == 2 && second[0].jobName == pair[0].jobName && second[0].key != pair[0].key)
        events.receive(second[0], now:2)
        check(2,.multiple,2,0)
        events.receive(pair[1], now:3)
        check(3,.working,1,0)
        events.receive(second[1], now:4)
        check(4,.error,0,0)
        events.clearAgents()
        events.receive(agent, now:6)
        precondition(events.current(prefs, now:6)?.color == RGB(0x00FF00))
        events.receive(pair[0], now:7)
        check(7,.multiple,1,1)
        events.receive(pair[1], now:8)
        check(8,.working,0,1)
        events.clearAgents()
        events.receive(pair[0], now:10)
        events.receive(pair[1], now:12)
        check(12,.done,0,0)
        check(22,.active,0,0)
        receiver.end()
        finish(try start(["true"]), 0)
        print("PASS scoped colors, duplicate names, independent completions and command execution without a listener")

        let replacement = RunnerSetup(home: home, helper: URL(fileURLWithPath: "/usr/bin/true"), defaults: defaults)
        precondition(replacement.state == .update)
        try replacement.install()
        precondition(replacement.state == .installed && setup.state == .update)
        try setup.install()
        precondition(setup.state == .installed)
        try setup.remove()
        precondition(setup.state == .available)
        try fm.createSymbolicLink(at: setup.command, withDestinationURL: helper)
        precondition(setup.state == .conflict)
        do { try setup.install(); fatalError("Overwrote existing link") } catch RunnerSetup.SetupError.conflict {}
        try fm.removeItem(at: setup.command)
        let unrelated = Data("unrelated".utf8)
        try unrelated.write(to: setup.command)
        precondition(setup.state == .conflict)
        do { try setup.remove(); fatalError("Deleted existing file") } catch RunnerSetup.SetupError.conflict {}
        precondition(fm.contents(atPath: setup.command.path) == unrelated)
        print("PASS sc-run update, uninstall and preservation of unrelated commands")
    }
}
