import AppKit
import SwiftUI

@MainActor
final class LightController: NSObject, ObservableObject, NSWindowDelegate {
    private let defaultsKey = "Supercruise.lighting.v1"
    @Published private(set) var prefs: LightPreferences
    @Published private(set) var status = "SidePulse is off"
    @Published private(set) var testing = false
    @Published private(set) var displayed = ""
    private let pipe = EventPipe()
    private var events = LightEvents()
    private var running = false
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
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    override init() {
        prefs =
            UserDefaults.standard.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode(LightPreferences.self, from: $0) } ?? LightPreferences()
        super.init()
    }

    private func consumeEvents() {
        guard running, prefs.enabled, prefs.agentEvents else {
            pipe.end()
            return
        }
        guard pipe.begin() else {
            status = "Local agent events unavailable"
            return
        }
        for message in pipe.messages() {
            if let event = Meaning(rawValue: message.event) {
                events.receive(event, key: message.key, now: now)
            }
        }
    }

    func save(_ updated: LightPreferences) {
        let wasOn = prefs.enabled
        prefs = updated
        if let data = try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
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
        running = true
        consumeEvents()
        events.closed = closed
        events.warning = (battery.map { $0.onBattery && $0.percent <= 20 } ?? false) || thermal == .fair
        refresh()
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
        pipe.end()
        events = LightEvents()
        if prefs.enabled {
            let rule = warning ? prefs.match(.warning) ?? prefs.match(.inactive) : prefs.match(.inactive)
            if rule?.program != lastSent { send(rule?.program ?? "off\n") }
        }
    }

    func drain() async {
        // Power restoration always precedes this bounded wait. A stuck card cannot hold the watchdog open.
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
        if force || lastSent != text {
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
        queue.async {
            let result: String
            let success: Bool
            do {
                result = try LightDevice.access(program: program)
                success = true
            } catch {
                result = error.localizedDescription
                success = false
            }
            DispatchQueue.main.async {
                self.pending -= 1
                guard request == self.lastRequest else { return }
                if let latest = self.deferredProgram {
                    self.deferredProgram = nil
                    self.send(latest)
                    return
                }
                self.status = success && !self.prefs.enabled ? "SidePulse is off" : result
                if !success {
                    self.lastSent = nil
                    self.nextRetry = self.now + 10
                } else {
                    self.nextRetry = 0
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

    func show() {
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
        window = nil
        closedSettings?()
    }
}
