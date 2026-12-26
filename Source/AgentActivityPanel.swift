import SwiftUI

struct JobExpiryPicker: View {
    @ObservedObject var controller: LightController
    var body: some View {
        Picker("Expire after", selection: Binding(get: { controller.timeoutMinutes }, set: controller.setTimeout)) {
            ForEach(LightController.timeoutChoices, id: \.self) { minutes in
                Text(LightController.expiryLabel(minutes)).tag(minutes)
            }
        }.fixedSize().help("Saves immediately in both windows. Only rules with Expires on timeout use this limit. Supercruise stays on.")
    }
}

struct JobActivityPanel: View {
    @ObservedObject var controller: LightController
    private final class WorkHelpState: ObservableObject {
        @Published var presented = false
        @Published var copied = false
    }
    @StateObject private var helpState = WorkHelpState()

    private static let workInstructions = """
        For this chat only, when working on my Mac without automatic detection or hooks, send Supercruise light signals. At the start of each task with local tools, run
        "/Applications/Supercruise.app/Contents/MacOS/Supercruise" --work-event working
        Use the same command with done just before finishing, or error if the task fails. Use waiting when pausing for my input and working when resuming. Skip signals if the command or CODEX_THREAD_ID is unavailable. Do not request extra permissions for lights.
        """

    private var workHelp: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ChatGPT Work Mode").font(.headline)
            Text("Chats in one project may run differently. A matching command hook indicates local coordination. Local detection confirms a record on this Mac. A cloud-coordinated chat can use your Mac without sending either signal. Silence alone is inconclusive.")
            Text("If a chat produces no events, enable the local event receiver and paste these instructions into that chat only. Explicit signals can duplicate automatically detected activity.")
            Text(Self.workInstructions)
                .font(.callout).textSelection(.enabled).padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Text("These optional signals appear as Work signal. A chat needs local tools and a thread ID. Unexpected stops and permission prompts can go unreported. Use Clear Job Status if a light gets stuck.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Link("Hook support", destination: URL(string: "https://learn.chatgpt.com/docs/hooks#hooks-with-cloud-orchestration")!)
                Spacer()
                Button(helpState.copied ? "Copied" : "Copy Instructions") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    helpState.copied = pasteboard.setString(Self.workInstructions, forType: .string)
                }
                Button("Done") { helpState.presented = false }
            }
        }
        .padding(18).frame(width: 460).fixedSize(horizontal: false, vertical: true)
    }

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
            counter(events.agentCount, "AI agents", .primary)
            counter(events.commandCount, "Commands", .primary)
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
        let widths: [CGFloat] = [90, 76, 76, 105, 126, 133]
        return HStack(spacing: 10) {
            ForEach(0..<7, id: \.self) { index in
                Text(values[index])
                    .font(!header && (index == 1 || index == 2) ? .system(.callout, design: .monospaced) :
                            header ? .caption.weight(.semibold) : .callout)
                    .foregroundStyle(header ? Color.secondary :
                        (values[index] == "Missing" || (highlight && index == 6)) ? Color.orange : Color.primary)
                    .lineLimit(1)
                    .frame(width: index < 6 ? widths[index] : nil, alignment: .leading)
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
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 35, height: 35)
                Text("Job Activity").font(.title2.bold())
                Spacer()
                Button("Work Mode…") {
                    helpState.copied = false
                    helpState.presented = true
                }
                .popover(isPresented: $helpState.presented) { workHelp }
                Text(controller.detectionStatus).font(.callout).foregroundStyle(.secondary)
                Divider().frame(height: 16)
                Circle().fill(controller.listening ? Color.green : Color.secondary).frame(width: 8, height: 8)
                Text(connection).font(.callout)
            }
            summary(events)
            RunnerControls()
            HStack {
                Text("Active jobs").font(.headline)
                Spacer()
                JobExpiryPicker(controller: controller)
                Button("Clear Job Status") { controller.clearAgents() }
                    .disabled(!controller.listening && !controller.detecting)
            }
            table(["Updated", "ID", "Turn", "Source", "Job name", "Last event", "Status"], empty: active.isEmpty,
                  hint: controller.listening || controller.detecting ? "No active jobs. Start a local agent task or run sc-run sleep 20 in Terminal." :
                      "Start Supercruise, then enable SidePulse and detection or event reception.") {
                ForEach(active) { agent in
                    columns([age(agent.last.time), agent.id.sessionLabel, agent.id.turnLabel,
                             agent.last.source.rawValue, agent.last.jobName ?? "—", agent.last.event, agent.state == .waiting ? "Awaiting input" : "Working"],
                            highlight: agent.state == .waiting)
                    Divider()
                }
            }.frame(height: min(184, 90 + CGFloat(max(0, active.count - 2)) * 28))
            if missing {
                Label("Session ID missing. Distinct turns still count separately. Events missing both IDs share one entry.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
            } else {
                Text(shared ? "Multiple turns share a session. Each distinct turn counts separately." :
                    "Each sc-run command counts once. Matching agent session and turn IDs count as one job.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("Recent events").font(.headline)
                Text("\(events.history.count) of 100").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Clear History") { controller.clearHistory() }.disabled(events.history.isEmpty)
            }
            table(["Received", "ID", "Turn", "Source", "Job name", "Event", "Result"], empty: events.history.isEmpty,
                  hint: "No events received yet. For missing ChatGPT events, see Work Mode… above.") {
                ForEach(events.history) { row in
                    columns([row.stamp.formatted(date: .omitted, time: .standard), row.agent?.sessionLabel ?? "—",
                             row.agent?.turnLabel ?? "—", row.source.rawValue, row.jobName ?? "—", row.event, row.note],
                            highlight: row.note == "Waiting" || row.note == "Ambiguous ID")
                    Divider()
                }
            }.frame(minHeight: 108)
            Text("Only local status metadata and optional job names appear here. History stays in memory.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in detail(controller.events) }
            .padding(18).frame(minWidth: 870, minHeight: 632)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
