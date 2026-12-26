import Foundation

@main struct ActivityTests {
    static func completionTiming() throws {
        var prefs = LightPreferences()
        var events = LightEvents()
        func at(_ time: TimeInterval) -> Meaning? { events.current(prefs, now: time)?.meaning }
        let original = prefs.match(.done)!
        let legacy = try JSONEncoder().encode(original)
        precondition(!String(decoding: legacy, as: UTF8.self).contains("completionSeconds"))
        let decoded = try JSONDecoder().decode(LightRule.self, from: legacy)
        precondition(decoded.completionDuration == 10)
        var first = LightRule(meaning: .done, mode: .pulse, color: RGB(0x030609))
        first.completionDuration = 0
        precondition(first.completionDuration == 1)
        first.completionDuration = 999
        precondition(first.completionDuration == 600)
        first.completionDuration = 35
        let preset = prefs.rules.firstIndex { $0.meaning == .done }!
        prefs.rules.insert(first, at: preset)
        prefs = try JSONDecoder().decode(LightPreferences.self, from: JSONEncoder().encode(prefs))
        precondition(prefs.match(.done)?.completionDuration == 35)
        events.receive(.done, key: "a", now: 0)
        precondition(at(34.99) == .done && at(35) == .active)
        prefs.rules[preset].enabled = false
        events.receive(.done, key: "a", now: 40)
        precondition(at(49.99) == .done && at(50) == .active)
        prefs.rules[preset].enabled = true
        precondition(at(51) == .active)
        prefs.rules[preset].completionDuration = 2
        events.receive(.working, key: "a", now: 60)
        events.receive(.done, key: "a", now: 60)
        precondition(at(60) == .working && at(61) == .done && at(62.99) == .done && at(63) == .active)
        events.receive(.done, key: "a", now: 90)
        events.warning = true
        precondition(at(91) == .warning)
        events.warning = false
        precondition(at(92) == .active)
        events.receive(.done, key: "a", now: 100)
        events.receive(.working, key: "b", now: 101)
        precondition(at(101) == .working)
        print("PASS completion duration, old settings, duplicate priority and quick turns")
    }

    static func outcomeTiming() throws {
        precondition(Meaning.allCases.filter(\.isOutcome) == [.done, .interrupted, .error])
        for outcome in [Meaning.done, .interrupted, .error] {
            var prefs = LightPreferences()
            let i = prefs.rules.firstIndex { $0.meaning == outcome }!
            var events = LightEvents()
            func at(_ time: TimeInterval) -> Meaning? { events.current(prefs, now: time)?.meaning }
            precondition(prefs.rules[i].persistent == (outcome == .error))
            prefs.rules[i].persistent = false
            let seconds: TimeInterval = outcome == .error ? 60 : 10
            events.receive(outcome, key: "a", now: 0)
            precondition(at(seconds - 0.01) == outcome && at(seconds) == .active)

            prefs.rules[i].completionDuration = 24
            prefs.rules[i].persistent = true
            prefs = try JSONDecoder().decode(LightPreferences.self, from: JSONEncoder().encode(prefs))
            events.receive(outcome, key: "a", now: 100)
            precondition(at(100_000) == .active)
            events.warning = true
            precondition(at(100_001) == .warning)
            events.warning = false
            precondition(at(100_002) == .active)
            events.receive(.waiting, key: "b", now: 100_003)
            precondition(at(100_004) == .waiting && at(103_603) == .active)
            events.receive(outcome, key: "a", now: 110_000)
            events.receive(.working, key: "c", now: 110_001)
            precondition(at(110_002) == (outcome == .error ? .error : .working) && at(113_601) == .active)
            events.receive(outcome, key: "a", now: 120_000)
            precondition(at(120_010) == outcome)
            events.clearAgents()
            precondition(at(120_011) == .active)

            prefs.rules[i].persistent = false
            precondition(prefs.match(outcome)?.completionDuration == 24)
            events.receive(outcome, key: "a", now: 130_000)
            precondition(at(130_023.99) == outcome && at(130_024) == .active)
        }
        print("PASS per-outcome defaults, saved holds, warning priority, clearing and timer restoration")
    }

