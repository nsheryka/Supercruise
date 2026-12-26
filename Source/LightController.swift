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
    private let localActivity: LocalActivityMonitor
    @Published private(set) var detectionStatus = "Detection off"
    var detecting: Bool { running && prefs.enabled && prefs.detectLocal }
    private(set) var events = LightEvents()
    private let timeoutKey = "Supercruise.agentTimeoutMinutes"
    static let timeoutChoices = [15, 30, 60, 120, 240, 480, 1440]
    @Published private(set) var timeoutMinutes = 60
    @Published private(set) var chosenRule: LightRule?
    @Published private(set) var selectionReason = "SidePulse is off."
    @Published private(set) var cardResult = "No card write this session"
    @Published private(set) var stall: String?
    private var driveStarted: TimeInterval?
    private var needsOff = false
    private var writeFailed = false
    private var activityWindow: NSWindow?
    private var testStage: UUID?
    private var stageResult: Bool?
    private var deferredStage: UUID?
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
    private var finalProgram: String?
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
    var now: TimeInterval { clock() }

    init(defaults: UserDefaults = .standard,
         activityDirectory: URL = LocalTurnReader.directory,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         volumeNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
         applyVisibility: @escaping (Bool) -> DriveVisibility = DriveVisibility.apply,
         access: @escaping (String?) throws -> CardStatus = LightDevice.access) {
        self.defaults = defaults
        localActivity = LocalActivityMonitor(directory: activityDirectory)
        self.applyVisibility = applyVisibility
        hideDrive = defaults.object(forKey: hideDriveKey) as? Bool ?? true
        self.clock = clock
        self.access = access
        prefs =
            defaults.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode(LightPreferences.self, from: $0) } ?? LightPreferences()
        super.init()
        prefs.migrate()
        if prefs.detectLocal { detectionStatus = "Detection paused" }
        if prefs.enabled {
            status = "Supercruise inactive"
            selectionReason = "Start Supercruise to receive agent events."
        }
        let savedTimeout = defaults.integer(forKey: timeoutKey)
        if Self.timeoutChoices.contains(savedTimeout) { timeoutMinutes = savedTimeout }
        events.timeout = Double(timeoutMinutes * 60)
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
        driveStarted = now
        watchForStall()
        volumeChangedDuringCheck = false
        let requested = hideDrive
        queue.async { [applyVisibility] in
            let result = applyVisibility(requested)
            DispatchQueue.main.async {
                let repeatedFallback = result == .unchanged && self.now - self.lastFallback < 3
                self.lastFallback = result == .unchanged ? self.now : -.infinity
                self.driveStatus = result
                self.checkingDrive = false
                self.driveStarted = nil
                self.updateStall()
                if self.hideDrive != requested ||
                    (self.volumeChangedDuringCheck && !repeatedFallback && (self.running || self.window != nil)) {
                    self.checkDrive()
                }
            }
        }
    }

    // A slow remount must finish on the same disk before we issue another
    // request. Surface the delay without blocking the UI or abandoning recovery.
    private func watchForStall() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.updateStall() }
    }

    private func updateStall() {
        let message: String?
        if let driveStarted, now - driveStarted >= 10 {
            message = "Drive check delayed. LED updates are queued."
        } else if pending > 0 && now - lastAccess >= 10 {
            message = "SidePulse has not answered for 10 seconds."
        } else { message = nil }
        if message != stall { stall = message }
    }

    static func expiryLabel(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) hr"
    }
    var expiryLabel: String { Self.expiryLabel(timeoutMinutes) }

    func setTimeout(_ minutes: Int) {
        guard Self.timeoutChoices.contains(minutes) else { return }
        timeoutMinutes = minutes
        defaults.set(minutes, forKey: timeoutKey)
        events.timeout = Double(minutes * 60)
        if running { refresh() }
    }

    func clearHistory() {
        events.clearHistory()
        lastHook = nil
        objectWillChange.send()
    }

    private func pollLocalActivity() {
        guard detecting else { return }
        localActivity.poll(now: now, timeout: events.timeout) { [weak self] status, messages in
            guard let self, self.detecting else { return }
            if self.detectionStatus != status { self.detectionStatus = status }
            let changed = self.events.localHistoryAvailable != self.localActivity.watching
            self.events.localHistoryAvailable = self.localActivity.watching
            guard changed || !messages.isEmpty else { return }
            // Give any queued permission hook priority over a passive start.
            self.consumeEvents()
            for message in messages { self.events.receive(message, now: self.now, prefs: self.prefs) }
            self.refresh()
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
            guard message.source != .observed else { continue }
            if message.event == "test", message.key == testToken {
                recordTest("Local sender", "Received")
                showTestSequence()
                continue
            }
            if let event = Meaning(rawValue: message.event) {
                events.receive(message, now: now, prefs: prefs)
                if message.hook {
                    let title: String
                    switch events.history.first?.note {
                    case "Filtered": title = "Filtered interrupt"
                    case "Checking": title = "Checking prompt"
                    default: title = event.title
                    }
                    lastHook = title + " at " + Date().formatted(date: .omitted, time: .standard)
                    if !testing { testStatus = nil }
                }
            }
        }
    }

    func save(_ updated: LightPreferences) {
        let wasOn = prefs.enabled
        let wasDetecting = detecting
        let wasReceiving = prefs.agentEvents
        prefs = updated
        if let data = try? JSONEncoder().encode(updated) {
            defaults.set(data, forKey: defaultsKey)
        }
        if wasDetecting && !detecting { localActivity.reset() }
        if !detecting {
            detectionStatus = prefs.detectLocal ? "Detection paused" : "Detection off"
        }
        if !updated.enabled {
            events.resetSession()
        } else if !updated.agentEvents && !updated.detectLocal {
            events.clearAgents()
            events.clearHistory()
        } else {
            if wasDetecting && !detecting { events.disableSource(observation: true) }
            if wasReceiving && !updated.agentEvents { events.disableSource(observation: false) }
        }
        cancelTest()
        consumeEvents()
        pollLocalActivity()
        if updated.enabled {
            needsOff = false
            refresh(force: true)
        } else if wasOn {
            displayed = ""
            chosenRule = nil
            selectionReason = "SidePulse is off."
            needsOff = true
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
        updateStall()
        consumeEvents()
        pollLocalActivity()
        events.closed = closed
        events.warning = (battery.map { $0.onBattery && $0.percent <= 20 } ?? false) || thermal == .fair
        if needsOff && !prefs.enabled && pending == 0 && now >= nextRetry {
            send("off\n")
        }
        refresh()
    }

    // Wait for the next sample to select the current rule after a system wake.
    func didWake() {
        if running { checkDrive() }
        if running && prefs.enabled { wakePending = true }
    }

    func clearAgents() {
        _ = pipe.messages()
        if detecting { localActivity.reset(cleared: true) }
        events.clearAgents()
        events.log(.init(agent: nil, event: "Status cleared", source: .system, time: now, note: "Manual reset"))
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
        localActivity.reset()
        detectionStatus = prefs.detectLocal ? "Detection paused" : "Detection off"
        events = LightEvents()
        events.timeout = Double(timeoutMinutes * 60)
        if needsOff && pending == 0 { send("off\n") }
        if prefs.enabled {
            let rule = warning ? prefs.match(.warning) ?? prefs.match(.inactive) : prefs.match(.inactive)
            let program = rule?.shutdownProgram(timeout: events.timeout) ?? "off\n"
            if program != lastSent { send(program) }
        }
    }

    func drain(shutdown: Bool = false) async {
        // Power restoration always precedes this bounded wait. A stuck card cannot hold the watchdog open.
        // Give an already-started remount time to put the card back before quitting.
        for _ in 0..<(shutdown ? 25 : 600) where checkingDrive {
            try? await Task.sleep(for: .milliseconds(100))
        }
        for attempt in 0..<(shutdown ? 3 : 1) {
            if attempt > 0 {
                guard pending == 0, writeFailed, let final = finalProgram else { break }
                try? await Task.sleep(for: .milliseconds(250))
                send(final)
            }
            for _ in 0..<20 where pending > 0 {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func refresh(force: Bool = false) {
        guard prefs.enabled else { return }
        let live = running ? events.current(prefs, now: now) : prefs.match(.inactive)
        let rule = (running && events.warning) ? live : preview ?? live
        let previewing = preview != nil && !(running && events.warning)
        let reason = previewing ? "A temporary preview is active." : events.reason(for: rule, prefs: prefs)
        if rule != chosenRule { chosenRule = rule }
        if reason != selectionReason { selectionReason = reason }
        if displayed != (rule?.title ?? "Off") { displayed = rule?.title ?? "Off" }
        guard force || now >= nextRetry else { return }
        let text = (!running && !previewing ? rule?.shutdownProgram(timeout: events.timeout) : rule?.program) ?? "off\n"
        if force || wakePending || lastSent != text {
            wakePending = false
            send(text, stage: previewing ? testStage : nil)
        } else if running && now - lastAccess >= 55 && pending == 0 {
            send(nil)
        }
    }

    private func send(_ program: String?, stage: UUID? = nil) {
        if let program {
            lastSent = program
            finalProgram = program
        }
        if pending > 0 {
            // Keep only the latest state while a slow removable disk is busy.
            if let program { deferredProgram = program; deferredStage = stage }
            return
        }
        lastAccess = now
        lastRequest += 1
        let request = lastRequest
        pending += 1
        watchForStall()
        status = "Checking SidePulse…"
        queue.async { [access] in
            let result = Result { try access(program) }
            DispatchQueue.main.async {
                self.pending -= 1
                self.updateStall()
                guard request == self.lastRequest else { return }
                if program != nil {
                    let time = Date().formatted(date: .omitted, time: .standard)
                    switch result {
                    case .success:
                        self.writeFailed = false
                        self.cardResult = "Write confirmed · " + time
                        if stage != nil && stage == self.testStage { self.stageResult = true }
                        if !self.prefs.enabled && program == "off\n" { self.needsOff = false }
                    case .failure:
                        self.writeFailed = true
                        self.cardResult = "Write failed · " + time
                        if stage != nil && stage == self.testStage { self.stageResult = false }
                    }
                }
                if let latest = self.deferredProgram {
                    self.deferredProgram = nil
                    let latestStage = self.deferredStage
                    self.deferredStage = nil
                    self.send(latest, stage: latestStage)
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
        testStage = nil
        stageResult = nil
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
        } else if Bundle.main.bundleURL.path != "/Applications/Supercruise.app" {
            alert.messageText = "Install this version first"
            alert.informativeText = "Copy Supercruise.app to Applications, then open SidePulse Lighting from that copy."
        } else {
            alert.messageText = "Set up Codex events for this account?"
            alert.informativeText = "Create " + setup.file.path + " with six commands for local Codex prompts, tool use, permission requests, stops and interrupts. They run even when lighting is off. The sender discards prompts and results and forwards the event name, a source hint and hashed session and turn IDs.\n\n“/Applications/Supercruise.app/Contents/MacOS/Supercruise” --hook"
            alert.buttons[0].title = "Create Hooks"
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let result = NSAlert()
            do {
                try setup.install()
                result.informativeText = review
                result.messageText = "Review hooks in Codex"
            } catch {
                result.messageText = "Couldn’t configure hooks"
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
            recordTest("Local sender", "Launch failed")
            return
        }
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.testToken == token else { return }
            self.cancelTest()
            self.testStatus = "No reply from the local sender"
            self.recordTest("Local sender", "No reply")
        }
    }

    private func recordTest(_ event: String, _ result: String) {
        events.log(.init(agent: nil, event: event, source: .test, time: now, note: result))
    }

    private func showTestSequence() {
        testToken = nil
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            guard let self else { return }
            var result = "Sender received · Both card writes confirmed"
            for event in [Meaning.working, .done] {
                guard !Task.isCancelled else { return }
                guard !self.events.warning, let rule = self.prefs.match(event) else {
                    result = self.events.warning ? "Sender received · Warning overrides test" : "Sender received · Missing test rule"
                    self.recordTest(event.title, self.events.warning ? "Warning active" : "Missing rule")
                    break
                }
                self.preview = rule
                self.testStage = UUID()
                self.stageResult = nil
                self.testStatus = "Sender received · " + rule.title
                self.refresh(force: true)
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                if self.stageResult != true {
                    result = self.stageResult == false ? "Sender received · Card write failed" : "Sender received · Card write unconfirmed"
                    self.recordTest(event.title, self.stageResult == false ? "Write failed" : "Unconfirmed")
                    break
                }
                self.recordTest(event.title, "Write confirmed")
            }
            guard !Task.isCancelled else { return }
            self.endTest()
            self.testStatus = result
        }
    }

    func showActivity() {
        if activityWindow == nil {
            let view = AgentActivityPanel(controller: self)
            let panel = NSWindow(contentViewController: NSHostingController(rootView: view))
            panel.title = "Supercruise  •  Agent Activity"
            panel.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.setContentSize(NSSize(width: 860, height: 630))
            panel.center()
            activityWindow = panel
        }
        NSApp.activate()
        activityWindow?.makeKeyAndOrderFront(nil)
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
        if let closing = notification.object as? NSWindow, closing === activityWindow {
            activityWindow = nil
        } else {
            endTest()
            testStatus = nil
            window = nil
        }
        if window == nil && activityWindow == nil { closedSettings?() }
    }
}
