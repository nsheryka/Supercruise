import AppKit
import SwiftUI

@MainActor
final class LightController: NSObject, ObservableObject, NSWindowDelegate {
    private let defaultsKey = "Supercruise.lighting.v1"
    private let hideDriveKey = "Supercruise.hideSidePulseDrive"
    @Published private(set) var hideDrive: Bool
    @Published private(set) var driveStatus: DriveVisibility = .missing
    @Published private(set) var checkingDrive = false
    private let applyVisibility: (Bool) -> DriveVisibility
    private var volumeChangedDuringCheck = false
    private var lastFallback = -TimeInterval.infinity
    @Published private(set) var prefs: LightPreferences
    @Published private(set) var status = "SidePulse is off"
    @Published private(set) var testing = false
    @Published private(set) var displayed = ""
    private let pipe = EventPipe()
    private var events = LightEvents()
    @Published private(set) var running = false
    @Published private(set) var listening = false
    @Published private(set) var lastHook: String?
    @Published private(set) var testStatus: String?
    @Published private(set) var hookState: HookSetup.State = .unavailable
    private(set) var testToken: String?
    private var lastSample: CardStatus?
    private var wakePending = false
    private let access: (String?) throws -> CardStatus
    private let clock: () -> TimeInterval
    private let defaults: UserDefaults
    private var lastSent: String?
    private var lastAccess: TimeInterval = 0
    private var nextRetry: TimeInterval = 0
    private var preview: LightRule?
    private var previewTask: Task<Void, Never>?
    private var window: NSWindow?
    var closedSettings: (() -> Void)?
    private let queue = DispatchQueue(label: "com.supercruise-mode.toggle.sd", qos: .utility)
    private var pending = 0
    private var deferredProgram: String?
    private var lastRequest = 0
    private var now: TimeInterval { clock() }

