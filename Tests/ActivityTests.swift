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
        prefs.rules.insert(first, at: 0)
        prefs = try JSONDecoder().decode(LightPreferences.self, from: JSONEncoder().encode(prefs))
        precondition(prefs.match(.done)?.completionDuration == 35)
        events.receive(.done, key: "a", now: 0)
        precondition(at(34.99) == .done && at(35) == .active)
        prefs.rules[0].enabled = false
        events.receive(.done, key: "a", now: 40)
        precondition(at(49.99) == .done && at(50) == .active)
        prefs.rules[0].enabled = true
        precondition(at(51) == .active)
        prefs.rules[0].completionDuration = 2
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
            let seconds: TimeInterval = outcome == .error ? 60 : 10
            events.receive(outcome, key: "a", now: 0)
            precondition(at(seconds - 0.01) == outcome && at(seconds) == .active)

            prefs.rules[i].completionDuration = 24
            prefs.rules[i].untilNextActivity = true
            prefs = try JSONDecoder().decode(LightPreferences.self, from: JSONEncoder().encode(prefs))
            events.receive(outcome, key: "a", now: 100)
            precondition(at(100_000) == outcome)
            events.warning = true
            precondition(at(100_001) == .warning)
            events.warning = false
            precondition(at(100_002) == outcome)
            events.receive(.waiting, key: "b", now: 100_003)
            precondition(at(100_004) == .waiting && at(103_603) == .active)
            events.receive(outcome, key: "a", now: 110_000)
            events.receive(.working, key: "c", now: 110_001)
            precondition(at(110_002) == .working && at(113_601) == .active)
            events.receive(outcome, key: "a", now: 120_000)
            precondition(at(120_010) == outcome)
            events.clearAgents()
            precondition(at(120_011) == .active)

            prefs.rules[i].untilNextActivity = false
            precondition(prefs.match(outcome)?.completionDuration == 24)
            events.receive(outcome, key: "a", now: 130_000)
            precondition(at(130_023.99) == outcome && at(130_024) == .active)
        }
        print("PASS per-outcome defaults, saved holds, warning priority, clearing and timer restoration")
    }

    static func main() throws {
        try completionTiming()
        try outcomeTiming()
        var prefs = LightPreferences()
        prefs.rules.removeAll { $0.meaning == .interrupted }
        let oldRules = prefs.rules
        prefs.ruleVersion = nil
        let data = try JSONEncoder().encode(prefs)
        prefs = try JSONDecoder().decode(LightPreferences.self, from: data)
        prefs.migrate()
        precondition(prefs.rules.dropLast() == oldRules[...] && prefs.match(.interrupted) != nil)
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