    static func ruleTiming() throws {
        var prefs = LightPreferences()
        let custom = LightRule(meaning: .custom, mode: .on, color: RGB(0), custom: "deploy")
        prefs.rules.insert(custom, at: 1)
        prefs.rules.insert(LightRule(meaning: .closed, mode: .on, color: RGB(0)), at: 1)
        var events = LightEvents()
        func at(_ now: Double) -> Meaning? { events.current(prefs, now: now)?.meaning }
        func set(_ meaning: Meaning, _ persistent: Bool, _ seconds: Int = 5) {
            let index = prefs.rules.firstIndex { $0.meaning == meaning }!
            prefs.rules[index].persistent = persistent
            prefs.rules[index].completionDuration = seconds
        }
        precondition(prefs.detectLocal && prefs.match(.error)!.persistent)
        prefs.detectLocal = false
        let saved = try JSONEncoder().encode(prefs)
        let restored = try JSONDecoder().decode(LightPreferences.self, from: saved)
        precondition(!restored.detectLocal)
        events.timeout = 900
        events.receive(.error, key: "A", now: 0)
        events.receive(.working, key: "B", now: 4)
        events.receive(.working, key: "C", now: 5)
        precondition(at(5) == .error)
        events.receive(.waiting, key: "B", now: 10)
        precondition(at(10) == .waiting)
        events.receive(.working, key: "B", now: 11)
        events.receive(.done, key: "C", now: 12)
        precondition(at(899) == .error && at(900) == .working && at(911) == .active)
        events.receive(.error, key: "A", now: 912)
        events.receive(.working, key: "A", now: 913)
        precondition(at(913) == .error)
        events.clearAgents()
        precondition(at(5000) == .active)
        events.receive(.error, key: "A", now: 5001)
        events.receive(.error, key: "B", now: 5002)
        events.receive(.working, key: "B", now: 5003)
        precondition(at(5003) == .error)
        events.clearAgents()
        precondition(at(5004) == .active)
        func report(_ event: String, _ turn: String, _ time: Double) {
            events.receive(.init(event: event, key: "shared", hook: true, turn: turn), now: time)
        }
        report("working", "first", 5100)
        report("working", "second", 5101)
        report("error", "first", 5102)
        report("working", "second", 5103)
        precondition(at(5103) == .error)
        report("done", "second", 5104)
        report("done", "first", 5105)
        precondition(at(5105) == .error)
        report("done", "quickRetry", 5106)
        precondition(at(5106) == .error)
        events.clearAgents()
        let i = prefs.rules.firstIndex { $0.meaning == .error }!
        prefs.rules[i].expiresOnTimeout = false
        events.receive(.error, key: "A", now: 5200)
        events.receive(.working, key: "A", now: 5201)
        precondition(at(5201) == .error && at(6100) == .error)
        print("PASS default failure priority, persistent retries, independent expiry, manual clearing and detection defaults")
        events.resetSession()
        set(.active, false)
        precondition(at(0) == .active && at(5) == nil && at(7) == nil)
        events.closed = true
        set(.closed, false)
        precondition(at(8) == .closed && at(13) == nil)
        events.closed = false
        precondition(at(14) == nil)
        events.closed = true
        precondition(at(15) == .closed)
        set(.warning, false)
        events.warning = true
        precondition(at(16) == .warning && at(21) == nil)
        events.warning = false
        events.closed = false
        set(.waiting, false)
        events.receive(.waiting, key: "blocked", now: 22)
        precondition(at(22) == .waiting && at(27) == nil && events.waiting == 1)
        events.receive(.working, key: "other", now: 28)
        precondition(at(28) == .working && events.waiting == 1)
        events.clearAgents()
        set(.working, false)
        set(.multiple, false)
        events.receive(.working, key: "A", now: 30)
        precondition(at(30) == .working && at(35) == nil && events.active.count == 1)
        events.receive(.working, key: "B", now: 40)
        precondition(at(40) == .multiple && at(45) == nil && events.active.count == 2)
        events.receive(.waiting, key: "B", now: 50)
        precondition(at(50) == .waiting && at(55) == nil && events.waiting == 1)
        set(.custom, true)
        events.receive(.custom, key: "deploy", now: 56)
        precondition(at(955) == .custom && at(956) == nil)
        prefs.rules[prefs.rules.firstIndex { $0.meaning == .custom }!].expiresOnTimeout = false
        events.receive(.custom, key: "deploy", now: 957)
        precondition(at(1900) == .custom)
        events.clearAgents()
        set(.custom, false, 28)
        events.receive(.custom, key: "deploy", now: 1901)
        precondition(at(1928) == .custom && at(1929) == nil)
        for type in Meaning.allCases {
            for persistent in [true, false] {
                set(type, persistent, 42)
                let data = try JSONEncoder().encode(prefs)
                let copy = try JSONDecoder().decode(LightPreferences.self, from: data)
                let rule = copy.rules.first { $0.meaning == type }!
                precondition(rule.persistent == persistent && rule.completionDuration == 42)
            }
        }
        print("PASS persistent and timed rules, custom keys, condition resets, independent lighting and agent lifetime")
    }

