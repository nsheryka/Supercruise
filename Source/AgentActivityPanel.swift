import SwiftUI

struct AgentActivityPanel: View {
    @ObservedObject var controller: LightController

    private var connection: String {
        if !controller.running { return "Supercruise inactive" }
        if !controller.prefs.enabled { return "SidePulse off" }
        if !controller.prefs.agentEvents { return "Receiver off" }
        return controller.listening ? "Listening" : "Receiver unavailable"
    }

    private func age(_ time: TimeInterval) -> String {
        let elapsed = max(0, Int(controller.now - time))
        if elapsed < 60 { return "\(elapsed)s ago" }
        if elapsed < 3600 { return "\(elapsed / 60)m \(elapsed % 60)s ago" }
        return "\(elapsed / 3600)h \(elapsed / 60 % 60)m ago"
    }

    private func summary(_ events: LightEvents) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Circle().fill(controller.chosenRule?.color.swatch ?? Color.secondary)
                        .frame(width: 13, height: 13)
                    Text(controller.chosenRule?.title ?? "Off").font(.title3.bold())
                    if let rule = controller.chosenRule {
                        Text(rule.mode.title).foregroundStyle(.secondary)
                    }
                }
                Text(controller.selectionReason).font(.callout).lineLimit(2)
                if let stall = controller.stall {
                    Label(stall, systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange)
                } else {
                    Text(controller.status + "   ·   " + controller.cardResult)
                        .foregroundStyle(.secondary).font(.caption).lineLimit(1)
                }
            }
            Spacer()
            counter(events.agents.count, "Active", .primary)
            counter(events.waiting, "Waiting", events.waiting > 0 ? .orange : .secondary)
        }.padding(14).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private func counter(_ count: Int, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(String(count)).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(width: 60)
    }

    private func columns(_ values: [String], header: Bool = false, highlight: Bool = false) -> some View {
        let widths: [CGFloat] = [102, 90, 90, 112, 158]
        return HStack(spacing: 10) {
            ForEach(0..<6, id: \.self) { index in
                Text(values[index])
                    .font(!header && (index == 1 || index == 2) ? .system(.callout, design: .monospaced) :
                            header ? .caption.weight(.semibold) : .callout)
                    .foregroundStyle(header ? Color.secondary :
                        (values[index] == "Missing" || (highlight && index == 5)) ? Color.orange : Color.primary)
                    .lineLimit(1)
                    .frame(width: index < 5 ? widths[index] : nil, alignment: .leading)
                    .help(values[index])
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 10).frame(height: header ? 24 : 28)
    }

    private func table<Rows: View>(_ labels: [String], empty: Bool, hint: String,
                                  @ViewBuilder rows: () -> Rows) -> some View {
        VStack(spacing: 0) {
            columns(labels, header: true).background(.quaternary.opacity(0.5))
            Divider()
            if empty {
                Text(hint).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) { rows() }
                }
            }
        }.background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
    }

    private func detail(_ events: LightEvents) -> some View {
        let active = events.active
        let missing = active.contains { $0.id.session == nil }
        let shared = Dictionary(grouping: active.compactMap { $0.id.session }, by: { $0 }).values.contains { $0.count > 1 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Agent Activity", systemImage: "waveform.path.ecg").font(.title2.bold())
                Spacer()
                Circle().fill(controller.listening ? Color.green : Color.secondary).frame(width: 8, height: 8)
                Text(connection).font(.callout)
            }
            summary(events)
            HStack {
                Text("Active agents").font(.headline)
                Spacer()
                Picker("Expire after", selection: Binding(get: { controller.timeoutMinutes },
                                                          set: { controller.setTimeout($0) })) {
                    ForEach(LightController.timeoutChoices, id: \.self) { minutes in
                        Text(minutes < 60 ? "\(minutes) min" : "\(minutes / 60) hr").tag(minutes)
                    }
                }.fixedSize().help("Saved immediately. Agents expire after this long without events.")
                Button("Clear Agent Status") { controller.clearAgents() }
                    .disabled(!controller.listening)
            }
            table(["Updated", "Session", "Turn", "Source", "Last event", "Status"], empty: active.isEmpty,
                  hint: controller.listening ? "No active agents. Send a prompt in each window and compare the IDs below." :
                      "Start Supercruise and enable SidePulse and local events in SidePulse Lighting.") {
                ForEach(active) { agent in
                    columns([age(agent.last.time), agent.id.sessionLabel, agent.id.turnLabel,
                             agent.last.source.rawValue, agent.last.event, agent.state == .waiting ? "Awaiting input" : "Working"],
                            highlight: agent.state == .waiting)
                    Divider()
                }
            }.frame(height: min(184, 90 + CGFloat(max(0, active.count - 2)) * 28))
            if missing {
                Label("Session ID missing. Distinct turns still count separately. Events missing both IDs share one entry.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
            } else {
                Text(shared ? "Multiple turns share a session. Each distinct turn counts separately." :
                    "Compare session and turn IDs across windows. Identical pairs count as one agent.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("Recent events").font(.headline)
                Text("\(events.history.count) of 100").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Clear History") { controller.clearHistory() }.disabled(events.history.isEmpty)
            }
            table(["Received", "Session", "Turn", "Source", "Event", "Result"], empty: events.history.isEmpty,
                  hint: "No events received yet. The local sender test appears here as a self-test.") {
                ForEach(events.history) { row in
                    columns([row.stamp.formatted(date: .omitted, time: .standard), row.agent?.sessionLabel ?? "—",
                             row.agent?.turnLabel ?? "—", row.source.rawValue, row.event, row.note],
                            highlight: row.note == "Waiting" || row.note == "Ambiguous ID")
                    Divider()
                }
            }.frame(minHeight: 108)
            Text("History stays in memory. IDs are shortened hashes. A local hook may not identify its app or window.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in detail(controller.events) }
            .padding(18).frame(minWidth: 820, minHeight: 605)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
