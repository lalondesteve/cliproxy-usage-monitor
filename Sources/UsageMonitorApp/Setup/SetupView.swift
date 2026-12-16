import SwiftUI
import UsageCore

/// The Settings form. Logic lives in `SetupModel`, `SetupForm` and `SettingsSaver`.
struct SetupView: View {
    @Bindable var model: SetupModel
    @State private var confirmingTest = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Menubar") {
                    Picker("Style", selection: Binding(
                        get: { model.form.menubarStyle },
                        set: { model.setMenubarStyle($0) }
                    )) {
                        Text("Normal").tag(MenubarStyle.normal)
                        Text("Compact").tag(MenubarStyle.compact)
                    }
                    .pickerStyle(.segmented)
                    .help("Normal shows each provider's logo and %. Compact shows one icon that expands on click. Applies at once.")
                }
                cliproxySection
                Section("Freshness") {
                    TextField("Stale after (minutes)", text: $model.form.staleMinutes)
                        .help("Readings older than this are marked stale in the dropdown.")
                }
                aliasSection
            }
            .formStyle(.grouped)
            .disabled(model.isBusy)
            Divider()
            footer.padding(12)
        }
        .frame(minWidth: 480, minHeight: 560)
        .alert("Test the key again?", isPresented: $confirmingTest) {
            Button("Test") { Task { await model.test() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.retryWarning(model.cliproxyRejections))
        }
    }

    private var cliproxySection: some View {
        Section {
            TextField("URL", text: $model.form.cliproxyURL, prompt: Text(verbatim: "http://cliproxy:8317"))
                .help("Base URL or /management.html URL.")
            SecureField("Management key", text: $model.form.cliproxyKey.value)
            unreadableNote(model.form.cliproxyKey.baseline)
            testRow
        } header: {
            Text("cliproxy (Claude and Codex)")
        }
    }

    private var aliasSection: some View {
        Section {
            ForEach($model.form.aliases) { $row in
                HStack {
                    TextField("Credential file", text: $row.fileKey, prompt: Text(verbatim: "claude-x@example.com.json"))
                        .labelsHidden()
                        .help("Duplicate credential filename from cliproxy, e.g. claude-you@example.com.json.")
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField("Target account", text: $row.identity, prompt: Text(verbatim: "1a2b3c4d or id:email"))
                        .labelsHidden()
                        .help("Target account's 8-char filename hash (e.g. 1a2b3c4d) or Codex workspace ID. Append :email if the two files have different emails.")
                    Button {
                        model.form.aliases.removeAll { $0.id == row.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove this alias")
                }
            }
            Button("Add alias") { model.form.aliases.append(AliasRow()) }
                .help(Self.aliasHelp)
        } header: {
            Text("Account aliases (optional)").help(Self.aliasHelp)
        }
    }

    static func retryWarning(_ rejections: Int) -> String {
        let times = rejections == 1 ? "once" : "\(rejections) times"
        return "A Test was refused \(times) since the last successful one. 5 wrong keys ban this Mac's IP for 30 minutes."
    }

    private static let aliasHelp = "Rarely needed. Merge two credential files for the same login so they count as one account."

    @ViewBuilder
    private func unreadableNote(_ baseline: SecretBaseline) -> some View {
        if case .unreadable(let reason) = baseline {
            Text("Couldn't read from Keychain (\(reason)). Leave blank to keep the saved value, or enter a new one.")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    private var testRow: some View {
        let state = model.testState
        return HStack(alignment: .firstTextBaseline) {
            Button("Test") {
                if model.confirmsTest {
                    confirmingTest = true
                } else {
                    Task { await model.test() }
                }
            }
            .disabled(state == .running)
            .help("Sends one request. Five wrong keys ban this Mac's IP for 30 minutes.")
            switch state {
            case .idle:
                EmptyView()
            case .running:
                ProgressView().controlSize(.small)
            case .succeeded(let text):
                Label(text, systemImage: "checkmark.circle").foregroundStyle(.green)
            case .failed(let text):
                Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .textSelection(.enabled)
    }

    private var footer: some View {
        HStack {
            switch model.saveState {
            case .idle: EmptyView()
            case .saving: ProgressView().controlSize(.small)
            case .saved: Text("Saved.").foregroundStyle(.secondary)
            case .failed(let text): Text(text).foregroundStyle(.red)
            }
            if model.phase == .loading {
                Text("Reading Keychain…").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Save") { Task { await model.save() } }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isBusy)
        }
    }
}
