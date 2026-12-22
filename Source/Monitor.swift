import AppKit
import IOKit.ps
import IOKit.pwr_mgt

struct Battery {
    let percent: Int
    let onBattery: Bool

    static func current() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard let data = IOPSGetPowerSourceDescription(info, source)?
                    .takeUnretainedValue() as? [String: Any],
                  data[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let supply = data[kIOPSPowerSourceStateKey] as? String,
                  let capacity = data[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = data[kIOPSMaxCapacityKey] as? Int,
                  maximum > 0, (0...maximum).contains(capacity) else { continue }
            return Battery(percent: capacity * 100 / maximum, onBattery: supply != kIOPSACPowerValue)
        }
        return nil
    }
}

final class PowerDomain {
    private let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))

    deinit {
        if service != IO_OBJECT_NULL { IOObjectRelease(service) }
    }

    private func flag(_ key: String) -> Bool? {
        guard service != IO_OBJECT_NULL else { return nil }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }

    var lidClosed: Bool? { flag("AppleClamshellState") }
    var sleepDisabled: Bool? { flag("SleepDisabled") }
}

enum DisplayState {
    case awake, asleep, external, noOnlineDisplays, unknown

    static func current() -> DisplayState {
        var displays = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success
        else { return .unknown }
        // A closed panel can disappear from the online list. An empty list
        // permits a sleep request but can't confirm the panel powered down.
        if count == 0 { return .noOnlineDisplays }
        let online = displays.prefix(Int(count))
        if online.contains(where: { CGDisplayIsBuiltin($0) == 0 }) { return .external }
        return online.allSatisfy { CGDisplayIsAsleep($0) != 0 } ? .asleep : .awake
    }
}

enum StopReason: String {
    case lowBattery = "Battery is at or below 15% while unplugged."
    case heat = "macOS reports serious or critical thermal pressure."
    case batteryMissing = "The battery reading is unavailable."
    case lidMissing = "The lid sensor is unavailable."
    case sleepMissing = "The system sleep setting is unavailable."
    case guardLost = "The sleep recovery process stopped responding."
    case display = "The display sleep command failed repeatedly."

    static func safety(battery: Battery?, thermal: ProcessInfo.ThermalState) -> StopReason? {
        if thermal == .serious || thermal == .critical { return .heat }
        guard let battery else { return .batteryMissing }
        if battery.onBattery && battery.percent <= 15 { return .lowBattery }
        return nil
    }
}

// A successful command only confirms the request. Record the OS sleep
// signal separately, and bound retries on machines that never report it.
struct LidMonitor {
    enum Action: Equatable { case none, sleepDisplay, stop }
    private(set) var summary = "Waiting for lid closure"
    private var closed = false
    private var confirmed = false
    private var attempts = 0
    private var failures = 0
    private var nextAttempt: TimeInterval = 0

    mutating func sample(closed nowClosed: Bool, display: DisplayState,
                         time: TimeInterval) -> Action {
        if !nowClosed {
            if closed {
                if confirmed { summary = "Last closure · display sleep observed" }
                closed = false
            }
            return .none
        }
        if !closed {
            self = LidMonitor()
            closed = true
        }
        switch display {
        case .external:
            summary = "External display connected · skipped"
            confirmed = false
            attempts = 0
            return .none
        case .unknown:
            if attempts == 0 { summary = "Display state unavailable" }
            return .none
        case .asleep:
            observedSleep()
            return .none
        case .awake, .noOnlineDisplays:
            if confirmed { return .none }
            if failures >= 3 { return .stop }
            if attempts >= 3 || time < nextAttempt { return .none }
            attempts += 1
            nextAttempt = time + 4
            summary = "Display sleep requested · unconfirmed"
            return .sleepDisplay
        }
    }

    mutating func observedSleep() {
        guard closed else { return }
        confirmed = true
        failures = 0
        summary = "Display sleep observed"
    }

    mutating func observedWake() {
        guard closed, confirmed else { return }
        // Opening the lid can wake the screen just before the lid sensor updates.
        // The next sample checks the lid again before issuing a command.
        confirmed = false
        attempts = 0
    }

    mutating func requestFailed() {
        failures += 1
        summary = "Display sleep request failed"
    }
}
