import Darwin
import Foundation

@main struct LightTests {
    static func checkPingPong(_ rule: LightRule) {
        let path = [0, 1, 2, 3, 4, 5, 6, 7, 6, 5, 4, 3, 2, 1, 0]
        let rows = rule.program.split(separator: "\n")
        precondition(rows.count == 16 && rows.first == "\(rule.color.hex) #000000" && rows.last == "repeat")
        var elapsed = 17
        for step in 1..<path.count {
            let fields = rows[step].split(separator: " ")
            precondition(fields.count == 4 && fields[3] == "linear")
            precondition(fields[0] == "\(path[step-1]):#000000" && fields[1] == "\(path[step]):\(rule.color.hex)")
            precondition(fields[2].hasSuffix("ms"))
            let ms = Int(fields[2].dropLast(2))!
            precondition(abs(Double(ms) - Double(rule.period - 17) / 14) < 1)
            elapsed += ms
            let frame = rule.frame(Double(step) / 14 / rule.rate)
            precondition(frame[path[step]] == rule.color)
            precondition(frame.enumerated().allSatisfy { $0.offset == path[step] || $0.element == RGB(0) })
        }
        precondition(elapsed == rule.period)
    }

    static func main() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fd = open(tmp.path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        precondition(fd >= 0)
        defer {
            close(fd)
            try? FileManager.default.removeItem(at: tmp)
        }
        var cases = 0
        for mode in LightMode.allCases {
            for (name, color) in RGB.palette + [("Custom", RGB(0x07FA84))] {
                for i in 1...20 {
                    let rule = LightRule(meaning: .active, mode: mode, color: color, hz: Double(i) / 10)
                    var inactive = rule
                    inactive.meaning = .inactive
                    for limit in [900, 3600, 86400] {
                        let timed = inactive.shutdownProgram(timeout: Double(limit))
                        precondition(timed.hasSuffix("off\n") && timed.utf8.count <= 512 && timed.split(separator: "\n").count <= 20)
                    }
                    inactive.expiresOnTimeout = false
                    precondition(inactive.shutdownProgram(timeout: 900) == rule.program)
                    inactive.persistent = false
                    for seconds in [1, 7, 600] {
                        inactive.completionDuration = seconds
                        let final = inactive.shutdownProgram(timeout: 900)
                        precondition(final.hasSuffix("off\n") && !final.contains("repeat\n"))
                        precondition(final.utf8.count <= 512 && final.split(separator: "\n").count <= 20)
                    }
                    let program = rule.program
                    precondition(
                        program.utf8.count <= 512 && program.components(separatedBy: "\n").count <= 20, name)
                    precondition(program.hasSuffix("repeat\n") == mode.animated)
                    if mode.colored { precondition(program.contains(color.hex)) }
                    if mode == .off { precondition(program == "off\n") }
                    if mode == .on { precondition(program == color.hex + "\n") }
                    if mode == .right || mode == .rainbow { precondition(program.contains("roll-right")) }
                    if mode == .left { precondition(program.contains("roll-left")) }
                    if mode == .pulse { precondition(program.contains(" \(rule.period - 17)ms pulse")) }
                    if mode == .pingPong { checkPingPong(rule) }
                    try LightDevice.writeProgram(program, to: fd)
                    let copy = try Data(contentsOf: tmp)
                    precondition(copy == Data(program.utf8))
                    for t in [0.0, 0.125, 0.5, 0.9] {
                        let frame = rule.frame(t / rule.hz)
                        precondition(frame.count == 8)
                        if mode == .outward || mode == .inward {
                            precondition(frame == Array(frame.reversed()))
                        }
                    }
                    cases += 1
                }
            }
        }
        let long = String(repeating: "x", count: 513)
        do {
            try LightDevice.writeProgram(long, to: fd)
            fatalError()
        } catch DeviceError.invalid {}
        precondition(RGB(0x07FA84).hex == "#07FA84")
        for mode in [LightMode.left, .right, .inward, .outward, .rainbow] {
            let rule = LightRule(meaning: .active, mode: mode, color: RGB(0xFF7300))
            let first = rule.frame(0.125)
            switch mode {
            case .left: precondition(first[7] == rule.color)
            case .right: precondition(first[1] == rule.color)
            case .outward: precondition(first[3].r > first[0].r)
            case .inward: precondition(first[0].r > first[3].r)
            case .rainbow: precondition(first[1] == rule.strip[0])
            default: fatalError()
            }
        }
        print("PASS \(cases) program encodings, simulated card readback, preview and direction checks")
        var prefs = LightPreferences()
        precondition(prefs.enabled && prefs.agentEvents)
        let active = prefs.match(.active)!
        precondition(active.mode == .pingPong && active.color == RGB(0xFF2335) && active.period == 2000)
        precondition(active.frame(0.5) == active.frame(1.5) && active.frame(0.5)[3] == active.color.scaled(0.5))
        let working = prefs.match(.working)!
        precondition(working.mode == .outward && working.period == 2000 && working.color == RGB(0x00FF00))
        precondition((0..<8).allSatisfy { working.program.contains("\($0):#00FF00 ") })
        precondition(prefs.match(.multiple)?.mode == .inward)
        precondition(prefs.match(.done)?.mode == .rainbow && prefs.match(.done)?.completionDuration == 10)
        let customs = (0..<1000).map { i in
            LightRule(meaning: .custom, mode: .on, color: RGB(i), custom: "build\(i)")
        }
        prefs.rules.insert(contentsOf: customs, at: 1)
        let decoded = try JSONDecoder().decode(LightPreferences.self, from: JSONEncoder().encode(prefs))
        precondition(prefs == decoded)
        var events = LightEvents()
        func state(_ t: Double) -> Meaning? { events.current(prefs, now: t)?.meaning }
        precondition(state(0) == .active)
        events.receive(.working, key: "one", now: 0)
        precondition(state(0) == .working)
        events.receive(.working, key: "two", now: 1)
        precondition(state(1) == .multiple)
        events.receive(.waiting, key: "one", now: 2)
        precondition(state(2) == .waiting)
        events.warning = true
        precondition(state(3) == .warning)
        events.warning = false
        events.receive(.done, key: "one", now: 4)
        precondition(state(4) == .working)
        events.receive(.done, key: "two", now: 5)
        precondition(state(5) == .done && state(15) == .active)
        events.receive(.custom, key: "build990", now: 16)
        precondition(events.current(prefs, now: 17)?.color == RGB(990))
        events.receive(.working, key: "new", now: 30)
        events.receive(.custom, key: "build990", now: 31)
        events.receive(.working, key: "new", now: 32)
        events.receive(.waiting, key: "new", now: 33)
        precondition(state(34) == .custom)
        events.warning = true
        precondition(state(35) == .warning)
        events.warning = false
        events.receive(.error, key: "new", now: 36)
        precondition(state(40.99) == .custom && state(41) == .error && state(46) == .error)
        events.receive(.custom, key: "build990", now: 47)
        events.clearAgents()
        precondition(state(48) == .active)
        events.receive(.working, key: "new", now: 49)
        precondition(state(3648) == .working)
        precondition(state(3649) == .active)
        prefs.rules.insert(.init(meaning: .active, mode: .rainbow, color: RGB(0)), at: 0)
        precondition(prefs.match(.active)?.mode == .rainbow)
        prefs.rules[0].enabled = false
        precondition(prefs.match(.active)?.mode == .pingPong)
        print("PASS event priority, duplicate rules, expiration and 1,009-rule persistence")
        for (hook, expected) in [
            ("UserPromptSubmit", "working"), ("PermissionRequest", "waiting"),
            ("PostToolUse", "working"), ("Stop", "done"), ("StopFailure", "error"),
        ] {
            let input = Data(
                "{\"hook_event_name\":\"\(hook)\",\"session_id\":\"abc\",\"prompt\":\"private\"}".utf8)
            let signal = LightSignal.fromHook(input)
            precondition(signal?.event == expected && signal?.key == LightSignal.identifier("abc"))
        }
        precondition(LightSignal.fromHook(Data()) == nil)
        precondition((try? LightDevice.validate("app_version 1.1.17\n")) == nil)
        print("PASS hook parsing and rejection of non-Pro status")
        if CommandLine.arguments.contains("--probe") {
            print("Read-only device probe •", try LightDevice.access(program: nil).label)
        }
    }
}