    static func stackAndExpiry() throws {
        var prefs = LightPreferences()
        for meaning in Meaning.allCases {
            var rule = LightRule(meaning: meaning, mode: .on, color: RGB(0))
            precondition(rule.expiresOnTimeout == (meaning != .active))
            rule.persistent = true
            rule.expiresOnTimeout = true
            precondition(rule.visible(since: 0, now: 899, timeout: 900))
            precondition(!rule.visible(since: 0, now: 900, timeout: 900))
            rule.expiresOnTimeout = false
            let data = try JSONEncoder().encode(rule)
            let saved = try JSONDecoder().decode(LightRule.self, from: data)
            precondition(!saved.expiresOnTimeout && saved.visible(since: 0, now: 100000, timeout: 900))
            rule.persistent = false
            rule.completionDuration = 30
            precondition(rule.lifetime(timeout: 15) == 30)
            rule.expiresOnTimeout = true
            precondition(rule.lifetime(timeout: 15) == 15 && rule.lifetime(timeout: 900) == 30)
        }
        let interrupted = prefs.rules.remove(at: prefs.rules.firstIndex { $0.meaning == .interrupted }!)
        prefs.rules.append(interrupted)
        prefs.ruleVersion = 3
        prefs.migrate()
        precondition(prefs.rules == LightRule.defaults)
        var events = LightEvents()
        func at(_ t: Double) -> Meaning? { events.current(prefs, now: t)?.meaning }
        events.receive(.working, key: "solo", now: 0)
        precondition(at(0) == .working)
        events.receive(.interrupted, key: "solo", now: 2)
        precondition(at(2) == .interrupted && at(11.99) == .interrupted && at(12) == .active)
        let first = prefs.rules.firstIndex { $0.meaning == .interrupted }!
        let last = prefs.rules.firstIndex { $0.meaning == .active }!
        prefs.rules.swapAt(first, last)
        prefs.migrate()
        events.receive(.interrupted, key: "solo", now: 14)
        precondition(at(14) == .active)
        prefs.rules.swapAt(first, last)
        precondition(at(15) == .interrupted)
        events.resetSession()
        events.timeout = 900
        prefs.rules[last].expiresOnTimeout = true
        precondition(at(20) == .active && at(920) == nil)
        prefs.rules[last].expiresOnTimeout = false
        precondition(at(921) == .active)
        for meaning in [Meaning.waiting, .working, .multiple] {
            events.resetSession()
            let index = prefs.rules.firstIndex { $0.meaning == meaning }!
            prefs.rules[index].expiresOnTimeout = false
            events.receive(meaning == .waiting ? .waiting : .working, key: "A", now: 1)
            if meaning == .multiple { events.receive(.working, key: "B", now: 1) }
            precondition(at(902) == meaning)
            prefs.rules[index].expiresOnTimeout = true
            precondition(at(903) == .active && events.active.isEmpty)
        }
        print("PASS all expiry defaults and opt-outs, shared clock, saved order and ten-second interruption fallback")
    }

