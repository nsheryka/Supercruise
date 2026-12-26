import Foundation

// The sender hashes identifiers before writing to the FIFO. Keep the full hashes for
// matching, and display only short prefixes. A turn is a unit of work, not a window.
struct AgentID: Hashable {
    let session: String?
    let turn: String?
    let manual: Bool

    init(_ message: EventPipe.Message) {
        session = message.missingSession == true || message.key.isEmpty ? nil : message.key
        turn = message.turn
        manual = !message.hook
    }

    var sessionLabel: String { session.map { String($0.prefix(8)) } ?? "Missing" }
    var turnLabel: String { turn.map { String($0.prefix(8)) } ?? "—" }
}

struct ActivityEntry: Identifiable {
    let id = UUID()
    let agent: AgentID?
    let event: String
    let source: AgentSource
    let time: TimeInterval
    let stamp = Date()
    let note: String
}

struct ActiveAgent: Identifiable {
    let id: AgentID
    let state: Meaning
    let last: ActivityEntry
    let started: TimeInterval
}

struct LightEvents {
    private(set) var agents = [AgentID: ActiveAgent]()
    private(set) var history = [ActivityEntry]()
    private var completion: (event: Meaning, workUntil: TimeInterval)?
    private var custom: (key: String, expires: TimeInterval)?
    var timeout: TimeInterval = 3600
    var warning = false
    var closed = false

    var active: [ActiveAgent] { agents.values.sorted { $0.last.time > $1.last.time } }
    var waiting: Int { agents.values.filter { $0.state == .waiting }.count }

    mutating func log(_ entry: ActivityEntry) {
        history.insert(entry, at: 0)
        if history.count > 100 { history.removeLast() }
    }
    mutating func clearHistory() { history.removeAll() }
    mutating func clearAgents() {
        agents.removeAll()
        completion = nil
        custom = nil
    }

    mutating func expire(now: TimeInterval) {
        for (id, agent) in agents where now - agent.last.time >= timeout {
            agents.removeValue(forKey: id)
            log(.init(agent: id, event: "Expired", source: .system, time: now, note: "Idle timeout"))
        }
    }

    mutating func receive(_ event: Meaning, key: String, now: TimeInterval) {
        receive(.init(event: event.rawValue, key: key, hook: false), now: now)
    }

