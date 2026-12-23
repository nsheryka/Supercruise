import Foundation

@main struct ActivityTests {
    static func main() throws {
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
        print("PASS 0.4.5 migration preserves earlier rules and intentional removal")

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
