import Foundation

enum Meaning: String, CaseIterable, Codable, Identifiable {
    case inactive, active, working, waiting, done, interrupted, multiple, warning, error, closed, custom
    var id: Self { self }
    var isOutcome: Bool { self == .done || self == .error || self == .interrupted }
    // Preserve the effective order of profiles saved before cross-event reordering.
    static let defaultOrder: [Meaning] = [.warning, .custom, .waiting, .error, .multiple, .working,
                                           .done, .interrupted, .closed, .active, .inactive]
    var defaultRank: Int { Self.defaultOrder.firstIndex(of: self) ?? Self.defaultOrder.count }
    var title: String {
        switch self {
        case .inactive: "Supercruise inactive"
        case .active: "Supercruise active"
        case .working: "Job working"
        case .waiting: "Job awaiting input"
        case .done: "Task completed"
        case .interrupted: "Task interrupted"
        case .multiple: "Multiple jobs working"
        case .warning: "Low battery or thermal warning"
        case .error: "Task failed"
        case .closed: "Lid closed"
        case .custom: "Custom event"
        }
    }
}

enum LightMode: String, CaseIterable, Codable, Identifiable {
    case on, off, flash, pulse, pingPong, right, left, outward, inward, rainbow
    var id: Self { self }
    var animated: Bool { self != .on && self != .off }
    var colored: Bool { self != .off && self != .rainbow }
    var title: String {
        switch self {
        case .on: "On"
        case .off: "Off"
        case .flash: "Flash"
        case .pulse: "Pulse"
        case .pingPong: "Ping Pong"
        case .right: "Scroll left to right"
        case .left: "Scroll right to left"
        case .outward: "Scroll center out"
        case .inward: "Scroll edges to center"
        case .rainbow: "Rainbow scroll"
        }
    }
}

struct RGB: Codable, Equatable {
    var r, g, b: UInt8
    init(_ value: Int) {
        r = UInt8(truncatingIfNeeded: value >> 16)
        g = UInt8(truncatingIfNeeded: value >> 8)
        b = UInt8(truncatingIfNeeded: value)
    }
    var hex: String { String(format: "#%02X%02X%02X", Int(r), Int(g), Int(b)) }
    static let palette: [(String, RGB)] = [
        ("Red", RGB(0xFF2335)), ("Orange", RGB(0xFF7100)), ("Amber", RGB(0xFFB000)),
        ("Yellow", RGB(0xFFEB00)), ("Green", RGB(0x18E755)), ("Cyan", RGB(0x00DDEF)),
        ("Blue", RGB(0x247AFF)), ("Purple", RGB(0xB345FF)), ("Pink", RGB(0xFF3693)),
        ("White", RGB(0xFFFFFF)), ("Black", RGB(0)),
    ]
    func mix(_ other: RGB, _ t: Double) -> RGB {
        func blend(_ a: UInt8, _ b: UInt8) -> UInt8 {
            UInt8(clamping: Int((Double(a) + (Double(b) - Double(a)) * t).rounded()))
        }
        var c = self
        c.r = blend(r, other.r)
        c.g = blend(g, other.g)
        c.b = blend(b, other.b)
        return c
    }
    func scaled(_ factor: Double) -> RGB { RGB(0).mix(self, factor) }
}

