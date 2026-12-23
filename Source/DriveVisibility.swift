import DiskArbitration
import Foundation

protocol SidePulseDisk {
    func unmount() -> Bool
    func mount(hidden: Bool) -> Bool
}

enum DriveVisibility: Int32 {
    case hidden = 20, visible, missing, unavailable, busy, unchanged, disconnected

    var label: String {
        switch self {
        case .hidden: "Hidden from Finder"
        case .visible: "Mounted normally"
        case .missing: "Waiting for SidePulse"
        case .unavailable: "Can’t verify a writable SidePulse Pro"
        case .busy: "Remount declined. Close open files and retry."
        case .unchanged: "Finder setting couldn’t be applied"
        case .disconnected: "Mount failed. Reconnect SidePulse."
        }
    }

    static let workerFlag = "--sidepulse-drive-worker"

    // Keep Disk Arbitration and its callbacks together in a short-lived process.
    // The host serializes LED access until the worker ends. If the host quits
    // first, the worker can still remount the disk without an open parent pipe.
    static func apply(_ hidden: Bool) -> Self {
        guard let executable = Bundle.main.executableURL else { return .unavailable }
        let worker = Process()
        worker.executableURL = executable
        worker.arguments = [workerFlag, hidden ? "hide" : "show"]
        worker.standardInput = FileHandle.nullDevice
        worker.standardOutput = FileHandle.nullDevice
        worker.standardError = FileHandle.nullDevice
        worker.currentDirectoryURL = URL(fileURLWithPath: "/")
        do { try worker.run() } catch { return .unavailable }
        worker.waitUntilExit()
        guard worker.terminationReason == .exit else { return .unavailable }
        return Self(rawValue: worker.terminationStatus) ?? .unavailable
    }

    static func runWorker(_ args: [String]) {
        guard args.count > 1, args[1] == workerFlag else { return }
        guard args.count == 3, ["hide", "show"].contains(args[2]) else { exit(2) }
        let result = reconcile(args[2] == "hide", inspect: { try LightDevice.inspect() },
                               connect: { MountedDisk($0) })
        exit(result.rawValue)
    }

    // Inspection closes all
    // card descriptors before we ask macOS for a non-forced, single-volume unmount.
    static func reconcile(_ hidden: Bool, inspect: () throws -> LightDevice.Volume,
                          connect: (LightDevice.Volume) -> SidePulseDisk?) -> Self {
        let before: LightDevice.Volume
        do { before = try inspect() }
        catch DeviceError.missing { return .missing }
        catch { return .unavailable }
        guard !before.readOnly else { return .unavailable }
        if before.hidden == hidden { return hidden ? .hidden : .visible }
        guard let disk = connect(before) else { return .unavailable }
        guard disk.unmount() else { return .busy }
        // Keep the same disk reference, even on recovery. Never remount by label.
        if !disk.mount(hidden: hidden) {
            guard disk.mount(hidden: false) else { return .disconnected }
        }
        guard let after = try? inspect(), after.device == before.device,
              after.card.serial == before.card.serial, !after.readOnly,
              after.hidden == hidden else { return .unchanged }
        return hidden ? .hidden : .visible
    }
}

private final class MountedDisk: SidePulseDisk {
    private let session: DASession
    private let disk: DADisk
    private let callbacks = DispatchQueue(label: "com.supercruise-mode.disk")

    init?(_ volume: LightDevice.Volume) {
        let url = URL(fileURLWithPath: volume.path, isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [.volumeIsRemovableKey]),
              values.volumeIsRemovable == true,
              let session = DASessionCreate(nil),
              let disk = DADiskCreateFromVolumePath(nil, session, url as CFURL),
              let name = DADiskGetBSDName(disk), "/dev/" + String(cString: name) == volume.device,
              let current = try? LightDevice.inspect(), current.device == volume.device,
              current.path == volume.path, current.card.serial == volume.card.serial,
              !current.readOnly, current.hidden == volume.hidden else { return nil }
        self.session = session
        self.disk = disk
        DASessionSetDispatchQueue(session, callbacks)
    }

    deinit { DASessionSetDispatchQueue(session, nil) }

    private final class Reply {
        let done = DispatchSemaphore(value: 0)
        var success = false
        static let callback: DADiskMountCallback = { _, dissenter, context in
            let reply = Unmanaged<Reply>.fromOpaque(context!).takeRetainedValue()
            reply.success = dissenter == nil
            reply.done.signal()
        }
    }

    // There is no cancellation primitive for an accepted unmount. A timeout
    // would allow a second request to race a late success. Only the worker waits.
    private func request(_ start: (UnsafeMutableRawPointer) -> Void) -> Bool {
        let reply = Reply()
        start(Unmanaged.passRetained(reply).toOpaque())
        reply.done.wait()
        return reply.success
    }

    func unmount() -> Bool {
        request { DADiskUnmount(disk, 0, Reply.callback, $0) }
    }

    func mount(hidden: Bool) -> Bool {
        guard hidden else {
            return request { DADiskMount(disk, nil, 0, Reply.callback, $0) }
        }
        let option = "nobrowse" as CFString
        return withExtendedLifetime(option) {
            var arguments: [Unmanaged<CFString>?] = [.passUnretained(option), nil]
            return request { DADiskMountWithArguments(disk, nil, 0, Reply.callback, $0, &arguments) }
        }
    }
}
