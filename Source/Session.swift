import Foundation

// Only the two fixed pmset invocations run with elevated privileges. This
// watcher runs as the user and receives input through a private pipe.
let watchdog = #"""
umask 077
exec 9>>"$1" || exit 1
/usr/bin/lockf -t 0 9 || { print 'Another session holds the sleep lock.'; exit 1; }
# Check under the lock, immediately after the host commits to starting.
IFS= read -r -t 10 request && [[ "$request" == start ]] || exit 1
settings=$(/usr/bin/pmset -g) || { print 'Cannot read power settings.'; exit 1; }
if print -r -- "$settings" | /usr/bin/grep -Eq '^[[:space:]]*SleepDisabled[[:space:]]+1([[:space:]]|$)'; then
    print 'System sleep was already disabled.'
    exit 1
fi

restore() {
    trap '' HUP INT TERM PIPE
    for attempt in 1 2 3; do
        /usr/bin/sudo -n -k /usr/bin/pmset -a disablesleep 0 </dev/null && return 0
        /bin/sleep 1
    done
    return 1
}

# Defer catchable termination through the command and ownership handoff.
# A rejected command never grants us permission to undo another session.
owns_sleep=0
stopping=0
trap 'if (( owns_sleep )); then restore; fi' EXIT
trap 'stopping=1' HUP INT TERM PIPE
if (trap '' HUP INT TERM PIPE; exec /usr/bin/sudo -n -k /usr/bin/pmset -a disablesleep 1 </dev/null); then
    owns_sleep=1
else
    print 'The account could not disable system sleep.'
    exit 1
fi
trap 'exit 1' HUP INT TERM PIPE
(( stopping )) && exit 1
print 'ready'
while IFS= read -r -t 30 heartbeat; do
    [[ "$heartbeat" == live ]] || break
done
"""#

struct CommandResult {
    let status: Int32
    let output: String
}

func run(_ executable: String, _ arguments: [String]) throws -> CommandResult {
    let output = Pipe()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return CommandResult(status: process.terminationStatus,
                         output: String(decoding: data, as: UTF8.self))
}

func askForAdministrator(_ command: String) throws -> CommandResult {
    let script = """
        on run argv
            do shell script (item 1 of argv) with administrator privileges
        end run
        """
    return try run("/usr/bin/osascript", ["-e", script, command])
}

enum SleepPermission {
    static let path = "/private/etc/sudoers.d/supercruise-\(getuid())"
    static var installed: Bool { FileManager.default.fileExists(atPath: path) }

    // User-supplied names, bundle paths and scripts never enter this rule.
    private static let rule = "#\(getuid()) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0"

    static var install: String {
        #"""
        set -eu
        umask 077
        target='\#(path)'
        [ -d /private/etc/sudoers.d ] || { echo 'The sudoers.d folder is unavailable.' >&2; exit 1; }
        /usr/sbin/visudo -cq
        temp=$(/usr/bin/mktemp /private/etc/sudoers.d/.supercruise.XXXXXXXX)
        trap '/bin/rm -f "$temp"' EXIT
        /usr/bin/printf '%s\n' '\#(rule)' > "$temp"
        /usr/sbin/chown root:wheel "$temp"
        /bin/chmod 0440 "$temp"
        /usr/sbin/visudo -cqf "$temp"
        /bin/ln "$temp" "$target" || exit 1
        if ! /usr/sbin/visudo -cq; then
            /bin/rm -f "$target"
            echo 'macOS rejected the permission file. Setup was rolled back.' >&2
            exit 1
        fi
        """#
    }

    static var remove: String {
        #"""
        set -eu
        target='\#(path)'
        [ -f "$target" ] || exit 0
        [ "$(/bin/cat "$target")" = '\#(rule)' ] || { echo 'Permission file has been modified.' >&2; exit 1; }
        /bin/rm "$target"
        """#
    }
}

final class Session {
    private let process = Process()
    private let commands = Pipe()
    private let response = Pipe()

    init() {
        let lock = FileManager.default.temporaryDirectory.appendingPathComponent("supercruise-mode.lock")
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "-c", watchdog, "supercruise", lock.path]
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = commands
        process.standardOutput = response
        process.standardError = response
        _ = fcntl(commands.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    func start() throws {
        try process.run()
        try commands.fileHandleForWriting.write(contentsOf: Data("start\n".utf8))
    }

    func startupResponse() -> String {
        let reader = response.fileHandleForReading
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 12_000) > 0 else {
            return "The power command did not respond in time."
        }
        let data = reader.availableData
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var healthy: Bool { process.isRunning }

    func heartbeat() throws {
        try commands.fileHandleForWriting.write(contentsOf: Data("live\n".utf8))
    }

    func end() {
        try? commands.fileHandleForWriting.close()
    }
}
