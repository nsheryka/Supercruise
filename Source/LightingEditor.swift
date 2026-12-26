import AppKit
import SwiftUI

extension RGB {
    var swatch: Color { Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255) }
}

private struct Wheel: View {
    @Binding var color: RGB
    private var ns: NSColor {
        NSColor(
            srgbRed: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255, alpha: 1)
    }
    private var hue: Double { ns.hueComponent }
    private var saturation: Double { ns.saturationComponent }
    private var level: Double { ns.brightnessComponent }
    private func update(_ h: Double, _ s: Double, _ v: Double) {
        guard
            let c = NSColor(colorSpace: .sRGB, hue: h, saturation: s, brightness: v, alpha: 1).usingColorSpace(
                .sRGB)
        else { return }
        var rgb = RGB(0)
        rgb.r = UInt8(clamping: Int((c.redComponent * 255).rounded()))
        rgb.g = UInt8(clamping: Int((c.greenComponent * 255).rounded()))
        rgb.b = UInt8(clamping: Int((c.blueComponent * 255).rounded()))
        color = rgb
    }
    var body: some View {
        Circle()
            .fill(
                AngularGradient(
                    colors: [
                        .redRGB, Color(.sRGB, red: 1, green: 1, blue: 0),
                        Color(.sRGB, red: 0, green: 1, blue: 0), Color(.sRGB, red: 0, green: 1, blue: 1),
                        Color(.sRGB, red: 0, green: 0, blue: 1), Color(.sRGB, red: 1, green: 0, blue: 1),
                        .redRGB,
                    ], center: .center)
            )
            .overlay(
                Circle().fill(
                    RadialGradient(
                        colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: 54))
            )
            .overlay(
                Circle().stroke(.white, lineWidth: 2).frame(width: 10, height: 10).shadow(radius: 1)
                    .offset(x: cos(hue * 2 * .pi) * saturation * 53, y: sin(hue * 2 * .pi) * saturation * 53)
            )
            .frame(width: 108, height: 108)
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { point in
                    let x = point.location.x - 54
                    let y = point.location.y - 54
                    let angle = atan2(y, x) / (2 * .pi)
                    update(angle < 0 ? angle + 1 : angle, min(1, hypot(x, y) / 54), level == 0 ? 1 : level)
                }
            )
            .accessibilityLabel("Color wheel. Use the RGB fields for exact values.")
    }
}

extension Color {
    fileprivate static let redRGB = Color(.sRGB, red: 1, green: 0, blue: 0)
}

private struct RGBControls: View {
    @Binding var color: RGB
    func channel(_ name: String, _ key: WritableKeyPath<RGB, UInt8>, _ tint: Color) -> some View {
        let byte = Binding<Int>(
            get: { Int(color[keyPath: key]) }, set: { color[keyPath: key] = UInt8(clamping: $0) })
        return HStack {
            Text(name).font(.caption.bold()).frame(width: 14)
            Slider(
                value: Binding(
                    get: { Double(byte.wrappedValue) }, set: { byte.wrappedValue = Int($0.rounded()) }),
                in: 0...255, step: 1
            ).tint(tint).accessibilityLabel(name)
            TextField(name, value: byte, format: .number).monospacedDigit().frame(width: 46)
                .multilineTextAlignment(.trailing)
        }
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 9) {
                ForEach(RGB.palette.indices, id: \.self) { i in
                    let (name, rgb) = RGB.palette[i]
                    Button {
                        color = rgb
                    } label: {
                        Circle().fill(rgb.swatch).frame(width: 21, height: 21)
                            .overlay(Circle().stroke(.gray.opacity(0.35)))
                            .overlay(
                                Circle().stroke(color == rgb ? Color.accentColor : .clear, lineWidth: 2)
                                    .padding(-3))
                    }.buttonStyle(.plain).help(name).accessibilityLabel(name)
                }
                Spacer()
                Text(color.hex).font(.system(.body, design: .monospaced))
            }
            HStack(spacing: 20) {
                Wheel(color: $color)
                VStack(spacing: 9) {
                    channel("R", \.r, .red)
                    channel("G", \.g, .green)
                    channel("B", \.b, .blue)
                }
                RoundedRectangle(cornerRadius: 8).fill(color.swatch).frame(width: 36, height: 94)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.gray.opacity(0.3)))
            }
        }
    }
}

private struct Strip: View {
    let rule: LightRule
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !rule.mode.animated)) { clock in
            let frame = rule.frame(clock.date.timeIntervalSinceReferenceDate)
            HStack(spacing: 19) {
                ForEach(0..<8, id: \.self) { i in
                    let hue = frame[i].swatch
                    RoundedRectangle(cornerRadius: 5).fill(hue).frame(width: 24, height: 16)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.12)))
                        .shadow(color: hue.opacity(0.9), radius: 7).shadow(color: hue.opacity(0.5), radius: 17)
                }
            }.frame(maxWidth: .infinity).frame(height: 62)
                .background(
                    RoundedRectangle(cornerRadius: 14).fill(Color(red: 0.048, green: 0.059, blue: 0.08)))
        }
    }
}

