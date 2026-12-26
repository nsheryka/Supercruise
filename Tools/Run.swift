import Darwin
import Foundation

// The command stays in the shell's foreground process group, with its original
// terminal and file descriptors. Forward signals sent to the wrapper directly.
private var child: pid_t = 0
private var pending: sig_atomic_t = 0
private func forward(_ sig: Int32) {
    let saved = errno
    if child > 0 { kill(child, sig) } else { pending = sig }
    errno = saved
}

@main
struct Runner {
    static let usage = """
        Usage: sc-run [--name LABEL] [--] COMMAND [ARG ...]
          sc-run ./Allrun
          sc-run --name "CFD run" mpirun -np 16 simpleFoam -parallel

        Reports one job to Supercruise. Only the optional label, a random ID
        and job status are sent. The command runs even if Supercruise is off.
        """

    static func fail(_ message: String, _ code: Int32 = 64) -> Never {
        FileHandle.standardError.write(Data(("sc-run: " + message + "\n").utf8))
        exit(code)
    }

    static func main() {
        let args = CommandLine.arguments
        var index = 1
        var name: String?
        if args.count > 1 && ["--help", "-h"].contains(args[1]) { print(usage); return }
        if args.count > 1 && args[1] == "--name" {
            guard args.count > 2 else { fail(usage) }
            let value = args[2].trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, value.utf8.count <= 80, value.rangeOfCharacter(from: .controlCharacters) == nil
            else { fail("Use a single-line name of 1–80 UTF-8 bytes.") }
            name = value
            index = 3
        }
        if index < args.count && args[index] == "--" { index += 1 }
        else if index < args.count && args[index].hasPrefix("-") { fail(usage) }
        guard index < args.count, !args[index].isEmpty else { fail(usage) }

        let job = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let report: @Sendable (String) -> Void = { [name] event in
            EventPipe.post(.init(event: event, key: job, hook: false, source: .runner, jobName: name))
        }
        let signals = [SIGINT, SIGTERM, SIGHUP, SIGQUIT]
        for sig in signals { signal(sig, forward) }
        signal(SIGCHLD, SIG_DFL)
        let argv = CommandLine.unsafeArgv.advanced(by: index)
        var pid: pid_t = 0
        let error = posix_spawnp(&pid, argv.pointee!, nil, nil, argv, environ)
        if error != 0 {
            report("error")
            fail("\(args[index]): \(String(cString: strerror(error)))", error == ENOENT ? 127 : 126)
        }
        child = pid
        if pending != 0 { kill(pid, pending) }
        report("working")

        // Serialize ticks with the final message so a late heartbeat cannot
        // reactivate a finished job. Only isolated tests can shorten the interval.
        let queue = DispatchQueue(label: "com.supercruise.sc-run")
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let test = EventPipe.directory.contains(".test-") && getenv("SUPERCRUISE_TEST_FAST_TICK") != nil
        let interval: DispatchTimeInterval = test ? .milliseconds(200) : .seconds(300)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { report("working") }
        timer.resume()

        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno == EINTR { continue }
            child = 0
            queue.sync { timer.cancel(); report("error") }
            fail("Could not wait for the command.", 1)
        }
        child = 0
        // Darwin wait status: low 7 bits are the terminating signal, high
        // byte is the exit code on normal termination.
        let sig = status & 0x7f
        let code = sig == 0 ? (status >> 8) & 0xff : 128 + sig
        let interrupted = signals.contains(sig) || [129, 130, 131, 143].contains(code)
        queue.sync {
            timer.cancel()
            report(interrupted ? "interrupted" : code == 0 ? "done" : "error")
        }
        exit(code)
    }
}