struct LightRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var meaning: Meaning
    var mode: LightMode
    var color: RGB
    var hz: Double = 1
    var enabled = true
    var custom = "build"
    // A missing filter keeps older presets shared across all sources.
    var workingKind: JobKind?
    // Retain the original completion key so existing timers survive upgrades.
    var completionSeconds: Int?
    private(set) var holdUntilActivity: Bool?
    // The old hold flag is the saved Persistent/Timeout choice for task results.
    var persistent: Bool {
        get {
            if let holdUntilActivity { return holdUntilActivity }
            switch meaning {
            case .done, .interrupted, .custom: return false
            case .error: return completionSeconds == nil
            default: return true
            }
        }
        set { holdUntilActivity = newValue }
    }
    private(set) var sharedExpiry: Bool?
    var expiresOnTimeout: Bool {
        get { sharedExpiry ?? (meaning != .active) }
        set { sharedExpiry = newValue }
    }

    func lifetime(timeout: TimeInterval) -> TimeInterval {
        min(persistent ? .infinity : TimeInterval(completionDuration), expiresOnTimeout ? timeout : .infinity)
    }

    func visible(since start: TimeInterval, now: TimeInterval, timeout: TimeInterval) -> Bool {
        now - start < lifetime(timeout: timeout)
    }
    static let completionRange = 1...600
    private static func boundedDuration(_ seconds: Int) -> Int {
        min(completionRange.upperBound, max(completionRange.lowerBound, seconds))
    }
    var completionDuration: Int {
        get { Self.boundedDuration(completionSeconds ?? (meaning == .error ? 60 : 10)) }
        set { completionSeconds = Self.boundedDuration(newValue) }
    }
    var title: String {
        if meaning == .working, let workingKind {
            return workingKind == .command ? "Command working" : "AI agent working"
        }
        return meaning == .custom ? custom : meaning.title
    }

    func accepts(_ kind: JobKind) -> Bool {
        meaning != .working || workingKind == nil || workingKind == kind
    }
    var rate: Double { hz.isFinite ? min(2, max(0.1, hz)) : 1 }
    var period: Int { Int((1000 / rate).rounded()) }
    static let interrupted = LightRule(meaning: .interrupted, mode: .flash, color: RGB(0x00C7EA))
    static let defaults: [LightRule] = [
        .init(meaning: .warning, mode: .flash, color: RGB(0xFF2335), hz: 2),
        .init(meaning: .waiting, mode: .pulse, color: RGB(0xFFB000), hz: 0.6),
        .init(meaning: .error, mode: .flash, color: RGB(0xFF7100), hz: 1.2),
        .init(meaning: .multiple, mode: .inward, color: RGB(0x247AFF), hz: 1.5),
        .init(meaning: .working, mode: .outward, color: RGB(0x00FF00), hz: 0.5),
        .init(meaning: .done, mode: .rainbow, color: RGB(0x18E755)),
        interrupted,
        .init(meaning: .active, mode: .pingPong, color: RGB(0xFF2335), hz: 0.5),
        .init(meaning: .inactive, mode: .off, color: RGB(0)),
    ]
    var strip: [RGB] {
        if mode == .rainbow {
            return [0xFF183E, 0xFF7100, 0xFFE500, 0x19E854, 0x00C7EA, 0x235DFF, 0x982CFF, 0xFF278C].map(
                RGB.init)
        }
        let tail = [color, color.scaled(0.34), color.scaled(0.07)] + Array(repeating: RGB(0), count: 5)
        return mode == .left ? tail : [tail[0]] + Array(tail.dropFirst().reversed())
    }
    func position(_ index: Int) -> Int {
        let edge = min(index, 7 - index)
        return mode == .inward ? edge : 3 - edge
    }
    // Repeating the initial one-frame assignment costs about 17 ms per loop.
    var program: String { cycle(milliseconds: period) }

    // On exit the app cannot schedule a later write. Let the card count whole
    // cycles and then turn off, approximating the requested rate to fit the time.
    func shutdownProgram(timeout: TimeInterval) -> String {
        let limit = lifetime(timeout: timeout)
        guard limit.isFinite, mode != .off else { return program }
        let seconds = Int(limit)
        if mode == .on {
            let unit = seconds.isMultiple(of: 60) ? 60 : 1
            return "\(color.hex) \(unit)s none\nrepeat \(seconds / unit)\noff\n"
        }
        // Bound the repeat count even at 2 Hz with a 24-hour expiry.
        let count = min(65_535, max(1, Int((Double(seconds) * rate).rounded())))
        let ms = Int((Double(seconds * 1000) / Double(count)).rounded())
        return cycle(milliseconds: ms).replacingOccurrences(of: "repeat\n", with: "repeat \(count)\noff\n")
    }

    private func cycle(milliseconds period: Int) -> String {
        let duration = period - 17
        let hex = color.hex
        switch mode {
        case .on: return hex + "\n"
        case .off: return "off\n"
        case .flash:
            return "\(hex) \(period / 2)ms none\noff \(period - period / 2)ms none\nrepeat\n"
        case .pulse: return "off\n\(hex) \(duration)ms pulse\nrepeat\n"
        case .pingPong:
            // A positional pair clears the rest of the strip. Crossfade adjacent LEDs
            // using indexed pairs so the full round trip fits in one 512-byte sector.
            var program = "\(hex) #000000\n"
            var previous = 0
            for step in 1...14 {
                let next = 7 - abs(7 - step)
                let ms = step * duration / 14 - (step - 1) * duration / 14
                program += "\(previous):#000000 \(next):\(hex) \(ms)ms linear\n"
                previous = next
            }
            return program + "repeat\n"
        case .right, .left, .rainbow:
            let direction = mode == .left ? "left" : "right"
            let row = strip.map(\.hex).joined(separator: " ")
            return "\(row)\nroll-\(direction) \(duration)ms linear\nrepeat\n"
        case .inward, .outward:
            let step = duration / 5
            let row = (0..<8).map { i in
                "\(i):\(hex) \(duration - step * 3)ms pulse \(position(i) * step)ms"
            }.joined(separator: "; ")
            return "off\n\(row)\nrepeat\n"
        }
    }
    func frame(_ time: TimeInterval) -> [RGB] {
        let phase = (time * rate).truncatingRemainder(dividingBy: 1)
        let palette = strip
        func pulse(_ p: Double) -> Double {
            (0...1).contains(p) ? 0.5 - 0.5 * cos(2 * .pi * p) : 0
        }
        return (0..<8).map { index in
            switch mode {
            case .on: return color
            case .off: return RGB(0)
            case .flash: return phase < 0.5 ? color : RGB(0)
            case .pulse: return color.scaled(pulse(phase))
            case .pingPong:
                let x = 7 - abs(7 - 14 * phase)
                return color.scaled(max(0, 1 - abs(Double(index) - x)))
            case .inward, .outward:
                return color.scaled(pulse((phase * 5 - Double(position(index))) / 2))
            case .left, .right, .rainbow:
                let x = Double(index + 8) + (mode == .left ? 8 : -8) * phase
                return palette[Int(x) % 8].mix(palette[(Int(x) + 1) % 8], x - floor(x))
            }
        }
    }
}

