import Foundation

// No real mount operations. Exercise the same decisions using an in-memory disk.
private final class TestDisk: SidePulseDisk {
    var operations: [String] = []
    var hidden = false
    var busy = false
    var rejectHidden = false
    var rejectAll = false
    var ignoreOption = false
    var readOnly = false
    var replace = false
    var onUnmount: (() -> Void)?

    func inspect() -> LightDevice.Volume {
        let card = CardStatus(version: "1.1.17", serial: replace && !operations.isEmpty ? "other" : "test",
                              uptimeMS: 1, sampledAt: 1)
        return .init(path: "/Volumes/SidePulse", device: "/dev/disk99", hidden: hidden,
                     readOnly: readOnly, card: card)
    }
    func unmount() -> Bool {
        operations.append("unmount")
        onUnmount?()
        return !busy
    }
    func mount(hidden: Bool) -> Bool {
        operations.append(hidden ? "hide" : "normal")
        if rejectAll || (hidden && rejectHidden) { return false }
        if !ignoreOption { self.hidden = hidden }
        return true
    }
    func apply(_ hide: Bool) -> DriveVisibility {
        operations.removeAll()
        return DriveVisibility.reconcile(hide, inspect: inspect, connect: { _ in self })
    }
}

@main struct DriveVisibilityTests {
    // This test binary stands in for the app executable. Its worker only
    // operates on TestDisk, including after its simulated host has quit.
    static func workerLifecycle() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let host = Process()
        host.executableURL = Bundle.main.executableURL
        host.arguments = ["--test-host"]
        host.environment = ["TEST_DISK_DIR": root.path]
        try host.run()
        func waitFor(_ name: String) {
            for _ in 0..<250 {
                if files.fileExists(atPath: root.appendingPathComponent(name).path) { return }
                Thread.sleep(forTimeInterval: 0.02)
            }
            fatalError("Missing simulated disk marker " + name)
        }
        waitFor("unmounting")
        precondition(host.isRunning)
        host.terminate()
        host.waitUntilExit()
        try Data().write(to: root.appendingPathComponent("reply"))
        waitFor("remounted")
        print("PASS simulated delayed unmount completes recovery after host exit")
    }

    static func main() throws {
        if CommandLine.arguments.dropFirst().first == "--test-host" {
            exit(DriveVisibility.apply(true).rawValue)
        }
        if CommandLine.arguments.dropFirst().first == DriveVisibility.workerFlag {
            guard let directory = ProcessInfo.processInfo.environment["TEST_DISK_DIR"] else { exit(2) }
            let root = URL(fileURLWithPath: directory)
            let delayed = TestDisk()
            delayed.rejectHidden = true
            delayed.onUnmount = {
                try! Data().write(to: root.appendingPathComponent("unmounting"))
                for _ in 0..<250 {
                    if FileManager.default.fileExists(atPath: root.appendingPathComponent("reply").path) { return }
                    Thread.sleep(forTimeInterval: 0.02)
                }
                exit(3)
            }
            let result = delayed.apply(true)
            precondition(result == .unchanged && delayed.operations == ["unmount", "hide", "normal"])
            try Data().write(to: root.appendingPathComponent("remounted"))
            exit(result.rawValue)
        }
        try workerLifecycle()
        let disk = TestDisk()
        precondition(disk.apply(true) == .hidden && disk.operations == ["unmount", "hide"])
        precondition(disk.apply(true) == .hidden && disk.operations.isEmpty)
        precondition(disk.apply(false) == .visible && disk.operations == ["unmount", "normal"])
        precondition(disk.apply(false) == .visible && disk.operations.isEmpty)
        precondition(LightDevice.matches("SidePulse Pro 2") && !LightDevice.matches("SidePulse Backup"))
        for error in [DeviceError.missing, .ambiguous, .invalid] {
            let result = DriveVisibility.reconcile(true, inspect: { throw error }, connect: { _ in
                fatalError("Never touch an unverified disk")
            })
            if case .missing = error { precondition(result == .missing) }
            else { precondition(result == .unavailable) }
        }
        precondition(DriveVisibility.reconcile(true, inspect: disk.inspect, connect: { _ in nil }) == .unavailable)
        disk.readOnly = true
        precondition(disk.apply(true) == .unavailable && disk.operations.isEmpty)
        disk.readOnly = false
        disk.busy = true
        precondition(disk.apply(true) == .busy && disk.operations == ["unmount"])
        disk.busy = false
        disk.rejectHidden = true
        precondition(disk.apply(true) == .unchanged && disk.operations == ["unmount", "hide", "normal"])
        disk.rejectAll = true
        precondition(disk.apply(true) == .disconnected && disk.operations == ["unmount", "hide", "normal"])
        disk.rejectAll = false
        disk.rejectHidden = false
        disk.ignoreOption = true
        precondition(disk.apply(true) == .unchanged)
        disk.ignoreOption = false
        disk.replace = true
        precondition(disk.apply(true) == .unchanged)
        print("PASS simulated hide, restore, no-op, identity, busy, fallback and mount verification")
        if CommandLine.arguments.contains("--probe") {
            let volume = try LightDevice.inspect()
            print("Read-only probe", volume.path, volume.device, volume.card.label,
                  "hidden", volume.hidden, "read-only", volume.readOnly)
        }
    }
}
