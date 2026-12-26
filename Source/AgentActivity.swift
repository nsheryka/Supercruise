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
        manual = !message.hook && message.source != .observed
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
    var jobName: String? = nil
}

struct ActiveAgent: Identifiable {
    let id: AgentID
    let state: Meaning
    let last: ActivityEntry
    let started: TimeInterval
    var observation: ActivityEntry?
}

struct LightEvents {
    private(set) var agents = [AgentID: ActiveAgent]()
    private(set) var history = [ActivityEntry]()
    private struct ResultLight {
        let event: Meaning
        let workUntil: TimeInterval
        let source: AgentSource
    }
    private var completion: ResultLight?
    private var failures = [AgentID: ResultLight]()
    private var activeSince: TimeInterval?
    private var closedSince: TimeInterval?
    private var warningSince: TimeInterval?
    private var outcomes = [AgentID: (event: Meaning, time: TimeInterval)]()
    // A desktop completion can spawn a separate, short-lived hook session with
    // no user turn. Keep its prompt out of the active count until corroborated.
    var localHistoryAvailable = false
    private static let followUpWindow: TimeInterval = 3
    private static let confirmationWindow: TimeInterval = 6
    private var pendingStarts = [AgentID: ActiveAgent]()
    private var custom: (key: String, start: TimeInterval)?
    var timeout: TimeInterval = 3600
    var warning = false
    var closed = false

    var active: [ActiveAgent] { agents.values.sorted { $0.last.time > $1.last.time } }
    var commandCount: Int { agents.values.filter { $0.last.source.jobKind == .command }.count }
    var agentCount: Int { agents.count - commandCount }
    var waiting: Int { agents.values.filter { $0.state == .waiting }.count }
    private var working: [ActiveAgent] { agents.values.filter { $0.state == .working } }

    mutating func log(_ entry: ActivityEntry) {
        history.insert(entry, at: 0)
        if history.count > 100 { history.removeLast() }
    }
    mutating func clearHistory() { history.removeAll() }
    mutating func clearAgents() {
        pendingStarts.removeAll()
        agents.removeAll()
        outcomes.removeAll()
        failures.removeAll()
        completion = nil
        custom = nil
    }

    mutating func resetSession() {
        clearAgents()
        clearHistory()
        activeSince = nil
        closedSince = nil
        warningSince = nil
    }

    mutating func disableSource(observation: Bool) {
        if observation {
            localHistoryAvailable = false
        } else {
            pendingStarts.removeAll()
        }
        for (id, agent) in agents {
            if observation {
                if agent.last.source == .observed { agents.removeValue(forKey: id) }
                else { agents[id]?.observation = nil }
            } else if let start = agent.observation {
                agents[id] = ActiveAgent(id: id, state: .working, last: start, started: agent.started, observation: start)
            } else {
                agents.removeValue(forKey: id)
            }
        }
        if let completion, (completion.source == .observed) == observation { self.completion = nil }
        failures = failures.filter { ($0.value.source == .observed) != observation }
        if !observation { custom = nil }
    }

    private mutating func activate(_ agent: ActiveAgent) {
        if agents[agent.id] == nil && agents.count >= 128,
           let oldest = agents.min(by: { $0.value.last.time < $1.value.last.time })?.key {
            agents.removeValue(forKey: oldest)
            log(.init(agent: oldest, event: "Expired", source: .system, time: agent.last.time, note: "Activity limit"))
        }
        agents[agent.id] = agent
    }

    // Fail open if history stops working or the new chat only sends hooks.
    private mutating func releaseStarts(now: TimeInterval) {
        for (id, start) in pendingStarts where !localHistoryAvailable || now - start.started >= Self.confirmationWindow {
            pendingStarts.removeValue(forKey: id)
            activate(start)
        }
    }

    private mutating func expire(_ prefs: LightPreferences, now: TimeInterval) {
        let group = working.count > 1
        let waitRule = prefs.match(.waiting)
        for (id, agent) in agents where now - agent.last.time >= timeout {
            let rule = agent.state == .waiting ? waitRule : prefs.rules.first {
                $0.enabled && $0.accepts(agent.last.source.jobKind) &&
                    ($0.meaning == .working || (group && $0.meaning == .multiple))
            }
            guard rule?.expiresOnTimeout != false else { continue }
            agents.removeValue(forKey: id)
            log(.init(agent: id, event: "Expired", source: .system, time: now, note: "Idle timeout"))
        }
    }

    mutating func receive(_ event: Meaning, key: String, now: TimeInterval) {
        receive(.init(event: event.rawValue, key: key, hook: false), now: now)
    }