struct LightPreferences: Codable, Equatable {
    var enabled = true
    var rules = LightRule.defaults
    var agentEvents = true
    // Respect an explicit opt-out. Older profiles with no saved choice use the default.
    private(set) var localDetection: Bool?
    var detectLocal: Bool {
        get { localDetection ?? true }
        set { localDetection = newValue }
    }
    var ruleVersion: Int? = 4

    mutating func migrate() {
        guard (ruleVersion ?? 0) < 4 else { return }
        defer {
            // Stable within an event so duplicate presets keep their relative order.
            rules.sort { $0.meaning.defaultRank < $1.meaning.defaultRank }
            ruleVersion = 4
        }
        guard (ruleVersion ?? 0) < 3 else { return }
        if ruleVersion == nil && !rules.contains(where: { $0.meaning == .interrupted }) {
            rules.append(.interrupted)
        }
        // Upgrade only the saved red 0.5 Hz active scroll, preserving other custom rules.
        if let i = rules.firstIndex(where: { $0.enabled && $0.meaning == .active }),
           rules[i].mode == .right, rules[i].color == RGB(0xFF2335), rules[i].hz == 0.5 {
            rules[i].mode = .pingPong
        }
    }

    func match(_ event: Meaning, _ key: String = "") -> LightRule? {
        rules.first { $0.enabled && $0.meaning == event && (event != .custom || $0.custom == key) }
    }
}