struct LightingEditor: View {
    @ObservedObject var controller: LightController
    final class FormData: ObservableObject {
        @Published var draft: LightPreferences
        @Published var selected: UUID?
        @Published var confirmReset = false
        init(_ prefs: LightPreferences) {
            draft = prefs
            selected = prefs.rules.first?.id
        }
    }
    @ObservedObject private var form: FormData
    init(controller: LightController, draft: LightPreferences) {
        self.controller = controller
        self.form = FormData(draft)
    }
    private var draft: LightPreferences {
        get { form.draft }
        nonmutating set { form.draft = newValue }
    }
    private var selected: UUID? {
        get { form.selected }
        nonmutating set { form.selected = newValue }
    }
    private var index: Int? { draft.rules.firstIndex { $0.id == selected } }

    private func add(copy: Bool) {
        var value = LightRule(meaning: .closed, mode: .rainbow, color: RGB(0xFF7100), hz: 0.5)
        if copy, let i = index {
            value = draft.rules[i]
            value.id = UUID()
        }
        let insertion = copy ? (index ?? draft.rules.count - 1) + 1 :
            draft.rules.firstIndex { $0.meaning.defaultRank > value.meaning.defaultRank } ?? draft.rules.count
        draft.rules.insert(value, at: insertion)
        selected = value.id
    }
    private func shift(_ d: Int) {
        guard let index, draft.rules.indices.contains(index + d) else { return }
        draft.rules.swapAt(index, index + d)
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lighting rules").font(.headline).padding(.horizontal, 14)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(draft.rules) { item in
                            let chosen = item.id == selected
                            Button {
                                selected = item.id
                            } label: {
                                HStack(spacing: 10) {
                                    Circle().fill(
                                        item.mode == .off
                                            ? AnyShapeStyle(Color.secondary)
                                            : item.mode == .rainbow
                                                ? AnyShapeStyle(
                                                    AngularGradient(
                                                        colors: [.red, .yellow, .green, .blue, .purple, .red],
                                                        center: .center)) : AnyShapeStyle(item.color.swatch)
                                    )
                                    .frame(width: 11, height: 11).overlay(Circle().stroke(.gray.opacity(0.3)))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title).lineLimit(1).fontWeight(.medium)
                                        Text(item.mode.title).font(.caption).foregroundStyle(
                                            chosen ? .white.opacity(0.84) : Color.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    if !item.enabled { Image(systemName: "pause.circle") }
                                }.padding(.horizontal, 10).frame(height: 39).contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(chosen ? Color.white : .primary)
                                .opacity(item.enabled || chosen ? 1 : 0.52)
                                .background(
                                    RoundedRectangle(cornerRadius: 8).fill(chosen ? Color.accentColor : .clear)
                                )
                                .id(item.id)
                        }
                    }.padding(.horizontal, 8)
                }.onChange(of: selected) { _, id in if let id { scroll.scrollTo(id) } }
            }
            HStack(spacing: 8) {
                Button {
                    add(copy: false)
                } label: {
                    Image(systemName: "plus")
                }.help("Add rule")
                Button {
                    add(copy: true)
                } label: {
                    Image(systemName: "plus.square.on.square")
                }.disabled(index == nil).help("Duplicate rule")
                Button {
                    if let i = index {
                        draft.rules.remove(at: i)
                        selected = draft.rules.isEmpty ? nil : draft.rules[min(i, draft.rules.count - 1)].id
                    }
                } label: {
                    Image(systemName: "minus")
                }.disabled(index == nil).help("Remove rule")
                Spacer()
                Button {
                    shift(-1)
                } label: {
                    Image(systemName: "chevron.up")
                }.disabled((index ?? 0) == 0).help("Move up")
                Button {
                    shift(1)
                } label: {
                    Image(systemName: "chevron.down")
                }.disabled((index ?? draft.rules.count) >= draft.rules.count - 1).help("Move down")
            }.padding(.horizontal, 14)
            Text("Top matching rule wins. Use ↑ ↓ to reorder.").font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 14)
        }.padding(.vertical, 16).frame(width: 263).background(.quaternary.opacity(0.55))
    }

    private func timingHint(_ rule: LightRule) -> String {
        switch rule.meaning {
        case .active: return "From lighting startup. Expiry never changes sleep settings."
        case .closed: return "From each lid closure. Opening the lid ends this pattern."
        case .warning: return "Only the light expires. Battery and heat protection continue."
        case .inactive: return "The card handles this final pattern after shutdown."
        case .working, .multiple, .waiting: return "From the latest matching activity. Expiry does not cancel work."
        case .custom: return "From the latest custom signal. Clear Job Status resets it."
        case .error: return "From the failure. New work does not dismiss this alert."
        case .done, .interrupted: return "From the latest result. Clear Job Status resets it."
        }
    }

    @ViewBuilder func detail(_ rule: Binding<LightRule>) -> some View {
        let item = rule.wrappedValue
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Preview").font(.headline)
                Spacer()
                Toggle("Rule enabled", isOn: rule.enabled)
                Button(controller.testing ? "Stop test" : "Test on card · 10s") {
                    if controller.testing { controller.endTest() } else { controller.test(item) }
                }.disabled(!controller.prefs.enabled)
            }
            Strip(rule: item)
            Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 8) {
                GridRow {
                    Text("Event").foregroundStyle(.secondary)
                    Picker("Event", selection: rule.meaning) {
                        ForEach(Meaning.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden()
                }
                if item.meaning == .working {
                    GridRow {
                        Text("Job source").foregroundStyle(.secondary)
                        Picker("Job source", selection: rule.workingKind) {
                            Text("All jobs").tag(JobKind?.none)
                            Text("AI agents").tag(JobKind?.some(.agent))
                            Text("Commands").tag(JobKind?.some(.command))
                        }.labelsHidden().pickerStyle(.segmented)
                    }
                }
                if item.meaning == .custom {
                    GridRow {
                        Text("Event key")
                        TextField("build", text: rule.custom)
                    }
                }
                GridRow {
                    Text("Timing").foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Picker("Timing", selection: rule.persistent) {
                            Text("Persistent").tag(true)
                            Text("Timeout").tag(false)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 192)
                        if !item.persistent {
                            Text("Duration").foregroundStyle(.secondary)
                            TextField("Duration in seconds", value: rule.completionDuration, format: .number)
                                .monospacedDigit().frame(width: 44).multilineTextAlignment(.trailing)
                            Stepper("Duration in seconds", value: rule.completionDuration, in: LightRule.completionRange)
                                .labelsHidden()
                            Text("s (1–600)").foregroundStyle(.secondary)
                        }
                    }
                }
                GridRow {
                    Text("Expiry").foregroundStyle(.secondary)
                    HStack {
                        Toggle("Expires on timeout", isOn: rule.expiresOnTimeout)
                            .help("Use the shared Expire after limit. If Duration is shorter it ends the light first.")
                        Text(item.expiresOnTimeout ? "Shared limit · " + controller.expiryLabel : "Shared limit off")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                GridRow {
                    Text("Mode").foregroundStyle(.secondary)
                    Picker("Mode", selection: rule.mode) {
                        ForEach(LightMode.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden()
                }
                if item.mode.animated {
                    GridRow {
                        Text("Frequency").foregroundStyle(.secondary)
                        HStack {
                            Slider(value: rule.hz, in: 0.1...2, step: 0.1)
                            Text(String(format: "%.1f Hz   ·   %.2f s", item.rate, 1 / item.rate))
                                .monospacedDigit().frame(width: 122)
                        }
                    }
                }
            }
            Text(timingHint(item)).font(.caption).foregroundStyle(.secondary)
            if item.mode.colored {
                Divider()
                RGBControls(color: rule.color)
            }
            Spacer(minLength: 0)
            if let i = index, item.meaning != .inactive, item.enabled,
               draft.rules.prefix(i).contains(where: { $0.enabled && $0.meaning == .active && $0.persistent && !$0.expiresOnTimeout }) {
                Text("Move this rule above Supercruise active to see it during a session.").font(.caption).foregroundStyle(.orange)
            } else if draft.rules.first(where: {
                $0.enabled && $0.meaning == item.meaning
                    && (item.meaning != .custom || $0.custom == item.custom)
                    && (item.meaning != .working || $0.workingKind == nil || $0.workingKind == item.workingKind)
            })?.id != item.id && item.enabled {
                Text("An earlier rule handles this event. Move this rule up to use it.").foregroundStyle(
                    .orange
                ).font(.caption)
            }
        }.padding(.horizontal, 22).padding(.vertical, 14)
    }

    private var receiverStatus: String {
        if draft.agentEvents != controller.prefs.agentEvents { return "Save to apply receiver changes" }
        if !draft.agentEvents { return "Receiver off" }
        if !controller.running { return "Start Supercruise to receive events" }
        if !controller.prefs.enabled { return "Turn on SidePulse to receive events" }
        return controller.listening ? "Listening" : "Receiver unavailable"
    }

    private var drivePanel: some View {
        HStack(spacing: 12) {
            Toggle("Hide SidePulse drive from Finder", isOn: Binding(
                get: { controller.hideDrive },
                set: { controller.setHideDrive($0) }
            ))
            .help("Saves immediately. Briefly remounts only the SidePulse drive, even with lighting off.")
            Spacer()
            if controller.checkingDrive {
                ProgressView().controlSize(.small)
                Text("Checking SidePulse…").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(controller.driveStatus.label).font(.caption).foregroundStyle(.secondary)
                if controller.driveStatus != .hidden && controller.driveStatus != .visible {
                    Button("Retry") { controller.checkDrive() }
                }
            }
        }.padding(.horizontal, 18).frame(height: 42)
    }

    private var agentPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Automatically detect local agent activity", isOn: $form.draft.detectLocal)
                    .help("Reads local Codex turn IDs, status and timing while Supercruise and lighting are on. Prompts and replies stay private.")
                Spacer()
                Text(draft.detectLocal != controller.prefs.detectLocal ? "Save to apply detection changes" :
                    draft.detectLocal ? controller.detectionStatus : "No hooks required · Uses local Codex metadata")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Toggle("Receive local job and custom events", isOn: $form.draft.agentEvents)
                        .help("Receives sc-run, manual and Work signals. Optional Codex hooks add permission alerts.")
                    Text(controller.testStatus ?? controller.lastHook.map { "Last hook · " + $0 }
                            ?? receiverStatus + "  ·  " + controller.hookState.rawValue)
                        .font(.caption).lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer()
                Button(controller.hookState == .installed ? "Review Setup…" : "Set Up Codex…") {
                    controller.setupHooks()
                }
                .help("Optional. Local hooks add permission alerts. Cloud-coordinated chats skip these commands.")
                Button("Test Job Events") { controller.testAgentEvents() }
                    .disabled(!controller.listening || !draft.agentEvents || controller.testing)
                    .help("Tests the sender and both card writes. To test detection, start a local Codex task.")
            }
        }
        .padding(.horizontal, 18).frame(height: 86)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshHookStatus()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("SidePulse lighting").font(.title3.bold())
                    Text(
                        (controller.stall ?? controller.status)
                            + (controller.displayed.isEmpty ? "" : "   ·   " + controller.displayed)
                    )
                    .lineLimit(1).foregroundStyle(.secondary).font(.caption)
                }
                Spacer()
                Toggle(isOn: Binding(
                    get: { controller.prefs.enabled },
                    set: { on in
                        controller.setEnabled(on)
                        draft.enabled = on
                    })
                ) {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("SidePulse default").fontWeight(.medium)
                        Text("Applies now and in future sessions")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .fixedSize()
                .help("This switch saves immediately, even if you click Cancel. It does not change sleep settings.")
            }.padding(.horizontal, 18).frame(height: 68)
            Divider()
            HStack(spacing: 0) {
                sidebar
                Divider()
                if let index {
                    let id = draft.rules[index].id
                    let fallback = draft.rules[index]
                    detail(
                        Binding(
                            get: { draft.rules.first { $0.id == id } ?? fallback },
                            set: { rule in
                                if let i = draft.rules.firstIndex(where: { $0.id == id }) {
                                    draft.rules[i] = rule
                                }
                            })
                    ).id(id)
                } else {
                    ContentUnavailableView(
                        "Add a lighting rule", systemImage: "plus.circle",
                        description: Text("Use + to choose an event and an effect.")
                    ).frame(maxWidth: .infinity)
                }
            }.frame(height: 490)
            Divider()
            drivePanel
            Divider()
            agentPanel
            Divider()
            HStack {
                Button {
                    form.confirmReset = true
                } label: {
                    Text("Restore presets")
                }
                .confirmationDialog(
                    "Replace all lighting rules with the original presets?", isPresented: $form.confirmReset
                ) {
                    Button("Replace rules", role: .destructive) {
                        draft.rules = LightRule.defaults
                        selected = draft.rules.first?.id
                    }
                }
                Spacer()
                Text("Shared timer").font(.caption).foregroundStyle(.secondary)
                JobExpiryPicker(controller: controller)
                Button("Job Activity…") { controller.showActivity() }
                Button("Cancel") { controller.dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    draft.enabled = controller.prefs.enabled
                    controller.save(draft)
                    controller.dismiss()
                }.keyboardShortcut(.defaultAction).disabled(
                    draft.rules.contains {
                        $0.meaning == .custom
                            && ($0.custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || $0.custom.count > 128)
                    })
            }.padding(.horizontal, 18).frame(height: 55)
        }.frame(width: 820).background(Color(nsColor: .windowBackgroundColor))
    }
}
