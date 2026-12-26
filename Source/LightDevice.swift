import CryptoKit
import Darwin
import Foundation

enum DeviceError: LocalizedError {
    case missing, ambiguous, invalid
    case io(Int32)
    var errorDescription: String? {
        switch self {
        case .missing: "Connect a writable SidePulse Pro."
        case .ambiguous: "Connect just one SidePulse Pro."
        case .invalid: "Unrecognized card or LED file."
        case .io(let n): "SidePulse • " + String(cString: strerror(n))
        }
    }
}

// Compare successive samples against the elapsed host time, even if a rebooted
// card has already surpassed its previous (short) uptime by the next poll.
struct CardStatus {
    let version: String
    let serial: String
    let uptimeMS: UInt64?
    let sampledAt: TimeInterval

    func restarted(since previous: Self?) -> Bool {
        guard let previous else { return false }
        if serial != previous.serial || version != previous.version { return true }
        guard let old = previous.uptimeMS, let new = uptimeMS else { return false }
        let elapsed = max(0, sampledAt - previous.sampledAt)
        return new < old || Double(new - old) / 1000 + 3 < elapsed
    }
    var label: String { "SidePulse Pro  •  " + version }
}

enum LightDevice {
    struct Volume {
        let path: String
        let device: String
        let hidden: Bool
        let readOnly: Bool
        let card: CardStatus
    }

    static func matches(_ name: String) -> Bool {
        name.range(of: #"^sidepulse( ?pro)?( [0-9]+)?$"#,
                   options: [.caseInsensitive, .regularExpression]) != nil
    }

    static func access(program: String?) throws -> CardStatus {
        try inspect(program: program).card
    }

    // Never follow an alias or create a missing file on removable media.
    static func inspect(program: String? = nil) throws -> Volume {
        let volumes = try FileManager.default.contentsOfDirectory(atPath: "/Volumes")
        let names = volumes.filter(matches)
        guard let name = names.first else { throw DeviceError.missing }
        guard names.count == 1 else { throw DeviceError.ambiguous }
        let root = "/Volumes/" + name
        let fd = open(root, O_DIRECTORY | O_NOFOLLOW | O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw DeviceError.io(errno) }
        defer { close(fd) }
        var mount = statfs()
        guard fstatfs(fd, &mount) == 0 else { throw DeviceError.io(errno) }
        let path = withUnsafeBytes(of: &mount.f_mntonname) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let format = withUnsafeBytes(of: &mount.f_fstypename) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        guard path == root, format == "msdos" else { throw DeviceError.invalid }
        let status = openat(fd, "STATUS.TXT", O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard status >= 0 else { throw DeviceError.io(errno) }
        defer { close(status) }
        let sample = try readStatus(status)
        let lights = openat(
            fd, "LEDS.LED", (program == nil ? O_RDONLY : O_WRONLY) | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard lights >= 0 else { throw DeviceError.io(errno) }
        defer { close(lights) }
        var info = stat()
        guard fstat(lights, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 512 else {
            throw DeviceError.invalid
        }
        if let program { try writeProgram(program, to: lights) }
        let device = withUnsafeBytes(of: &mount.f_mntfromname) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return Volume(path: path, device: device, hidden: mount.f_flags & UInt32(MNT_DONTBROWSE) != 0,
                      readOnly: mount.f_flags & UInt32(MNT_RDONLY) != 0, card: sample)
    }

    // A normal read with F_NOCACHE can still return an old STATUS.TXT page.
    // Evict just that page, then fetch one aligned sector with read-ahead off.
    static func readStatus(_ fd: Int32) throws -> CardStatus {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= 512
        else { throw DeviceError.invalid }
        guard fcntl(fd, F_NOCACHE, 1) == 0, fcntl(fd, F_RDAHEAD, 0) == 0 else {
            throw DeviceError.io(errno)
        }
        guard let page = mmap(nil, 512, PROT_READ, MAP_SHARED, fd, 0), page != MAP_FAILED
        else { throw DeviceError.io(errno) }
        defer { munmap(page, 512) }
        guard msync(page, 512, MS_INVALIDATE) == 0 else { throw DeviceError.io(errno) }
        let bytes = UnsafeMutableRawPointer.allocate(byteCount: 512, alignment: Int(getpagesize()))
        defer { bytes.deallocate() }
        let count = pread(fd, bytes, 512, 0)
        guard count == 512 else { throw DeviceError.io(count < 0 ? errno : EIO) }
        return try validate(String(decoding: UnsafeRawBufferPointer(start: bytes, count: count), as: UTF8.self))
    }

    static func validate(_ text: String) throws -> CardStatus {
        let fields = text.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace) }
        func value(_ field: String) -> String? {
            fields.first(where: { $0.count == 2 && $0[0] == field }).map { String($0[1]) }
        }
        guard let version = value("release_version"),
            version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
            value("firmware_version") != nil, let serial = value("serial"), value("app_version") == nil
        else { throw DeviceError.invalid }
        return CardStatus(version: version, serial: serial,
                          uptimeMS: value("uptime_ms").flatMap(UInt64.init),
                          sampledAt: ProcessInfo.processInfo.systemUptime)
    }

    static func writeProgram(_ program: String, to fd: Int32) throws {
        let bytes = Array(program.utf8)
        guard (1...512).contains(bytes.count), program.split(separator: "\n").count <= 20 else {
            throw DeviceError.invalid
        }
        let count = bytes.withUnsafeBytes { pwrite(fd, $0.baseAddress!, $0.count, 0) }
        guard count == bytes.count else { throw DeviceError.io(count < 0 ? errno : EIO) }
        guard ftruncate(fd, off_t(count)) == 0, fsync(fd) == 0 else { throw DeviceError.io(errno) }
    }
}

// Only allow known events and client hints across the pipe. Never forward raw hook JSON.
enum HookName: String, Codable {
    case UserPromptSubmit, PreToolUse, PermissionRequest, PostToolUse, Stop, Interrupt, SessionEnd, StopFailure
    var meaning: Meaning {
        switch self {
        case .UserPromptSubmit, .PreToolUse, .PostToolUse: .working
        case .PermissionRequest: .waiting
        case .Stop, .SessionEnd: .done
        case .Interrupt: .interrupted
        case .StopFailure: .error
        }
    }
}

enum AgentSource: String, Codable {
    case observed = "Local detection"
    case hook = "Local hook", desktop = "Desktop hook", terminal = "CLI hook"
    case manual = "Manual", workSignal = "Work signal", test = "Self-test", system = "Supercruise"

