import AppKit
import OSLog

@MainActor
private final class Supercruise: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum State { case off, starting, on, stopping, needsRestore }
    private let lights = LightController()
    private let domain = PowerDomain()
    private let log = Logger(subsystem: "com.supercruise-mode.toggle", category: "session")
    private var state = State.off
    private var session: Session?
    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var lid = LidMonitor()
    private var lastHeartbeat: TimeInterval = 0
    private var lastBatteryCheck: TimeInterval = 0
    private var battery: Battery?
    private var missingReadings = 0
    private var displayRequestPending = false
    private var receivedURL = false

    func application(_ application: NSApplication, open urls: [URL]) {
        receivedURL = true
        if urls.contains(where: { $0.absoluteString == "supercruise-mode://toggle" }) {
            toggle()
        } else if urls.contains(where: { $0.absoluteString == "supercruise-mode://lighting" }) {
            openLighting()
        } else if state == .off {
            application.terminate(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Let Launch Services deliver an initial URL before handling a Finder launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            self.promptForManualLaunch()
        }
    }

    private func promptForManualLaunch() {
        guard !receivedURL else { return }
        let alert = NSAlert()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        alert.messageText = "Supercruise" + (version.map { " " + $0 } ?? "")
        alert.informativeText = "Keep this Mac awake when the lid closes. Use the red menu bar badge or your shortcut to turn it off."
        alert.addButton(withTitle: "Turn On")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "SidePulse Lighting…")
        if SleepPermission.installed { alert.addButton(withTitle: "Remove Authorization…") }
        NSApp.activate()
        let choice = alert.runModal()
        guard !receivedURL else { return }
        switch choice {
        case .alertFirstButtonReturn: toggle()
        case .alertThirdButtonReturn: openLighting()
        case NSApplication.ModalResponse(rawValue: 1003):
            state = .stopping
            Task { await removeAuthorization() }
        default: NSApp.terminate(nil)
        }
    }

    @objc private func openLighting() {
        lights.closedSettings = { [weak self] in
            guard let self, self.state == .off else { return }
            self.finish()
        }
        lights.show()
    }

    @objc private func toggleLights() { lights.setEnabled(!lights.prefs.enabled) }
    @objc private func openActivity() { lights.showActivity() }
    @objc private func resetLights() { lights.clearAgents() }

    private func removeAuthorization() async {
        guard domain.sleepDisabled == false else {
            showMessage("Turn off Supercruise first", "Restore normal sleep before removing authorization.")
            finish()
            return
        }
        let result = await Task.detached { try? askForAdministrator(SleepPermission.remove) }.value
        if result?.status == 0 {
            showMessage("Authorization removed", "The next start will ask you to set up Supercruise again.")
        } else if result?.output.contains("(-128)") != true {
            showMessage("Couldn’t remove authorization", result?.output ?? "Administrator approval failed.")
        }
        finish()
    }

    private func authorize() async -> Bool {
        if SleepPermission.installed { return true }
        let alert = NSAlert()
        alert.messageText = "Allow Supercruise toggles without a password?"
        alert.informativeText = """
            One administrator approval lets programs running under your Mac account use two commands without a password.

            /usr/bin/pmset -a disablesleep 1
            /usr/bin/pmset -a disablesleep 0

            This installs an account-specific rule in /etc/sudoers.d. To remove it, turn off Supercruise, open the app from Finder and choose Remove Authorization.
            """
        alert.addButton(withTitle: "Set Up Once")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { finish(); return false }
        let result = await Task.detached { try? askForAdministrator(SleepPermission.install) }.value
        if result?.status == 0 && SleepPermission.installed { return true }
        if result?.output.contains("(-128)") == true {
            finish()
        } else {
            let detail = result?.output ?? ""
            failStart(detail.isEmpty ? "Couldn’t verify the account permission file." : detail)
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopMonitoring()
        session?.end()
        lights.stop(warning: false)
    }

    @objc private func toggle() {
        switch state {
        case .off:
            state = .starting
            Task { await start() }
        case .on:
            stop()
        case .needsRestore:
            state = .stopping
            Task { await retryRestore() }
        case .starting, .stopping:
            break
        }
    }

    private func start() async {
        guard domain.sleepDisabled == false else {
            failStart(domain.sleepDisabled == true
                ? "System sleep is already disabled. Restore normal sleep before starting a session."
                : StopReason.sleepMissing.rawValue)
            return
        }
        guard domain.lidClosed != nil else { failStart(StopReason.lidMissing.rawValue); return }
        if let reason = StopReason.safety(battery: Battery.current(), thermal: ProcessInfo.processInfo.thermalState) {
            failStart(reason.rawValue)
            return
        }
        guard await authorize() else { return }
        guard domain.sleepDisabled == false else {
            failStart("The system sleep setting changed during setup. Check it before starting again.")
            return
        }
        let newSession = Session()
        session = newSession
        do {
            try newSession.start()
        } catch {
            failStart(error.localizedDescription)
            return
        }
        let response = await Task.detached { newSession.startupResponse() }.value
        guard response == "ready" else {
            let details = response.isEmpty ? "The sleep monitor exited before startup." : response
            // Only a ready watchdog transfers recovery responsibility to the app.
            // Before then it handles its own cleanup on EOF, even if startup timed out.
            failStart(details)
            return
        }
        for _ in 0..<40 {
            if newSession.healthy && domain.sleepDisabled == true {
                state = .on
                startMonitoring()
                if state == .on { showIndicator() }
                return
            }
            try? await Task.sleep(for: .milliseconds(125))
        }
        newSession.end()
        if domain.sleepDisabled == false {
            failStart("pmset completed, but the Mac’s power controller still reports that sleep is allowed. Supercruise stopped.")
        } else {
            stop(reason: .guardLost)
        }
    }

    private func failStart(_ message: String) {
        session?.end()
        showMessage("Supercruise couldn’t start", message)
        finish()
    }

    private func startMonitoring() {
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Monitor closed-lid power and thermal conditions")
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(displaySlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(displayWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(systemWoke), name: NSWorkspace.didWakeNotification, object: nil)
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(sample), userInfo: nil, repeats: true)
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        sample()
    }

    private func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    @objc private func displaySlept() {
        if domain.lidClosed == true {
            _ = lid.sample(closed: true, display: .asleep, time: ProcessInfo.processInfo.systemUptime)
        }
    }

    @objc private func systemWoke() { lights.didWake() }

    @objc private func displayWoke() {
        if domain.lidClosed == true { lid.observedWake() }
    }

    @objc private func sample() {
        guard state == .on, let session else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if lastBatteryCheck == 0 || now - lastBatteryCheck >= 5 || battery == nil {
            battery = Battery.current()
            lastBatteryCheck = now
        }
        let reason = StopReason.safety(battery: battery, thermal: ProcessInfo.processInfo.thermalState)
        if reason == .heat || reason == .lowBattery { stop(reason: reason); return }
        let disabled = domain.sleepDisabled
        if disabled == false { stop(); return }
        guard let closed = domain.lidClosed, disabled != nil, battery != nil else {
            missingReadings += 1
            if missingReadings >= 3 {
                stop(reason: reason ?? (disabled == nil ? .sleepMissing : .lidMissing))
            }
            return
        }
        missingReadings = 0
        if lastHeartbeat == 0 || now - lastHeartbeat >= 5 {
            guard session.healthy else { stop(reason: .guardLost); return }
            do { try session.heartbeat() } catch { stop(reason: .guardLost); return }
            lastHeartbeat = now
        }
        lights.update(closed: closed, battery: battery, thermal: ProcessInfo.processInfo.thermalState)
        guard !displayRequestPending || !closed else { return }
        switch lid.sample(closed: closed, display: closed ? DisplayState.current() : .unknown, time: now) {
        case .none: break
        case .sleepDisplay: requestDisplaySleep()
        case .stop: stop(reason: .display)
        }
    }

    private func requestDisplaySleep() {
        displayRequestPending = true
        Task {
            defer { displayRequestPending = false }
            guard state == .on, domain.lidClosed == true else { return }
            let display = DisplayState.current()
            guard display == .awake || display == .noOnlineDisplays else { return }
            let status = await Task.detached {
                try? run("/usr/bin/pmset", ["displaysleepnow"]).status
            }.value
            if status != 0 && state == .on && domain.lidClosed == true {
                lid.requestFailed()
            }
        }
    }

    private func stop(reason: StopReason? = nil) {
        state = .stopping
        stopMonitoring()
        session?.end()
        lights.stop(warning: reason == .lowBattery || reason == .heat)
        if let reason { log.notice("Ending session. \(reason.rawValue, privacy: .public)") }
        Task {
            for _ in 0..<48 {
                if domain.sleepDisabled == false && session?.healthy != true {
                    finish()
                    return
                }
                try? await Task.sleep(for: .milliseconds(125))
            }
            if domain.sleepDisabled == false { finish(); return }
            if reason == .guardLost && domain.sleepDisabled == true {
                await retryRestore()
            } else {
                needsRestore()
            }
        }
    }

    private func needsRestore() {
        state = .needsRestore
        showIndicator()
        statusItem?.button?.toolTip = "Sleep restoration failed. Click to retry."
        showMessage("Couldn’t verify normal sleep",
                    "Click the red badge or use your shortcut to retry. If needed, run sudo pmset -a disablesleep 0 in Terminal.")
    }

    private func retryRestore() async {
        guard domain.sleepDisabled != false else { finish(); return }
        _ = await Task.detached {
            try? run("/usr/bin/sudo", ["-n", "-k", "/usr/bin/pmset", "-a", "disablesleep", "0"])
        }.value
        if domain.sleepDisabled == false { finish() } else { needsRestore() }
    }

    private func finish() {
        state = .stopping
        session?.end()
        session = nil
        if let statusItem {
            statusItem.menu?.cancelTracking()
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
        Task {
            await lights.drain(shutdown: true)
            NSApp.terminate(nil)
        }
    }

    private func showIndicator() {
        guard statusItem == nil else { return }
        let label = "SUPERCRUISE MODE"
        let title = NSAttributedString(string: label, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        let titleSize = title.size()
        let size = NSSize(width: ceil(titleSize.width) + 16, height: 18)
        let badge = NSImage(size: size, flipped: false) { rect in
            NSColor(srgbRed: 0.70, green: 0.06, blue: 0.11, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            title.draw(at: NSPoint(x: 8, y: (rect.height - titleSize.height) / 2))
            return true
        }
        badge.isTemplate = false
        let item = NSStatusBar.system.statusItem(withLength: size.width + 6)
        item.button?.image = badge
        item.button?.toolTip = "Click to turn off Supercruise"
        item.button?.setAccessibilityLabel(label)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if state == .stopping {
            menu.addItem(withTitle: "Restoring normal sleep…", action: nil, keyEquivalent: "")
            return
        }
        let retry = state == .needsRestore
        let description = retry ? "Normal sleep unconfirmed" : lid.summary
        menu.addItem(withTitle: description, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        if !retry {
            let label = lights.prefs.enabled ? "Turn Off SidePulse" : "Turn On SidePulse"
            menu.addItem(withTitle: label, action: #selector(toggleLights), keyEquivalent: "").target = self
            menu.addItem(withTitle: "SidePulse Lighting…", action: #selector(openLighting), keyEquivalent: ",").target = self
            menu.addItem(withTitle: "Job Activity…", action: #selector(openActivity), keyEquivalent: "").target = self
            if let delay = lights.stall { menu.addItem(withTitle: delay, action: nil, keyEquivalent: "") }
            if lights.prefs.enabled {
                menu.addItem(withTitle: lights.status, action: nil, keyEquivalent: "")
                menu.addItem(withTitle: lights.displayed, action: nil, keyEquivalent: "")
                if lights.prefs.agentEvents || lights.prefs.detectLocal {
                    menu.addItem(withTitle: "Clear Job Status", action: #selector(resetLights), keyEquivalent: "").target = self
                }
            }
            menu.addItem(.separator())
        }
        let title = retry ? "Retry Sleep Restoration" : "Turn Off Supercruise"
        menu.addItem(withTitle: title, action: #selector(toggle), keyEquivalent: "").target = self
    }

    private func showMessage(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        alert.runModal()
    }
}

@main
private struct SupercruiseApp {
    @MainActor
    static func main() {
        if LightSignal.run(CommandLine.arguments) { return }
        DriveVisibility.runWorker(CommandLine.arguments)
        let app = NSApplication.shared
        let delegate = Supercruise()
        app.setActivationPolicy(.accessory)
        // Use this bundle's artwork even if macOS still has a previous build's icon cached.
        if let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let url = Bundle.main.url(forResource: name, withExtension: nil),
           let icon = NSImage(contentsOf: url) {
            app.applicationIconImage = icon
        }
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
