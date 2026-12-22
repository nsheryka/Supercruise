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

enum LightDevice {
    // Never follow an alias or create a missing file on removable media.
    static func access(program: String?) throws -> String {
        let volumes = try FileManager.default.contentsOfDirectory(atPath: "/Volumes")
        let names = volumes.filter {
            $0.range(
                of: #"^sidepulse( ?pro)?( [0-9]+)?$"#,
                options: [.caseInsensitive, .regularExpression]) != nil
        }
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
        _ = fcntl(status, F_NOCACHE, 1)
        var bytes = [UInt8](repeating: 0, count: 1024)
        let count = read(status, &bytes, bytes.count)
        guard count > 0 else { throw DeviceError.invalid }
        let version = try validate(String(decoding: bytes.prefix(count), as: UTF8.self))
        let lights = openat(
            fd, "LEDS.LED", (program == nil ? O_RDONLY : O_WRONLY) | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard lights >= 0 else { throw DeviceError.io(errno) }
        defer { close(lights) }
        var info = stat()
        guard fstat(lights, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 512 else {
            throw DeviceError.invalid
        }
        if let program { try writeProgram(program, to: lights) }
        return "SidePulse Pro  •  " + version
    }

    static func validate(_ text: String) throws -> String {
        let fields = text.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace) }
        func value(_ field: String) -> String? {
            fields.first(where: { $0.count == 2 && $0[0] == field }).map { String($0[1]) }
        }
        guard let version = value("release_version"),
            version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
            value("firmware_version") != nil, value("serial") != nil, value("app_version") == nil
        else { throw DeviceError.invalid }
        return version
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

// Limit the hook interface to light events. No power commands, raw event logs or network.
struct LightSignal {
    static func fromHook(_ data: Data) -> (String, String)? {
        struct Input: Decodable {
            let hook_event_name: String
            let session_id: String?
        }
        guard let input = try? JSONDecoder().decode(Input.self, from: data) else { return nil }
        let event: Meaning
        switch input.hook_event_name {
        case "UserPromptSubmit", "PreToolUse", "PostToolUse": event = .working
        case "PermissionRequest": event = .waiting
        case "Stop", "SessionEnd", "Interrupt": event = .done
        case "StopFailure": event = .error
        default: return nil
        }
        return (event.rawValue, String((input.session_id ?? "local").prefix(128)))
    }
    static func run(_ args: [String]) -> Bool {
        guard args.count > 1 else { return false }
        let signal: (String, String)?
        switch args[1] {
        case "--hook":
            var data = Data()
            // Bound memory while still draining large tool results so the sender can exit normally.
            while let part = try? FileHandle.standardInput.read(upToCount: 65536), !part.isEmpty {
                if data.count <= 4 * 1024 * 1024 { data.append(part) }
            }
            signal = data.count > 4 * 1024 * 1024 ? nil : fromHook(data)
        case "--event":
            guard args.count >= 3 else { return true }
            signal = (args[2], args.count > 3 ? String(args[3].prefix(128)) : "local")
        default: return false
        }
        if let (event, key) = signal, ["working", "waiting", "done", "error", "custom"].contains(event) {
            let identifier =
                event == "custom"
                ? key
                : SHA256.hash(data: Data(key.utf8)).prefix(16)
                    .map { String(format: "%02x", $0) }.joined()
            EventPipe.post(event: event, key: identifier)
        }
        return true
    }
}

// A same-account FIFO in Darwin's per-user temporary directory. No disk-backed event history.
// One writer call per message, below PIPE_BUF. A missing reader is a normal no-op.
final class EventPipe {
    struct Message: Codable {
        let event: String
        let key: String
    }
    private static var path: String? {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, buf.count)
        guard n > 1, n <= buf.count else { return nil }
        return (String(cString: buf) as NSString).appendingPathComponent("supercruise-lights-v1.fifo")
    }
    private var descriptor: Int32 = -1
    private var buffer = Data()

    private static func valid(_ info: stat) -> Bool {
        info.st_uid == getuid() && info.st_mode & S_IFMT == S_IFIFO && info.st_mode & 0o077 == 0
    }

    static func post(event: String, key: String) {
        guard let path, var bytes = try? JSONEncoder().encode(Message(event: event, key: key)),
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
        if descriptor >= 0 { return true }
        guard let path = Self.path else { return false }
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
        return true
    }

    func end() {
        guard descriptor >= 0 else { return }
        var a = stat()
        var b = stat()
        if let path = Self.path, fstat(descriptor, &a) == 0, lstat(path, &b) == 0,
            a.st_dev == b.st_dev && a.st_ino == b.st_ino && Self.valid(b)
        {
            unlink(path)
        }
        close(descriptor)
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
                    msg.key.count <= 128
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
