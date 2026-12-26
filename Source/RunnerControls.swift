import SwiftUI

struct RunnerControls: View {
    private let setup = RunnerSetup.current
    private final class Model: ObservableObject {
        @Published var state = RunnerSetup.State.unavailable
        @Published var help = false
        @Published var hasBlock = false
        @Published var result: String?
        @Published var failure: String?
        @Published var copied = false
    }
    @StateObject private var model = Model()

    private var installed: Bool { model.state == .installed || model.state == .update }

    private func perform(_ action: () throws -> Void, success: String) {
        do {
            try action()
            model.result = success
        } catch {
            model.result = nil
            model.failure = error.localizedDescription
        }
        model.state = setup.state
    }

    private var status: String {
        switch model.state {
        case .available: "Install for your account in ~/.local/bin. No administrator access needed."
        case .installed: "Installed in ~/.local/bin. Try sc-run sleep 20 in Terminal."
        case .update: "A newer version is available for ~/.local/bin/sc-run."
        case .conflict: "Check ~/.local/bin/sc-run and its folder permissions. No files changed."
        case .unavailable: "The bundled command is unavailable."
        }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Run a Terminal job").font(.headline)
            Text("Put sc-run before an executable or script. Each invocation counts as one job alongside your AI agents. Give it a short optional name.")
            VStack(alignment: .leading, spacing: 6) {
                Text("sc-run sleep 20")
                Text("sc-run --name \"CFD run\" ./Allrun")
            }
            .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Text("For lights, start Supercruise and enable Receive local job and custom events. Commands still run with Supercruise off.")
            Text("The command reports only a random ID, status and any name you supply. Use a non-sensitive name. No Codex hooks required.")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            Text("If Terminal says “command not found”").font(.headline)
            Text("Try ~/.local/bin/sc-run sleep 20. For standard zsh, you can add a guarded PATH entry to ~/.zshrc and open a new Terminal window.")
            if installed || model.hasBlock {
                Button(model.hasBlock ? "Remove zsh PATH entry" : "Add ~/.local/bin to zsh PATH") {
                    perform({ try setup.setPathBlock(!model.hasBlock) }, success: "Open a new Terminal window to apply the change.")
                    model.hasBlock = setup.hasPathBlock
                }.disabled(!model.hasBlock && model.state != .installed)
            }
            if let result = model.result { Text(result).font(.callout).foregroundStyle(.secondary) }
            HStack {
                if installed {
                    Button("Remove sc-run", role: .destructive) {
                        perform(setup.remove, success: "Removed ~/.local/bin/sc-run.")
                    }
                }
                Spacer()
                Button(model.copied ? "Copied" : "Copy test command") {
                    NSPasteboard.general.clearContents()
                    model.copied = NSPasteboard.general.setString("sc-run sleep 20", forType: .string)
                }.disabled(!installed)
                Button("Done") { model.help = false }
            }
        }
        .padding(18).frame(width: 420).fixedSize(horizontal: false, vertical: true)
        .onAppear { model.hasBlock = setup.hasPathBlock }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "terminal").foregroundStyle(.secondary)
            Text("sc-run").font(.system(.body, design: .monospaced).weight(.semibold))
            Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            if model.state == .available || model.state == .update {
                Button(model.state == .available ? "Install sc-run" : "Update sc-run") {
                    perform(setup.install, success: "Installed for this account. Your shell configuration is unchanged.")
                }
                .help("Copies the signed command to ~/.local/bin/sc-run. Does not change your shell settings.")
            }
            Button(installed ? "Manage sc-run…" : "How it works…") {
                model.copied = false
                model.result = nil
                model.help = true
            }.popover(isPresented: $model.help) { guide }
        }
        .onAppear { model.state = setup.state }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.state = setup.state
        }
        .alert("sc-run setup", isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })) {
            Button("OK") { model.failure = nil }
        } message: { Text(model.failure ?? "") }
    }
}