    mutating func receive(_ message: EventPipe.Message, now: TimeInterval, prefs: LightPreferences? = nil) {
        guard let event = Meaning(rawValue: message.event) else { return }
        releaseStarts(now: now)
        if let prefs { expire(prefs, now: now) }
        let name = message.name?.rawValue ?? event.title
        let jobName = message.source == .runner ? message.jobName : nil
        let source = message.source ?? (message.hook ? .hook : .manual)
        if event == .custom {
            custom = (message.key, now)
            log(.init(agent: nil, event: name, source: source, time: now, note: "Custom"))
            return
        }
        let raw = AgentID(message)
        let desktopHook = message.hook && (source == .hook || source == .desktop)
        if pendingStarts[raw] != nil, desktopHook {
            if message.name == .UserPromptSubmit {
                log(.init(agent: raw, event: name, source: source, time: now, note: "Checking"))
                return
            }
            if message.name == .Interrupt {
                pendingStarts.removeValue(forKey: raw)
                log(.init(agent: raw, event: name, source: source, time: now, note: "Filtered"))
                // No outcome cache entry. A late local interruption must still count.
                return
            }
        }
        // A local record, tool use, approval or normal result confirms activity.
        // Release partial matches before the normal ambiguity checks below.
        if !raw.manual {
            for (key, start) in pendingStarts where
                (raw.session == nil || key.session == raw.session) &&
                (raw.turn == nil || key.turn == raw.turn) && (raw.session != nil || raw.turn != nil) {
                pendingStarts.removeValue(forKey: key)
                activate(start)
            }
        }
        var id = raw
        var partial: AgentID?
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
                    partial = match
                    id = raw
                }
                note = "Partial ID"
            }
        }
        if message.hook && raw.session == nil { note = raw.turn == nil ? "Both IDs missing" : "Turn only" }
        // The hook and the database can finish the same turn in either order.
        // Session-only hooks can be reused for a new turn, so don't cache those IDs.
        if !id.manual, id.session != nil, id.turn != nil {
            outcomes = outcomes.filter { now - $0.value.time < 120 }
            if let prior = outcomes[id] {
                // A failure or interruption is more specific than a generic Stop.
                if !event.isOutcome || prior.event == event || event == .done || prior.event == .error {
                    log(.init(agent: id, event: name, source: source, time: now, note: "Already ended"))
                    return
                }
            }
            if event.isOutcome {
                if outcomes.count >= 512, let oldest = outcomes.min(by: { $0.value.time < $1.value.time }) {
                    outcomes.removeValue(forKey: oldest.key)
                }
                outcomes[id] = (event, now)
            }
        }
        // Do not rekey a newer partial hook until late reports have been rejected.
        let previous = partial.flatMap { agents.removeValue(forKey: $0) } ?? agents[id]
        switch event {
        case .waiting, .working:
            // A passive start is only a hint. It cannot resolve a permission prompt
            // or reset the timeout on a turn we already know about.
            if source == .observed, let previous {
                let entry = ActivityEntry(agent: id, event: name, source: source, time: now,
                                          note: previous.state == .waiting ? "Still waiting" : "Already active")
                log(entry)
                agents[id] = ActiveAgent(id: id, state: previous.state, last: previous.last,
                                         started: previous.started, observation: previous.observation ?? entry)
                return
            }
            // A parallel pre-tool event alone does not confirm a permission decision.
            let holding = previous?.state == .waiting && message.name == .PreToolUse
            let state: Meaning = holding ? .waiting : event
            if holding { note = "Still waiting" }
            let checkStart = localHistoryAvailable && desktopHook && message.name == .UserPromptSubmit
                && raw.session != nil && raw.turn != nil && previous == nil && sessionKeys.isEmpty
                && pendingStarts.count < 8 && !outcomes.keys.contains { $0.session == raw.session }
                && outcomes.values.contains { $0.event == .done && now - $0.time <= Self.followUpWindow }
            if checkStart { note = "Checking" }
            let entry = ActivityEntry(agent: raw, event: name, source: source, time: now,
                                      note: note.isEmpty ? (state == .waiting ? "Waiting" : "Working") : note,
                                      jobName: jobName)
            log(entry)
            let agent = ActiveAgent(id: id, state: state, last: entry, started: previous?.started ?? now,
                                    observation: source == .observed ? entry : previous?.observation)
            if checkStart { pendingStarts[id] = agent }
            else { activate(agent) }
        case .error, .done, .interrupted:
            agents.removeValue(forKey: id)
            log(.init(agent: raw, event: name, source: source, time: now,
                      note: note.isEmpty ? (previous == nil ? "No active match" : event.title) : note,
                      jobName: jobName))
            if event != .error && previous == nil && !sessionKeys.isEmpty { return }
            // Keep a very short successful turn visible for at least one sample.
            var workUntil = now
            if event == .done, agents.isEmpty, let previous, previous.state == .working {
                workUntil = max(now, previous.started + 1)
            }
            let result = ResultLight(event: event, workUntil: workUntil, source: source)
            if event == .error {
                completion = nil
                if failures.count >= 128, let oldest = failures.min(by: { $0.value.workUntil < $1.value.workUntil }) {
                    failures.removeValue(forKey: oldest.key)
                }
                failures[id] = result
            } else {
                completion = result
            }
        default: break
        }
    }

    mutating func current(_ prefs: LightPreferences, now: TimeInterval) -> LightRule? {
        releaseStarts(now: now)
        expire(prefs, now: now)
        if activeSince == nil { activeSince = now }
        closedSince = closed ? (closedSince ?? now) : nil
        warningSince = warning ? (warningSince ?? now) : nil
        func visible(_ rule: LightRule, _ start: TimeInterval) -> Bool {
            rule.visible(since: start, now: now, timeout: timeout)
        }

        // Age pending results even when hidden by another rule. Expired events
        // cannot reappear later if someone lengthens a timer.
        if let signal = custom {
            if prefs.match(.custom, signal.key).map({ visible($0, signal.start) }) != true { custom = nil }
        }
        let errorRule = prefs.match(.error)
        for (id, failure) in failures {
            if let rule = errorRule, visible(rule, failure.workUntil) { continue }
            failures.removeValue(forKey: id)
            if let rule = errorRule, rule.expiresOnTimeout && now - failure.workUntil >= timeout {
                log(.init(agent: id, event: "Expired", source: .system, time: now, note: "Failure expired"))
            }
        }
        if let result = completion {
            if prefs.match(result.event).map({ visible($0, result.workUntil) }) != true { completion = nil }
        }

        let workers = working
        let latest = workers.map { $0.last.time }.max()
        let waitStart = agents.values.filter { $0.state == .waiting }.map { $0.last.time }.max()
        let briefWork = completion.map { result in
            now < result.workUntil && prefs.rules.contains {
                $0.enabled && $0.meaning == .working && $0.accepts(result.source.jobKind)
            }
        } ?? false
        // The first enabled preset owns its event, even once its timer has run out.
        // Across events, the first eligible row in the editor wins.
        var seen = Set<Meaning>()
        for rule in prefs.rules where rule.enabled {
            if rule.meaning == .custom && rule.custom != custom?.key { continue }
            guard !seen.contains(rule.meaning) else { continue }
            let start: TimeInterval?
            switch rule.meaning {
            case .warning: start = warningSince
            case .custom: start = custom?.start
            case .waiting: start = waitStart
            case .error: if !failures.isEmpty { return rule }; continue
            case .multiple: start = workers.count > 1 ? latest : nil
            case .working:
                if briefWork, let completion, rule.accepts(completion.source.jobKind) { return rule }
                start = workers.lazy.filter { rule.accepts($0.last.source.jobKind) }.map { $0.last.time }.max()
                // A source-specific rule only takes priority when that source is active.
                if start == nil { continue }
            case .done, .interrupted:
                if completion?.event == rule.meaning && !briefWork { return rule }
                continue
            case .closed: start = closedSince
            case .active: start = activeSince
            case .inactive: continue
            }
            seen.insert(rule.meaning)
            if let start, visible(rule, start) { return rule }
        }
        return nil
    }

    func reason(for rule: LightRule?, prefs: LightPreferences) -> String {
        guard let rule else { return "No rule currently matches. A light timer may have ended." }
        let timing = rule.lifetime(timeout: timeout)
        let limit = timing.isFinite ? " Limit of \(Int(timing)) seconds." : ""
        switch rule.meaning {
        case .warning: return "Battery or thermal warning." + limit
        case .custom: return "Custom signal is active." + limit
        case .waiting: return "\(waiting) awaiting input." + limit
        case .multiple: return "\(working.count) jobs working." + limit
        case .working:
            if working.isEmpty { return "Short job. Showing work before completion." }
            return "Working is the first matching rule." + limit
        case .error: return "Failure held above lower-priority activity. Clear Job Status resets it." + limit
        case .interrupted, .done: return "Latest task result." + limit
        case .closed: return "Lid closed." + limit
        case .active: return "Supercruise is running. This is the first matching rule." + limit
        case .inactive: return "Supercruise is inactive."
        }
    }
}