    mutating func receive(_ message: EventPipe.Message, now: TimeInterval) {
        guard let event = Meaning(rawValue: message.event) else { return }
        expire(now: now)
        let name = message.name?.rawValue ?? event.title
        let source = message.source ?? (message.hook ? .hook : .manual)
        if event == .custom {
            custom = (message.key, now + 10)
            log(.init(agent: nil, event: name, source: source, time: now, note: "Custom"))
            return
        }
        let raw = AgentID(message)
        var id = raw
        var note = ""
        let sessionKeys = agents.keys.filter { $0.session == raw.session && $0.manual == raw.manual }
        // Some clients omit a turn on one side of a start/stop pair. Associate it
        // only if unique. Never let a partial ID erase another turn's approval.
        if message.name == .SessionEnd, raw.session != nil {
            for key in sessionKeys { agents.removeValue(forKey: key) }
            log(.init(agent: raw, event: name, source: source, time: now, note: "Session ended"))
            return
        }
        if agents[raw] == nil {
            let candidates = agents.keys.filter { key in
                guard key.manual == raw.manual else { return false }
                if key.session == raw.session { return key.turn == nil || raw.turn == nil }
                return raw.turn != nil && key.turn == raw.turn && (raw.session == nil || key.session == nil)
            }
            if candidates.count > 1 {
                log(.init(agent: raw, event: name, source: source, time: now, note: "Ambiguous ID"))
                return
            }
            if let match = candidates.first {
                id = match
                if (raw.turn != nil && match.turn == nil) || (raw.session != nil && match.session == nil) {
                    agents[raw] = agents.removeValue(forKey: match)
                    id = raw
                }
                note = "Partial ID"
            }
        }
        if message.hook && raw.session == nil { note = raw.turn == nil ? "Both IDs missing" : "Turn only" }
        let previous = agents[id]
        switch event {
        case .waiting, .working:
            // A parallel pre-tool event alone does not confirm a permission decision.
            let holding = previous?.state == .waiting && message.name == .PreToolUse
            let state: Meaning = holding ? .waiting : event
            if holding { note = "Still waiting" }
            let entry = ActivityEntry(agent: raw, event: name, source: source, time: now,
                                      note: note.isEmpty ? (state == .waiting ? "Waiting" : "Working") : note)
            log(entry)
            if previous == nil && agents.count >= 128,
               let oldest = agents.min(by: { $0.value.last.time < $1.value.last.time })?.key {
                agents.removeValue(forKey: oldest)
                log(.init(agent: oldest, event: "Expired", source: .system, time: now, note: "Activity limit"))
            }
            agents[id] = ActiveAgent(id: id, state: state, last: entry, started: previous?.started ?? now)
            completion = nil
        case .error, .done, .interrupted:
            agents.removeValue(forKey: id)
            log(.init(agent: raw, event: name, source: source, time: now,
                      note: note.isEmpty ? (previous == nil ? "No active match" : event.title) : note))
            if previous == nil && !sessionKeys.isEmpty { return }
            // Keep a very short successful turn visible for at least one sample.
            var workUntil = now
            if event == .done, agents.isEmpty, let previous, previous.state == .working {
                workUntil = max(now, previous.started + 1)
            }
            completion = (event, workUntil)
        default: break
        }
    }

    mutating func current(_ prefs: LightPreferences, now: TimeInterval) -> LightRule? {
        expire(now: now)
        var terminalRule: LightRule?
        if let completion {
            let rule = prefs.match(completion.event)
            if now < completion.workUntil {
                terminalRule = prefs.match(.working) ?? rule
            } else if let rule, rule.untilNextActivity || now < completion.workUntil + TimeInterval(rule.completionDuration) {
                terminalRule = rule
            } else {
                self.completion = nil
            }
        }
        if warning, let rule = prefs.match(.warning) { return rule }
        if let custom, custom.expires > now, let rule = prefs.match(.custom, custom.key) { return rule }
        if waiting > 0, let rule = prefs.match(.waiting) { return rule }
        if agents.count > 1, let rule = prefs.match(.multiple) { return rule }
        if !agents.isEmpty, let rule = prefs.match(.working) { return rule }
        if let terminalRule { return terminalRule }
        if closed, let rule = prefs.match(.closed) { return rule }
        return prefs.match(.active)
    }

    func reason(for rule: LightRule?, prefs: LightPreferences) -> String {
        guard let rule else { return "No enabled rule matches." }
        switch rule.meaning {
        case .warning: return "A battery or thermal warning takes priority."
        case .custom: return "A custom event takes priority for ten seconds."
        case .waiting: return "\(waiting) awaiting input. Waiting takes priority over multiple agents."
        case .multiple: return "\(agents.count) distinct active identities." + (waiting > 0 ? " Waiting rule disabled." : "")
        case .working:
            if agents.isEmpty { return "Brief turn. Showing work before completion." }
            if waiting > 0 && prefs.match(.waiting) == nil { return "No enabled waiting rule. Showing work." }
            return agents.count > 1 ? "No enabled multiple-agent rule. Showing work." : "One active identity has reported work."
        case .interrupted, .error, .done:
            return rule.untilNextActivity
                ? "Held until the next agent event or Clear Agent Status."
                : "Display duration is \(rule.completionDuration) s. New agent activity replaces it."
        case .closed: return "Lid closed. No higher-priority rule matched."
        case .active: return "Supercruise is running. No higher-priority rule matched."
        case .inactive: return "Supercruise is inactive."
        }
    }
}