    init(defaults: UserDefaults = .standard,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         volumeNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
         applyVisibility: @escaping (Bool) -> DriveVisibility = DriveVisibility.apply,
         access: @escaping (String?) throws -> CardStatus = LightDevice.access) {
        self.defaults = defaults
        self.applyVisibility = applyVisibility
        hideDrive = defaults.object(forKey: hideDriveKey) as? Bool ?? true
        self.clock = clock
        self.access = access
        prefs =
            defaults.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode(LightPreferences.self, from: $0) } ?? LightPreferences()
        super.init()
        for event in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            volumeNotifications.addObserver(self, selector: #selector(volumeChanged(_:)), name: event, object: nil)
        }
    }

    @objc private func volumeChanged(_ note: Notification) {
        guard running || window != nil,
              let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
              LightDevice.matches(url.lastPathComponent) else { return }
        if note.name == NSWorkspace.didMountNotification && running && prefs.enabled { wakePending = true }
        if checkingDrive {
            volumeChangedDuringCheck = true
            return
        }
        if note.name == NSWorkspace.didUnmountNotification {
            driveStatus = .missing
            return
        }
        // Avoid an automatic remount loop if macOS repeatedly ignores nobrowse.
        if now - lastFallback < 3 { return }
        checkDrive()
    }

    func setHideDrive(_ value: Bool) {
        hideDrive = value
        defaults.set(value, forKey: hideDriveKey)
        checkDrive()
    }

    func checkDrive() {
        guard !checkingDrive else { return }
        checkingDrive = true
        volumeChangedDuringCheck = false
        let requested = hideDrive
        queue.async { [applyVisibility] in
            let result = applyVisibility(requested)
            DispatchQueue.main.async {
                let repeatedFallback = result == .unchanged && self.now - self.lastFallback < 3
                self.lastFallback = result == .unchanged ? self.now : -.infinity
                self.driveStatus = result
                self.checkingDrive = false
                if self.hideDrive != requested ||
                    (self.volumeChangedDuringCheck && !repeatedFallback && (self.running || self.window != nil)) {
                    self.checkDrive()
                }
            }
        }
    }

    private func consumeEvents() {
        guard running, prefs.enabled, prefs.agentEvents else {
            pipe.end()
            if listening { listening = false }
            if lastHook != nil { lastHook = nil }
            return
        }
        if !pipe.begin() {
            listening = false
            return
        }
        if !listening { listening = true }
        for message in pipe.messages() {
            if message.event == "test", message.key == testToken {
                showTestSequence()
                continue
            }
            if let event = Meaning(rawValue: message.event) {
                if message.hook {
                    lastHook = event.title + " at " + Date().formatted(date: .omitted, time: .standard)
                    testStatus = nil
                }
                events.receive(event, key: message.key, now: now)
            }
        }
    }

    func save(_ updated: LightPreferences) {
        let wasOn = prefs.enabled
        prefs = updated
        if let data = try? JSONEncoder().encode(updated) {
            defaults.set(data, forKey: defaultsKey)
        }
        if !updated.enabled || !updated.agentEvents { events.clearAgents() }
        cancelTest()
        consumeEvents()
        if updated.enabled {
            refresh(force: true)
        } else if wasOn {
            displayed = ""
            send("off\n")
        }
    }

    func setEnabled(_ value: Bool) {
        var updated = prefs
        updated.enabled = value
        save(updated)
    }

    func update(closed: Bool, battery: Battery?, thermal: ProcessInfo.ThermalState) {
        if !running {
            running = true
            checkDrive()
        }
        consumeEvents()
        events.closed = closed
        events.warning = (battery.map { $0.onBattery && $0.percent <= 20 } ?? false) || thermal == .fair
        refresh()
    }

    // Wait for the next sample to select the current rule after a system wake.
    func didWake() {
        if running { checkDrive() }
        if running && prefs.enabled { wakePending = true }
    }

    func clearAgents() {
        _ = pipe.messages()
        events.clearAgents()
        refresh()
    }

    func stop(warning: Bool) {
        guard running || testing else { return }
        cancelTest()
        running = false
        listening = false
        lastHook = nil
        wakePending = false
        pipe.end()
        events = LightEvents()
        if prefs.enabled {
            let rule = warning ? prefs.match(.warning) ?? prefs.match(.inactive) : prefs.match(.inactive)
            if rule?.program != lastSent { send(rule?.program ?? "off\n") }
        }
    }

    func drain() async {
        // Power restoration always precedes this bounded wait. A stuck card cannot hold the watchdog open.
        // Give an already-started remount time to put the card back before quitting.
        for _ in 0..<600 where checkingDrive {
            try? await Task.sleep(for: .milliseconds(100))
        }
        for _ in 0..<20 where pending > 0 {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func refresh(force: Bool = false) {
        guard prefs.enabled, force || now >= nextRetry else { return }
        let live = running ? events.current(prefs, now: now) : prefs.match(.inactive)
        let rule = (running && events.warning) ? live : preview ?? live
        displayed = rule?.title ?? "Off"
        let text = rule?.program ?? "off\n"
        if force || wakePending || lastSent != text {
            wakePending = false
            send(text)
        } else if running && now - lastAccess >= 55 && pending == 0 {
            send(nil)
        }
    }

    private func send(_ program: String?) {
        if let program { lastSent = program }
        if pending > 0 {
            // Keep only the latest state while a slow removable disk is busy.
            if let program { deferredProgram = program }
            return
        }
        lastAccess = now
        lastRequest += 1
        let request = lastRequest
        pending += 1
        status = "Checking SidePulse…"
        queue.async { [access] in
            let result = Result { try access(program) }
            DispatchQueue.main.async {
                self.pending -= 1
                guard request == self.lastRequest else { return }
                if let latest = self.deferredProgram {
                    self.deferredProgram = nil
                    self.send(latest)
                    return
                }
                switch result {
                case .failure(let error):
                    self.status = error.localizedDescription
                    self.lastSent = nil
                    self.nextRetry = self.now + 10
                case .success(let card):
                    let restarted = card.restarted(since: self.lastSample)
                    self.lastSample = card
                    self.status = self.prefs.enabled ? card.label : "SidePulse is off"
                    self.nextRetry = 0
                    // A probe can discover a restart. A write already applied the rule.
                    if program == nil && restarted && self.running && self.prefs.enabled {
                        self.refresh(force: true)
                    }
                }
            }
        }
    }

    func test(_ rule: LightRule) {
        guard prefs.enabled else { return }
        cancelTest()
        testing = true
        preview = rule
        refresh(force: true)
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.endTest() }
        }
    }
    private func cancelTest() {
        testToken = nil
        testStatus = nil
        previewTask?.cancel()
        previewTask = nil
        preview = nil
        testing = false
    }
    func endTest() {
        guard testing else { return }
        cancelTest()
        refresh(force: true)
    }

    func refreshHookStatus() {
        let state = HookSetup.current?.state ?? .unavailable
        if state != hookState { hookState = state }
    }

    func setupHooks() {
        guard let setup = HookSetup.current else {
            let error = NSAlert()
            error.messageText = "Codex hook template is missing"
            error.informativeText = "Reinstall the complete app bundle or use Codex Events.command."
            error.runModal()
            return
        }
        refreshHookStatus()
        let alert = NSAlert()
        alert.addButton(withTitle: "OK")
        let review = """
            Restart local Codex sessions. Review and trust the commands in Settings → Hooks or /hooks in Terminal. Then send a prompt and check Last hook.

            Cloud-coordinated ChatGPT Work sessions do not run local command hooks.
            """
        if hookState == .installed {
            alert.messageText = "Codex hooks configured"
            alert.informativeText = review + "\n\n" + setup.file.path
        } else if hookState != .absent {
            alert.messageText = "Manual setup required"
            alert.informativeText = "No files changed. Check " + setup.directory.path + " and merge the example as described in START-HERE.md."
        } else if Bundle.main.bundleURL.path != "/Applications/Supercruise Mode.app" {
            alert.messageText = "Install this version first"
            alert.informativeText = "Copy Supercruise Mode.app to Applications, then open SidePulse Lighting from that copy."
        } else {
            alert.messageText = "Set up Codex events for this account?"
            alert.informativeText = "Create " + setup.file.path + " with six commands for local Codex prompts, tool use, permission requests, stops and interrupts. They run even when lighting is off. The sender discards prompts and results and forwards only the event and a hashed session ID.\n\n“/Applications/Supercruise Mode.app/Contents/MacOS/Supercruise” --hook"
            alert.buttons[0].title = "Create Hooks"
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let result = NSAlert()
            do {
                try setup.install()
                result.messageText = "Review hooks in Codex"
                result.informativeText = review
            } catch {
                result.messageText = "Couldn’t create hooks"
                result.informativeText = error.localizedDescription
            }
            refreshHookStatus()
            result.runModal()
            return
        }
        alert.runModal()
    }

    func testAgentEvents() {
        guard listening, let executable = Bundle.main.executableURL else { return }
        cancelTest()
        let token = UUID().uuidString
        testToken = token
        testing = true
        testStatus = "Waiting for the local sender…"
        let sender = Process()
        sender.executableURL = executable
        sender.arguments = ["--test-event", token]
        do { try sender.run() } catch {
            cancelTest()
            testStatus = "Test sender could not start"
            return
        }
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.testToken == token else { return }
            self.cancelTest()
            self.testStatus = "No reply from the local sender"
        }
    }

    private func showTestSequence() {
        testToken = nil
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            for event in [Meaning.working, .done] {
                guard !Task.isCancelled, let self else { return }
                self.preview = self.prefs.match(event)
                self.testStatus = "Local test received • " + (self.preview?.title ?? "No enabled rule")
                self.refresh(force: true)
                try? await Task.sleep(for: .seconds(3))
            }
            guard !Task.isCancelled else { return }
            self?.endTest()
            if self?.lastHook == nil {
                self?.testStatus = "Local test passed • Send a real prompt to check hooks"
            }
        }
    }

    func show() {
        refreshHookStatus()
        checkDrive()
        if window == nil {
            let view = LightingEditor(controller: self, draft: prefs)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Supercruise  •  SidePulse Pro"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
    func dismiss() { window?.close() }
    func windowWillClose(_ notification: Notification) {
        endTest()
        testStatus = nil
        window = nil
        closedSettings?()
    }
}