    static var hookSource: Self {
        // Only report an explicit runtime hint. No window inference from paths or parent processes.
        switch ProcessInfo.processInfo.environment["CODEX_INTERNAL_ORIGINATOR_OVERRIDE"] {
        case "codex_work_desktop", "codex_desktop": .desktop
        case "codex_cli_rs": .terminal
        default: .hook
        }
    }
}

struct LightSignal {
    static func identifier(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func fromHook(_ data: Data) -> EventPipe.Message? {
        struct Input: Decodable {
            let hook_event_name: HookName
            let session_id: String?
            let turn_id: String?
        }
        func token(_ value: String?) -> String? {
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return identifier(value)
        }
        guard let input = try? JSONDecoder().decode(Input.self, from: data) else { return nil }
        let session = token(input.session_id)
        return .init(event: input.hook_event_name.meaning.rawValue, key: session ?? "missing", hook: true,
                     name: input.hook_event_name, turn: token(input.turn_id), source: .hookSource,
                     missingSession: session == nil)
    }

    static func run(_ args: [String]) -> Bool {
        guard args.count > 1 else { return false }
        switch args[1] {
        case "--hook":
            // Bound memory while draining oversized tool responses.
            var data = Data()
            while let part = try? FileHandle.standardInput.read(upToCount: 65536), !part.isEmpty {
                if data.count <= 4 * 1024 * 1024 { data.append(part) }
            }
            if data.count <= 4 * 1024 * 1024, let message = fromHook(data) { EventPipe.post(message) }
        case "--test-event":
            if args.count == 3, UUID(uuidString: args[2]) != nil {
                EventPipe.post(event: "test", key: args[2])
            }
        case "--work-event":
            // An explicit signal from a Work chat is never evidence that a hook ran.
            // Don't guess a shared identity when the client supplies no thread ID.
            guard args.count == 3, ["working", "waiting", "done", "interrupted", "error"].contains(args[2]),
                  let thread = ProcessInfo.processInfo.environment["CODEX_THREAD_ID"],
                  !thread.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
            EventPipe.post(.init(event: args[2], key: identifier("work:" + thread), hook: false, source: .workSignal))
        case "--event":
            guard args.count >= 3, ["working", "waiting", "done", "interrupted", "error", "custom"].contains(args[2])
            else { return true }
            let key = args.count > 3 ? String(args[3].prefix(128)) : "local"
            EventPipe.post(event: args[2], key: args[2] == "custom" ? key : identifier(key))
        default: return false
        }
        return true
    }
}

// Shortcuts can give a launched app its own Darwin temporary directory. Use a
// fixed, owner-only directory shared by senders and the listener on this Mac.
final class EventPipe {
    struct Message: Codable {
        let event: String
        let key: String
        let hook: Bool
        // Optional for 0.4.5 senders.
        var name: HookName?
        var turn: String?
        var source: AgentSource?
        var missingSession: Bool?
    }
    static let directory: String = {
        let base = "/private/tmp/com.supercruise-mode.lights-\(getuid())"
        // Tests and their child senders share a UUID, never a caller-supplied path.
        guard let value = getenv("SUPERCRUISE_TEST_CHANNEL") else { return base }
        let channel = UUID(uuidString: String(cString: value)) ?? UUID()
        return base + ".test-" + channel.uuidString
    }()
    static let path = directory + "/events.fifo"

