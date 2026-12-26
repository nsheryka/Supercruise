import AppKit

// Runs without a card. The self-test uses a child copy of this binary as its sender.
@main struct RecoveryTests {
    // Use a disposable home and cancel at the prompt. No installed app is required
    // because the script checks config.toml before checking Applications.
    static func checkInstaller(home: URL, conflict: Bool) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "Codex Events.command"]
        process.environment = ["HOME": home.path, "CODEX_HOME": home.appendingPathComponent(".codex").path,
                               "PATH": "/usr/bin:/bin"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        input.fileHandleForWriting.write(Data("CANCEL\n".utf8))
        input.fileHandleForWriting.closeFile()
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if conflict {
            precondition(process.terminationStatus == 1 && text.contains("Inline hooks detected"), text)
        } else {
            precondition(text.contains("Type ADD") || text.contains("Install Supercruise"), text)
        }
    }

    @MainActor static func main() async throws {
        if LightSignal.run(CommandLine.arguments) { return }
        let channel = UUID().uuidString
        guard setenv("SUPERCRUISE_TEST_CHANNEL", channel, 1) == 0,
              EventPipe.directory.hasSuffix(".test-" + channel) else { fatalError("Test pipe unavailable") }
        defer { rmdir(EventPipe.directory) }
        let suite = "test.supercruise." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let setup = HookSetup(directory: root.appendingPathComponent(".codex"),
                              template: try Data(contentsOf: URL(fileURLWithPath: "Codex-hooks.example.json")))
        precondition(setup.state == .absent)
        try setup.install()
        precondition(setup.state == .installed)
        var info = stat()
        precondition(lstat(setup.file.path, &info) == 0 && info.st_mode & 0o777 == 0o600)
        let other = Data("{\"hooks\":{}}".utf8)
        try other.write(to: setup.file)
        precondition(setup.state == .manual && (try? setup.install()) == nil)
        precondition((try? Data(contentsOf: setup.file)) == other)
        try FileManager.default.removeItem(at: setup.file)
        let config = setup.directory.appendingPathComponent("config.toml")
        let conflicts = ["[[hooks.Stop]]", "[hooks]", "hooks = { Stop = [] }", " 'hooks' = {}",
                         "\"hooks\" . Stop = []", "hooks.stateful = []", "[hooks.state.test]\n[[hooks.Stop]]"]
        let safe = ["[hooks.state.test]", "[\"hooks\" . 'state' . \"abc\"]", "# hooks = {}\nother_hooks = []"]
        for text in conflicts + safe {
            let conflict = conflicts.contains(text)
            try Data(text.utf8).write(to: config)
            precondition(setup.state == (conflict ? .manual : .absent), text)
            if conflict { precondition((try? setup.install()) == nil) }
            try checkInstaller(home: root, conflict: conflict)
            precondition(!FileManager.default.fileExists(atPath: setup.file.path))
            precondition((try? Data(contentsOf: config)) == Data(text.utf8))
        }
        try FileManager.default.removeItem(at: config)
        try FileManager.default.createSymbolicLink(at: setup.file, withDestinationURL: config)
        precondition(setup.state == .manual && (try? setup.install()) == nil)
        print("PASS owner-only setup, existing JSON, inline commands and symlink protection")

        let parsed = try LightDevice.validate("release_version 1.1.17\nfirmware_version 1\nserial test\nuptime_ms 500\n")
        precondition(parsed.uptimeMS == 500)
        var t = 1.0
        var uptime: UInt64 = 500
        var fail = false
        var serial = "test"
        var writes = [String]()
        var probes = 0
        var visibilityRequests = [Bool]()
        let notifications = NotificationCenter()
        var prefs = LightPreferences()
        var disabled = prefs
        disabled.enabled = false
        disabled.agentEvents = false
        defaults.set(try JSONEncoder().encode(disabled), forKey: "Supercruise.lighting.v1")
        defaults.set(5, forKey: "Supercruise.agentTimeoutMinutes")
        let lights = LightController(defaults: defaults, activityDirectory: root, clock: { t }, volumeNotifications: notifications,
                                     applyVisibility: { hidden in
            visibilityRequests.append(hidden)
            return hidden ? .hidden : .visible
        }, access: { program in
            if let program { writes.append(program) } else { probes += 1 }
            if fail { throw DeviceError.missing }
            return CardStatus(version: "1.1.17", serial: serial, uptimeMS: uptime, sampledAt: t)
        })
        precondition(lights.prefs == disabled)
        precondition(LightController.timeoutChoices == [15, 30, 60, 120, 240, 480, 1440])
        precondition(lights.timeoutMinutes == 60 && lights.events.timeout == 3600)
        let active = prefs.match(.active)!.program
        func tick(_ advance: Int = 0, thermal: ProcessInfo.ThermalState = .nominal) async {
            t += Double(advance)
            uptime += UInt64(advance * 1000)
            lights.update(closed: false, battery: nil, thermal: thermal)
            await lights.drain()
        }
        await tick()
        precondition(lights.hideDrive && visibilityRequests == [true] && lights.driveStatus == .hidden)
        lights.setHideDrive(false)
        await lights.drain()
        precondition(lights.driveStatus == .visible && visibilityRequests == [true, false] && writes.isEmpty)
        lights.save(prefs)
        await lights.drain()
        let restored = LightController(defaults: defaults, activityDirectory: root, volumeNotifications: notifications,
                                       applyVisibility: { _ in .missing },
                                       access: { _ in throw DeviceError.missing })
        precondition(!restored.hideDrive && restored.prefs == prefs)
        print("PASS Finder default, independent control and saved opt-out")
        precondition(lights.listening && writes == [active])
        precondition(!EventPipe().begin(), "A second receiver must not consume events")
        await tick(54)
        precondition(probes == 0 && writes.count == 1)
        await tick(1)
        precondition(visibilityRequests == [true, false])
        precondition(probes == 1 && writes.count == 1)
        uptime = 1
        await tick(55)
        precondition(probes == 2 && writes == [active, active])
        await tick(55)
        precondition(probes == 3 && writes.count == 2)
        t += 55
        uptime = 200
        await tick()
        precondition(writes.count == 3)
        serial = "replacement"
        await tick(55)
        precondition(writes.count == 4)
        lights.didWake()
        lights.didWake()
        await tick()
        await tick(1)
        precondition(writes.count == 5 && writes.last == active)
        precondition(visibilityRequests == [true, false, false])
        fail = true
        await tick(55)
        fail = false
        await tick(9)
        precondition(writes.count == 5)
        await tick(1)
        precondition(writes.count == 6)
        print("PASS healthy keepalive, restart, elapsed-time mismatch, replacement, wake and retry")

        lights.testAgentEvents()
        let cancelledToken = lights.testToken!
        lights.endTest()
        await lights.drain()
        let afterCancel = writes.count
        EventPipe.post(event: "test", key: cancelledToken)
        await tick()
        try await Task.sleep(for: .milliseconds(120))
        await lights.drain()
        precondition(!lights.testing && lights.testStatus == nil && writes.count == afterCancel && writes.last == active)
        print("PASS cancelled test ignores a late sender reply")

        lights.testAgentEvents()
        for _ in 0..<40 where lights.testStatus?.hasPrefix("Waiting") == true {
            try await Task.sleep(for: .milliseconds(50))
            await tick()
        }
        try await Task.sleep(for: .milliseconds(120))
        await lights.drain()
        precondition(lights.lastHook == nil && lights.testStatus?.contains("received") == true)
        precondition(writes.last == prefs.match(.working)?.program)
        try await Task.sleep(for: .milliseconds(3100))
        await lights.drain()
        precondition(writes.last == prefs.match(.done)?.program)
        try await Task.sleep(for: .milliseconds(3100))
        await lights.drain()
        precondition(writes.last == active && lights.lastHook == nil && !lights.testing)
        precondition(lights.testStatus?.contains("Both card writes confirmed") == true)
        precondition(lights.events.history.prefix(2).allSatisfy { $0.source == .test && $0.note == "Write confirmed" })
        fail = true
        lights.testAgentEvents()
        for _ in 0..<40 where lights.testStatus?.hasPrefix("Waiting") == true {
            try await Task.sleep(for: .milliseconds(50))
            await tick()
        }
        try await Task.sleep(for: .milliseconds(3200))
        await lights.drain()
        precondition(lights.testStatus?.contains("Card write failed") == true && !lights.testing)
        precondition(lights.events.history.first?.note == "Write failed")
        fail = false
        await tick(11)
        print("PASS sender receipt and independent hardware failure result")
        EventPipe.post(event: "working", key: "sample", hook: true)
        await tick()
        precondition(lights.lastHook?.contains("working") == true && writes.last == prefs.match(.working)?.program)
        await tick(55)
        precondition(writes.last == prefs.match(.working)?.program)
        await tick(1, thermal: .fair)
        precondition(writes.last == prefs.match(.warning)?.program)
        EventPipe.post(event: "done", key: "sample", hook: true)
        await tick()
        precondition(writes.last == prefs.match(.done)?.program)
        await tick(11)
        precondition(writes.last == active)
        prefs.rules[prefs.rules.firstIndex { $0.meaning == .done }!].completionDuration = 25
        lights.save(prefs)
        await lights.drain()
        EventPipe.post(event: "working", key: "quick", hook: true)
        EventPipe.post(event: "done", key: "quick", hook: true)
        await tick()
        precondition(writes.last == prefs.match(.working)?.program && lights.events.agents.isEmpty)
        await tick(1)
        precondition(writes.last == prefs.match(.done)?.program)
        await tick(24)
        precondition(writes.last == prefs.match(.done)?.program)
        await tick(1)
        precondition(writes.last == active)
        lights.setTimeout(1440)
        lights.setTimeout(5) // Removed choices cannot replace a valid selection.
        let reopened = LightController(defaults: defaults, activityDirectory: root, volumeNotifications: notifications,
                                       applyVisibility: { _ in .missing }, access: { _ in throw DeviceError.missing })
        precondition(reopened.timeoutMinutes == 1440 && reopened.events.timeout == 86400)
        precondition(reopened.prefs.match(.done)?.completionDuration == 25)
        fail = true
        lights.setEnabled(false)
        await lights.drain()
        let failedCount = writes.count
        fail = false
        await tick(9)
        precondition(writes.count == failedCount)
        await tick(1)
        precondition(writes.count == failedCount + 1 && writes.last == "off\n")
        print("PASS short turn, timeout persistence and retry after failed blackout")
        let n = writes.count
        lights.didWake()
        await tick(65)
        precondition(writes.count == n && writes.last == "off\n" && !lights.listening)
        lights.setHideDrive(true)
        await lights.drain()
        let count = visibilityRequests.count
        func notify(_ event: Notification.Name, _ name: String) {
            notifications.post(name: event, object: nil, userInfo: [
                NSWorkspace.volumeURLUserInfoKey: URL(fileURLWithPath: "/Volumes/" + name)
            ])
        }
        notify(NSWorkspace.didMountNotification, "Backup")
        await lights.drain()
        precondition(visibilityRequests.count == count)
        notify(NSWorkspace.didUnmountNotification, "SidePulse")
        precondition(lights.driveStatus == .missing)
        notify(NSWorkspace.didMountNotification, "SidePulse")
        // The main actor cannot finish the first check until this burst ends.
        notify(NSWorkspace.didUnmountNotification, "SidePulse")
        notify(NSWorkspace.didMountNotification, "SidePulse")
        notify(NSWorkspace.didMountNotification, "SidePulse")
        await lights.drain()
        precondition(visibilityRequests.count == count + 2 && lights.driveStatus == .hidden && writes.count == n)
        print("PASS reconnect during a drive check, coalesced notifications and unrelated drives")
        lights.stop(warning: false)
        print("PASS separate sender test, working → done → active, warning priority and disabled behavior")

        // Simulate a held remount without touching any real removable volume.
        let gate = DispatchSemaphore(value: 0)
        var shutdownAttempts = 0
        let delayed = LightController(defaults: defaults, activityDirectory: root, clock: { t }, volumeNotifications: NotificationCenter(),
                                      applyVisibility: { _ in
            _ = gate.wait(timeout: .now() + 5)
            return .hidden
        }, access: { program in
            if program == "off\n" {
                shutdownAttempts += 1
                if shutdownAttempts < 3 { throw DeviceError.missing }
            }
            return CardStatus(version: "1.1.17", serial: "fake", uptimeMS: 1, sampledAt: t)
        })
        delayed.update(closed: false, battery: nil, thermal: .nominal)
        t += 11
        delayed.update(closed: false, battery: nil, thermal: .nominal)
        precondition(delayed.stall?.contains("delayed") == true)
        gate.signal()
        await delayed.drain()
        precondition(delayed.stall == nil)
        delayed.setEnabled(true)
        await delayed.drain()
        delayed.stop(warning: false)
        await delayed.drain(shutdown: true)
        precondition(shutdownAttempts == 3 && delayed.cardResult.contains("confirmed"))
        print("PASS stalled operation indication, recovery and bounded shutdown retries")
    }
}
