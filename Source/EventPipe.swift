import Darwin
import Foundation

// Only allow known events and client hints across the pipe. Never forward raw hook JSON.
enum HookName: String, Codable {
    case UserPromptSubmit, PreToolUse, PermissionRequest, PostToolUse, Stop, Interrupt, SessionEnd, StopFailure
}

enum JobKind: String, Codable {
    case agent, command
}

enum AgentSource: String, Codable {
    var jobKind: JobKind { self == .runner || self == .manual ? .command : .agent }

    case runner = "sc-run"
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
        var jobName: String?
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
                    (msg.jobName?.utf8.count ?? 0) <= 80,
                    msg.jobName?.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) != true,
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