    private static func secureDirectory(create: Bool) -> Bool {
        if create && mkdir(directory, 0o700) != 0 && errno != EEXIST { return false }
        var st = stat()
        return lstat(directory, &st) == 0 && st.st_uid == getuid()
            && st.st_mode & S_IFMT == S_IFDIR && st.st_mode & 0o777 == 0o700
    }
    private var descriptor: Int32 = -1
    private var directoryLock: Int32 = -1
    private var buffer = Data()

    private static func valid(_ info: stat) -> Bool {
        info.st_uid == getuid() && info.st_mode & S_IFMT == S_IFIFO && info.st_mode & 0o077 == 0
    }

    static func post(event: String, key: String, hook: Bool = false) {
        post(Message(event: event, key: key, hook: hook))
    }

    static func post(_ message: Message) {
        guard secureDirectory(create: false),
            var bytes = try? JSONEncoder().encode(message),
            bytes.count < 512
        else { return }
        var st = stat()
        guard lstat(path, &st) == 0, valid(st) else { return }
        let fd = open(path, O_WRONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard fstat(fd, &st) == 0, valid(st) else { return }
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        bytes.append(10)
        _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
    }

    func begin() -> Bool {
        if descriptor >= 0 {
            if stillConnected { return true }
            end()
        }
        guard Self.secureDirectory(create: true) else { return false }
        // Darwin does not support flock on FIFOs. Lock the containing directory.
        let lock = open(Self.directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard lock >= 0 else { return false }
        defer { if directoryLock < 0 { close(lock) } }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return false }
        let path = Self.path
        var st = stat()
        guard mkfifo(path, 0o600) == 0 || errno == EEXIST,
            lstat(path, &st) == 0, Self.valid(st)
        else { return false }
        let fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        guard fstat(fd, &st) == 0, Self.valid(st) else {
            close(fd)
            return false
        }
        descriptor = fd
        directoryLock = lock
        return true
    }

    private var stillConnected: Bool {
        var a = stat()
        var b = stat()
        return fstat(descriptor, &a) == 0 && lstat(Self.path, &b) == 0
            && a.st_dev == b.st_dev && a.st_ino == b.st_ino && Self.valid(b)
    }

    func end() {
        guard descriptor >= 0 else { return }
        if stillConnected { unlink(Self.path) }
        close(descriptor)
        close(directoryLock)
        directoryLock = -1
        descriptor = -1
        buffer.removeAll()
    }
    deinit { end() }
    func messages() -> [Message] {
        guard descriptor >= 0 else { return [] }
        var block = [UInt8](repeating: 0, count: 4096)
        var result = [Message]()
        for _ in 0..<4 {
            let count = read(descriptor, &block, block.count)
            if count <= 0 { break }
            buffer.append(contentsOf: block.prefix(count))
            while let newline = buffer.firstIndex(of: 10) {
                if let msg = try? JSONDecoder().decode(Message.self, from: buffer[..<newline]),
                    msg.key.count <= 128, (msg.turn?.count ?? 0) <= 32
                {
                    result.append(msg)
                }
                buffer.removeSubrange(...newline)
            }
            if buffer.count > 512 { buffer.removeAll() }
        }
        return result
    }
}