    static func followUpHooks() {
        let prefs = LightPreferences()
        var events = LightEvents()
        func at(_ t: Double) -> Meaning? { events.current(prefs, now: t)?.meaning }
        func hook(_ name: HookName, _ t: Double, _ session: String = "new", _ turn: String = "2",
                  source: AgentSource = .hook) {
            events.receive(.init(event: name.meaning.rawValue, key: session, hook: true, name: name,
                                 turn: turn, source: source), now: t, prefs: prefs)
        }
        func observed(_ event: Meaning, _ t: Double, _ session: String = "new", _ turn: String = "2") {
            events.receive(.init(event: event.rawValue, key: session, hook: false, turn: turn,
                                 source: .observed), now: t, prefs: prefs)
        }
        func finish(observedStart: Bool = true) {
            events = LightEvents()
            events.localHistoryAvailable = true
            hook(.UserPromptSubmit, 0, "original", "1")
            if observedStart { observed(.working, 0, "original", "1") }
            hook(.PreToolUse, 2, "original", "1")
            precondition(at(10) == .working)
            hook(.PostToolUse, 22, "original", "1")
            hook(.Stop, 23, "original", "1")
            observed(.done, 23, "original", "1")
            precondition(at(23) == .done)
        }
        // Two desktop traces, plus a prompt arriving in the same FIFO batch as Stop.
        for (start, end) in [(24.0, 25.0), (24, 27), (23, 23)] {
            finish(observedStart: end != 25)
            hook(.UserPromptSubmit, start)
            precondition(at(start) == .done && events.active.isEmpty)
            hook(.Interrupt, end)
            precondition(events.history.first?.note == "Filtered")
            precondition(at(end) == .done && at(32.99) == .done && at(33) == .active && events.active.isEmpty)
        }
        finish()
        hook(.UserPromptSubmit, 24)
        observed(.working, 24.2)
        precondition(at(24.2) == .working && events.active.count == 1)
        hook(.Interrupt, 25)
        precondition(at(25) == .interrupted)
        finish()
        hook(.UserPromptSubmit, 24)
        hook(.Interrupt, 25)
        observed(.interrupted, 25.1)
        precondition(at(25.1) == .interrupted)
        finish()
        hook(.UserPromptSubmit, 24)
        hook(.UserPromptSubmit, 24, "other")
        hook(.PreToolUse, 24.1, "other")
        precondition(at(24.1) == .working && events.active.count == 1)
        hook(.Interrupt, 25)
        precondition(at(25) == .working)
        hook(.PermissionRequest, 26, "other")
        precondition(at(26) == .waiting)
        finish()
        hook(.UserPromptSubmit, 24)
        hook(.PermissionRequest, 24.1)
        precondition(at(24.1) == .waiting)
        finish()
        hook(.UserPromptSubmit, 24, "original")
        precondition(at(24) == .working)
        finish()
        hook(.UserPromptSubmit, 24, source: .terminal)
        precondition(at(24) == .working)
        finish()
        hook(.UserPromptSubmit, 27)
        precondition(at(27) == .working)
        finish()
        hook(.UserPromptSubmit, 24, source: .desktop)
        precondition(at(29.9) == .done && at(30) == .working)
        hook(.Interrupt, 31)
        precondition(at(31) == .interrupted)
        finish()
        hook(.UserPromptSubmit, 24)
        events.localHistoryAvailable = false
        precondition(at(24.1) == .working)
        finish()
        events.disableSource(observation: true)
        hook(.UserPromptSubmit, 24)
        precondition(at(24) == .working)
        finish()
        hook(.UserPromptSubmit, 24)
        events.disableSource(observation: false)
        precondition(at(31) == .active && events.active.isEmpty)
        finish()
        hook(.UserPromptSubmit, 24)
        events.clearAgents()
        precondition(at(31) == .active && events.active.isEmpty)
        print("PASS post-completion desktop hooks, genuine cancellation, parallel chats, fallback and reset")
    }

