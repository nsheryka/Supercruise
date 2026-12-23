import Foundation
import Darwin

// Only create our own file. Never edit existing hook definitions or Codex trust.
struct HookSetup {
    enum State: String {
        case absent = "Hooks not installed"
        case installed = "Hooks configured"
        case manual = "Review existing hooks"
        case unavailable = "Check Codex folder"
    }

    let directory: URL
    let template: Data
    var file: URL { directory.appendingPathComponent("hooks.json") }

    static var current: HookSetup? {
        guard let url = Bundle.main.url(forResource: "Codex-hooks.example", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        let env = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? ""
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = env.isEmpty ? home.appendingPathComponent(".codex") : URL(fileURLWithPath: env)
        return HookSetup(directory: dir, template: data)
    }

    private func regularFile(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && st.st_mode & S_IFMT == S_IFREG
            && st.st_size <= 2_000_000 && st.st_uid == getuid()
    }

    var state: State {
        var st = stat()
        if lstat(directory.path, &st) != 0 { return errno == ENOENT ? .absent : .unavailable }
        guard st.st_mode & S_IFMT == S_IFDIR, st.st_uid == getuid() else { return .unavailable }
        if lstat(file.path, &st) == 0 {
            guard regularFile(file), let data = try? Data(contentsOf: file),
                  let existing = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
                  let sample = try? JSONSerialization.jsonObject(with: template) as? NSDictionary
            else { return .manual }
            return existing == sample ? .installed : .manual
        }
        guard errno == ENOENT else { return .unavailable }
        let config = directory.appendingPathComponent("config.toml")
        if lstat(config.path, &st) == 0 {
            guard regularFile(config), let text = try? String(contentsOf: config, encoding: .utf8)
            else { return .manual }
            // Keep in sync with Codex Events.command. Trust metadata alone is safe.
            if text.range(of: #"(?m)^[ \t]*(?:\[\[?[ \t]*)?["']?hooks["']?[ \t]*(?!\.[ \t]*["']?state["']?[ \t]*[.\]=])[.\]=]"#,
                          options: .regularExpression) != nil { return .manual }
        } else if errno != ENOENT { return .unavailable }
        return .absent
    }

    func install() throws {
        guard state == .absent else { throw CocoaError(.fileWriteFileExists) }
        if mkdir(directory.path, 0o700) != 0 && errno != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let dir = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard dir >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(dir) }
        let fd = openat(dir, "hooks.json", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: template)
        try handle.close()
    }
}
