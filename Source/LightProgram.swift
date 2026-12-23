import Foundation

enum Meaning: String, CaseIterable, Codable, Identifiable {
    case inactive, active, working, waiting, done, multiple, warning, error, closed, custom
    var id: Self { self }
    var title: String {
        switch self {
        case .inactive: "Supercruise inactive"
        case .active: "Supercruise active"
        case .working: "Agent working"
        case .waiting: "Agent awaiting input"
        case .done: "Task completed"
        case .multiple: "Multiple agents working"
        case .warning: "Low battery or thermal warning"
        case .error: "Task failed"
        case .closed: "Lid closed"
        case .custom: "Custom event"
        }
    }
}

enum LightMode: String, CaseIterable, Codable, Identifiable {
    case on, off, flash, pulse, right, left, outward, inward, rainbow
    var id: Self { self }
    var animated: Bool { self != .on && self != .off }
    var colored: Bool { self != .off && self != .rainbow }
    var title: String {
        switch self {
        case .on: "On"
        case .off: "Off"
        case .flash: "Flash"
        case .pulse: "Pulse"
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
    var title: String { meaning == .custom ? custom : meaning.title }
    var rate: Double { hz.isFinite ? min(2, max(0.1, hz)) : 1 }
    var period: Int { Int((1000 / rate).rounded()) }
    static let defaults: [LightRule] = [
        .init(meaning: .warning, mode: .flash, color: RGB(0xFF2335), hz: 1.5),
        .init(meaning: .waiting, mode: .flash, color: RGB(0xFFB000)),
        .init(meaning: .error, mode: .flash, color: RGB(0xFF7100)),
        .init(meaning: .multiple, mode: .pulse, color: RGB(0xB345FF), hz: 0.7),
        .init(meaning: .working, mode: .pulse, color: RGB(0x247AFF), hz: 0.6),
        .init(meaning: .done, mode: .on, color: RGB(0x18E755)),
        .init(meaning: .active, mode: .on, color: RGB(0xFF2335)),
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
    var program: String {
        let duration = period - 17
        let hex = color.hex
        switch mode {
        case .on: return hex + "\n"
        case .off: return "off\n"
        case .flash:
            return "\(hex) \(period / 2)ms none\noff \(period - period / 2)ms none\nrepeat\n"
        case .pulse: return "off\n\(hex) \(duration)ms pulse\nrepeat\n"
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
    var enabled = false
    var rules = LightRule.defaults
    var agentEvents = false
    func match(_ event: Meaning, _ key: String = "") -> LightRule? {
        rules.first { $0.enabled && $0.meaning == event && (event != .custom || $0.custom == key) }
    }
}

struct LightEvents {
    private var agents = [String: (Meaning, TimeInterval)]()
    private var completion: (event: Meaning, expires: TimeInterval)?
    private var custom: (key: String, expires: TimeInterval)?
    var warning = false
    var closed = false
    mutating func receive(_ event: Meaning, key: String, now: TimeInterval) {
        switch event {
        case .waiting, .working:
            agents[key] = (event, now)
            completion = nil
        case .error, .done:
            agents.removeValue(forKey: key)
            completion = (event, now + 10)
        case .custom: custom = (key, now + 10)
        default: break
        }
    }
    mutating func clearAgents() {
        agents.removeAll()
        completion = nil
        custom = nil
    }
    mutating func current(_ prefs: LightPreferences, now: TimeInterval) -> LightRule? {
        agents = agents.filter { now - $0.value.1 < 3600 }
        if warning, let rule = prefs.match(.warning) { return rule }
        if let custom, custom.expires > now, let rule = prefs.match(.custom, custom.key) { return rule }
        if agents.values.contains(where: { $0.0 == .waiting }), let rule = prefs.match(.waiting) { return rule }
        if agents.count > 1, let rule = prefs.match(.multiple) { return rule }
        if !agents.isEmpty, let rule = prefs.match(.working) { return rule }
        if let completion, completion.expires > now, let rule = prefs.match(completion.event) { return rule }
        if closed, let rule = prefs.match(.closed) { return rule }
        return prefs.match(.active)
    }
}