    static func main() throws {
        followUpHooks()
        try stackAndExpiry()
        try ruleTiming()
        try completionTiming()
        try outcomeTiming()
        var prefs = LightPreferences()
        prefs.rules.removeAll { $0.meaning == .interrupted }
        let oldRules = prefs.rules
        prefs.ruleVersion = nil
        let data = try JSONEncoder().encode(prefs)
        prefs = try JSONDecoder().decode(LightPreferences.self, from: data)
        prefs.migrate()
        precondition(prefs.rules.filter { $0.meaning != .interrupted } == oldRules && prefs.match(.interrupted) != nil)
        prefs.rules.removeAll { $0.meaning == .interrupted }
        prefs.migrate()
        precondition(prefs.rules == oldRules)
        prefs = LightPreferences()
        let index = prefs.rules.firstIndex { $0.meaning == .active }!
        let expected = prefs.rules
        prefs.rules[index].mode = .right
        prefs.ruleVersion = 2
        var custom = prefs
        custom.rules[index].color = RGB(0x112233)
        custom.migrate()
        precondition(custom.match(.active)?.mode == .right)
        prefs.migrate()
        precondition(prefs.rules == expected)
        prefs.rules[index].mode = .right
        prefs.migrate()
        precondition(prefs.match(.active)?.mode == .right)
        prefs = LightPreferences()
        print("PASS rule upgrades preserve custom colors, intentional removal and later edits")

        var events = LightEvents()
        var now: TimeInterval = 1
        func state() -> Meaning? { events.current(prefs, now: now)?.meaning }
        func send(_ hook: HookName, _ session: String?, _ turn: String?) throws {
            var obj = ["hook_event_name": hook.rawValue]
            obj["session_id"] = session
            obj["turn_id"] = turn
            let msg = try LightSignal.fromHook(JSONSerialization.data(withJSONObject: obj))!
            events.receive(msg, now: now)
        }
        try send(.UserPromptSubmit, "A", "t1")
        try send(.UserPromptSubmit, "B", "t1")
        precondition(state() == .multiple)
        try send(.PermissionRequest, "A", "t1")
        try send(.PreToolUse, "A", "t1")
        try send(.PostToolUse, "B", "t1")
        precondition(state() == .waiting && events.waiting == 1)
        try send(.Stop, "B", "t1")
        precondition(state() == .waiting && events.active.count == 1)
        try send(.Interrupt, "A", "t1")
        precondition(state() == .interrupted)
        try send(.StopFailure, "A", "t1")
        precondition(state() == .error)
        events.clearAgents()
        try send(.UserPromptSubmit, "A", nil)
        try send(.PreToolUse, "A", "t1")
        precondition(events.active.count == 1 && events.active.first?.id.turn != nil)
        try send(.PermissionRequest, "A", "t2")
        try send(.Stop, "A", nil)
        precondition(events.history.first?.note == "Ambiguous ID" && events.active.count == 2)
        try send(.SessionEnd, "A", nil)
        precondition(events.active.isEmpty)
        try send(.UserPromptSubmit, nil, "t3")
        try send(.PreToolUse, "B", "t3")
        precondition(events.active.count == 1 && events.active.first?.id.session != nil)
        events.clearAgents()
        try send(.UserPromptSubmit, nil, nil)
        try send(.PreToolUse, " ", "")
        precondition(events.active.count == 1 && events.history.first?.note == "Both IDs missing")
        events.timeout = 60
        now = 60
        precondition(state() == .working)
        now = 61
        precondition(state() == .active && events.history.first?.event == "Expired")
        for _ in 0..<105 { try send(.PreToolUse, "A", "same") }
        precondition(events.history.count == 100 && events.active.count == 1)
        events.clearHistory()
        precondition(events.history.isEmpty && events.active.count == 1)
        events.clearAgents()
        precondition(state() == .active)
        print("PASS distinct sessions, permission priority, interruptions, missing and ambiguous IDs, expiry and history limit")
    }
}
