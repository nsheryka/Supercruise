import CryptoKit
import Darwin
import Foundation

/// Installs a standalone, signed copy. Moving or removing the GUI app cannot
/// break commands in a user's scripts. Never replace an unrecognized file.
struct RunnerSetup {
    enum State: Equatable { case available, installed, update, conflict, unavailable }
    enum SetupError: LocalizedError {
        case directory, conflict, profile, missing
        var errorDescription: String? {
            switch self {
            case .directory: "Check that ~/.local and its bin folder are yours, writable and not symbolic links."
            case .conflict: "Another file already uses ~/.local/bin/sc-run. It was left untouched."
            case .profile: "Could not safely edit ~/.zshrc. Use the full command path or configure PATH manually."
            case .missing: "The bundled sc-run command is missing. Reinstall Supercruise."
            }
        }
    }

    let home: URL
    let helper: URL
    let defaults: UserDefaults
    static var current: Self {
        Self(home: FileManager.default.homeDirectoryForCurrentUser,
             helper: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/sc-run"), defaults: .standard)
    }
    private let hashKey = "Supercruise.runnerDigest"
    private var local: URL { home.appendingPathComponent(".local") }
    private var bin: URL { local.appendingPathComponent("bin") }
    var command: URL { bin.appendingPathComponent("sc-run") }
    private var profile: URL { home.appendingPathComponent(".zshrc") }

    private func checkFolders(create: Bool) throws {
        for url in [local, bin] {
            if create && mkdir(url.path, 0o700) != 0 && errno != EEXIST { throw SetupError.directory }
            var s = stat()
            if lstat(url.path, &s) != 0 {
                if !create && errno == ENOENT { return }
                throw SetupError.directory
            }
            guard s.st_mode & S_IFMT == S_IFDIR, s.st_uid == getuid(), s.st_mode & 0o022 == 0
            else { throw SetupError.directory }
        }
    }

    private func digest(_ url: URL) -> Data? {
        var s = stat()
        guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_mode & 0o111 != 0,
              s.st_size > 0, s.st_size < 8_000_000, let bytes = try? Data(contentsOf: url) else { return nil }
        return Data(SHA256.hash(data: bytes))
    }

    var state: State {
        guard let bundled = digest(helper) else { return .unavailable }
        do { try checkFolders(create: false) } catch { return .conflict }
        var s = stat()
        guard lstat(command.path, &s) == 0 else { return errno == ENOENT ? .available : .conflict }
        guard s.st_uid == getuid(), s.st_nlink == 1, s.st_mode & 0o022 == 0,
              let actual = digest(command) else { return .conflict }
        if actual == bundled { return .installed }
        return actual == defaults.data(forKey: hashKey) ? .update : .conflict
    }

    func install() throws {
        try checkFolders(create: true)
        guard let bundled = digest(helper) else { throw SetupError.missing }
        let temp = bin.appendingPathComponent(".sc-run-" + UUID().uuidString)
        try FileManager.default.copyItem(at: helper, to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard chmod(temp.path, 0o700) == 0, digest(temp) == bundled else { throw SetupError.missing }
        switch state {
        case .available:
            guard link(temp.path, command.path) == 0 else { throw SetupError.conflict }
        case .installed: return
        case .update:
            guard rename(temp.path, command.path) == 0 else { throw SetupError.directory }
        default: throw SetupError.conflict
        }
        defaults.set(bundled, forKey: hashKey)
    }

    func remove() throws {
        let status = state
        guard status == .installed || status == .update else { throw SetupError.conflict }
        guard unlink(command.path) == 0 else { throw SetupError.directory }
        defaults.removeObject(forKey: hashKey)
    }

    // Finder's environment is not Terminal's PATH. Let users explicitly opt
    // into a guarded zsh addition, without running or sourcing their profile.
    static let pathBlock = """

    # >>> Supercruise sc-run >>>
    if [[ -x "$HOME/.local/bin/sc-run" && ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
        export PATH="$PATH:$HOME/.local/bin"
    fi
    # <<< Supercruise sc-run <<<

    """

    private func profileData(_ handle: FileHandle) throws -> Data {
        var st = stat()
        guard fstat(handle.fileDescriptor, &st) == 0, st.st_uid == getuid(), st.st_nlink == 1,
              st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o022 == 0, st.st_size <= 1_000_000,
              flock(handle.fileDescriptor, LOCK_EX | LOCK_NB) == 0 else { throw SetupError.profile }
        return try handle.readToEnd() ?? Data()
    }

    var hasPathBlock: Bool {
        let fd = open(profile.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        return (try? profileData(handle))?.range(of: Data(Self.pathBlock.utf8)) != nil
    }

    func setPathBlock(_ enable: Bool) throws {
        if enable && state != .installed { throw SetupError.missing }
        let flags = O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
        let fd = open(profile.path, enable ? flags | O_CREAT : flags, 0o600)
        guard fd >= 0 else { throw SetupError.profile }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        let contents = try profileData(handle)
        let block = Data(Self.pathBlock.utf8)
        if enable {
            if contents.range(of: block) != nil { return }
            guard contents.range(of: Data("# >>> Supercruise sc-run".utf8)) == nil else { throw SetupError.profile }
            try handle.write(contentsOf: block)
        } else {
            // Never truncate unrelated edits made after our block.
            guard contents.suffix(block.count) == block else { throw SetupError.profile }
            try handle.truncate(atOffset: UInt64(contents.count - block.count))
        }
    }
}
