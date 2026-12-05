import SwiftUI

/// Settings › API Keys: every saved server, each opening its own keys screen.
/// With a single server, its screen directly.
struct ApiKeysSettingsView: View {
    let store: ServerStore
    let selectedServerID: ServerProfile.ID?

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        if store.servers.count == 1, let only = store.servers.first {
            ServerKeysView(server: only, client: store.client(for: only))
        } else {
            ZStack {
                CodegBackground()
                if store.servers.isEmpty {
                    EmptyStateView(icon: "key.fill", title: "No Servers",
                                   message: "Add a codeg server first. Its keys are set here.")
                } else {
                    serverList
                }
            }
            .screenTitle("API Keys", compact: horizontalSizeClass == .compact)
        }
    }

    private var serverList: some View {
        ScrollView {
            EditorSection(
                title: "Servers",
                footer: "Each codeg server keeps its own keys. Pick the one to set them on."
            ) {
                ForEach(Array(store.servers.enumerated()), id: \.element.id) { index, server in
                    if index > 0 { SettingsRowDivider() }
                    NavigationLink {
                        ServerKeysView(server: server, client: store.client(for: server))
                    } label: {
                        ServerRowLabel(name: ServerKeysView.name(of: server), host: server.displayHost,
                                       current: server.id == selectedServerID)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Theme.Layout.screenHMargin)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollContentBackground(.hidden)
    }
}

private struct ServerRowLabel: View {
    let name: String
    let host: String
    let current: Bool

    var body: some View {
        HStack(spacing: SettingsRowMetrics.iconGap) {
            SettingsIconBadge(icon: "server.rack")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                    .foregroundStyle(Theme.textPrimary)
                Text(verbatim: host)
                    .font(.mono(11))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if current {
                Text("Current")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, SettingsRowMetrics.hInset)
        .padding(.vertical, SettingsRowMetrics.vInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// One server's keys: the dictation clean-up and translation providers, the
/// model providers, and the way to the agents' own keys. Every row says only
/// whether a key is set; a key is typed in a sheet, sent once to this server
/// and forgotten.
struct ServerKeysView: View {
    let serverName: String
    let host: String
    let client: CodegClient?

    @State private var model: ServerKeysModel
    @State private var editing: KeyTarget?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(server: ServerProfile, client: CodegClient?) {
        serverName = Self.name(of: server)
        host = server.displayHost
        self.client = client
        _model = State(initialValue: ServerKeysModel(transport: client))
    }

    /// The name a server is saved under, or its address.
    static func name(of server: ServerProfile) -> String {
        let name = server.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? server.displayHost : name
    }

    var body: some View {
        ZStack {
            CodegBackground()
            ScrollView {
                VStack(spacing: 22) {
                    serverHeader
                    dictationSection
                    modelProvidersSection
                    agentsSection
                }
                .padding(.horizontal, Theme.Layout.screenHMargin)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollContentBackground(.hidden)
            .refreshable { await model.load() }
        }
        .screenTitle("API Keys", compact: horizontalSizeClass == .compact)
        .task { await model.load() }
        .sheet(item: $editing) { target in
            KeyEntrySheet(target: target, serverName: serverName, model: model)
        }
        .overlay(alignment: .bottom) { noticeView }
        .animation(.snappy(duration: 0.25), value: model.notice)
    }

    // MARK: - Sections

    /// Which server these keys are on, first and plain to see.
    private var serverHeader: some View {
        GlassCard(cornerRadius: Theme.Radius.lg, padding: 14) {
            HStack(spacing: 12) {
                AccentIconTile(symbol: "server.rack", size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Keys on \(serverName)")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(verbatim: host)
                        .font(.mono(11))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("A key you set here is saved on this server, not on the iPhone.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var dictationSection: some View {
        EditorSection(
            title: "Dictation Clean-up and Translation",
            footer: "Used when you dictate with Clean up or Translate. Groq and Cerebras are the fastest; Google Cloud Translation only translates."
        ) {
            switch model.dictation {
            case .loading:
                loadingRow
            case .notAvailable:
                messageRow("This codeg server is too old to clean up dictation.")
            case .failed(let message):
                retryRow(message)
            case .loaded(let settings):
                if let keyError = settings.keyError {
                    messageRow("codeg couldn’t open its key store (\(keyError)). Keys may be there but can’t be read.",
                               tint: Theme.danger)
                    SettingsRowDivider()
                }
                providerPicker(settings)
                ForEach(settings.providers) { provider in
                    SettingsRowDivider()
                    keyRow(title: provider.label,
                           detail: provider.id == settings.provider ? String(localized: "In use") : nil,
                           hasKey: provider.hasKey,
                           optional: provider.id == ServerKeyRequests.customDictationProvider) {
                        editing = .dictation(id: provider.id, label: provider.label, hasKey: provider.hasKey)
                    }
                }
            }
        }
    }

    private func providerPicker(_ settings: DictationRefineSettings) -> some View {
        let choices = ServerKeyRequests.selectableDictationProviders(settings)
        let current = settings.providers.first { $0.id == settings.provider }?.label ?? settings.provider ?? ""
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Provider")
                    .foregroundStyle(Theme.textPrimary)
                Text(settings.isSetUp ? "Ready" : "Not set up yet: add the provider’s API key")
                    .font(.caption)
                    .foregroundStyle(settings.isSetUp ? Theme.textTertiary : Theme.danger)
            }
            Spacer(minLength: 12)
            Menu {
                ForEach(choices) { provider in
                    Button {
                        Task {
                            do { try await model.useDictationProvider(provider.id) }
                            catch { model.notice = error.localizedDescription }
                        }
                    } label: {
                        if provider.id == settings.provider {
                            Label(provider.label, systemImage: "checkmark")
                        } else {
                            Text(verbatim: provider.label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: current).font(.subheadline)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var modelProvidersSection: some View {
        EditorSection(
            title: "Model Providers",
            footer: "The endpoints agents use through Settings › Model Providers. A new key reaches running sessions when they restart."
        ) {
            switch model.modelProviders {
            case .loading:
                loadingRow
            case .notAvailable:
                messageRow("This codeg server has no model providers.")
            case .failed(let message):
                retryRow(message)
            case .loaded(let providers):
                if providers.isEmpty {
                    messageRow("No model providers on this server.")
                }
                ForEach(Array(providers.enumerated()), id: \.element.id) { index, provider in
                    if index > 0 { SettingsRowDivider() }
                    keyRow(title: provider.name, detail: provider.agentName, hasKey: provider.hasKey, optional: false) {
                        editing = .modelProvider(id: provider.id, name: provider.name, hasKey: provider.hasKey)
                    }
                }
            }
        }
    }

    /// The agents keep their keys in their own settings (each agent's API
    /// key or sign-in), on this server too.
    private var agentsSection: some View {
        EditorSection(
            title: "Agents",
            footer: "Each agent keeps its sign-in and API keys in its own settings on this server."
        ) {
            NavigationLink {
                AgentsSettingsView(client: client)
            } label: {
                SettingsGroupedRowLabel(icon: "cpu", title: "Agent Keys and Sign-in")
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Rows

    private func keyRow(title: String, detail: String?, hasKey: Bool, optional: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: SettingsRowMetrics.iconGap) {
                SettingsIconBadge(icon: "key.fill", tint: hasKey ? Theme.accent : Theme.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .foregroundStyle(Theme.textPrimary)
                    if let detail {
                        Text(verbatim: detail)
                            .font(.caption)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                Spacer(minLength: 8)
                KeyStateLabel(hasKey: hasKey, optional: optional)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, SettingsRowMetrics.hInset)
            .padding(.vertical, SettingsRowMetrics.vInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var loadingRow: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Asking \(serverName)…")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func messageRow(_ text: LocalizedStringKey, tint: Color = Theme.textSecondary) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func retryRow(_ message: String) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: message)
                .font(.subheadline)
                .foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Retry") { Task { await model.load() } }
                .tint(Theme.accent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var noticeView: some View {
        if let notice = model.notice {
            Text(verbatim: notice)
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .glassEffect(.regular.tint(Theme.accent.opacity(0.18)), in: Capsule())
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(3.5))
                    if !Task.isCancelled, model.notice == notice { model.notice = nil }
                }
        }
    }
}

/// "Key set" or "Not set", from the server's word only.
private struct KeyStateLabel: View {
    let hasKey: Bool
    /// A key the provider may do without (a custom endpoint).
    let optional: Bool

    var body: some View {
        Group {
            if hasKey {
                Label("Key set", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.accent)
            } else if optional {
                Text("Optional")
                    .foregroundStyle(Theme.textTertiary)
            } else {
                Text("Not set")
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .font(.caption.weight(.medium))
        .labelStyle(.titleAndIcon)
    }
}

/// Which key a sheet sets.
enum KeyTarget: Identifiable, Equatable {
    case dictation(id: String, label: String, hasKey: Bool)
    case modelProvider(id: Int, name: String, hasKey: Bool)

    var id: String {
        switch self {
        case .dictation(let id, _, _): "dictation-\(id)"
        case .modelProvider(let id, _, _): "provider-\(id)"
        }
    }

    var title: String {
        switch self {
        case .dictation(_, let label, _), .modelProvider(_, let label, _): label
        }
    }

    var hasKey: Bool {
        switch self {
        case .dictation(_, _, let hasKey), .modelProvider(_, _, let hasKey): hasKey
        }
    }

    /// Only a dictation provider's key can be removed, as on the desktop.
    var removable: Bool {
        if case .dictation = self { return hasKey }
        return false
    }
}

/// Type or paste one key: masked, with show and hide. Save sends it once to
/// the server named at the top; the text is dropped when the sheet closes.
/// Remove Key asks first. A failure keeps the sheet open with the reason.
private struct KeyEntrySheet: View {
    let target: KeyTarget
    let serverName: String
    let model: ServerKeysModel

    @State private var key = ""
    @State private var saving = false
    @State private var failure: String?
    @State private var confirmRemove = false
    @Environment(\.dismiss) private var dismiss

    private var canSave: Bool { !saving && ServerKeyRequests.cleaned(key) != nil }

    var body: some View {
        NavigationStack {
            ZStack {
                CodegBackground()
                ScrollView {
                    VStack(spacing: 18) {
                        EditorSection(title: "API Key", footer: footer) {
                            FieldRow(label: "On \(serverName)") {
                                SecretField(placeholder: target.hasKey ? String(localized: "New key")
                                                                       : String(localized: "Paste the API key"),
                                            text: $key)
                                    .disabled(saving)
                            }
                        }
                        if let failure {
                            Label {
                                Text(verbatim: failure)
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill")
                            }
                            .font(.footnote)
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if target.removable {
                            Button(role: .destructive) {
                                confirmRemove = true
                            } label: {
                                Label("Remove Key", systemImage: "trash")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(Theme.danger)
                            .disabled(saving)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(target.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .tint(Theme.textSecondary)
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Save") { save() }
                            .fontWeight(.semibold)
                            .tint(Theme.accent)
                            .disabled(!canSave)
                    }
                }
            }
            .confirmationDialog(
                "Remove the \(target.title) key from \(serverName)?",
                isPresented: $confirmRemove,
                titleVisibility: .visible
            ) {
                Button("Remove Key", role: .destructive) { remove() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Dictation clean-up with \(target.title) stops until a key is set again.")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(saving)
        .onDisappear { key = "" }
    }

    private var footer: LocalizedStringKey {
        target.hasKey
            ? "A key is set. Type a new one to replace it; the iPhone never shows or keeps it."
            : "No key is set yet. The key is sent to this server and not kept on the iPhone."
    }

    private func save() {
        guard canSave else { return }
        let typed = key
        run {
            switch target {
            case .dictation(let id, _, _):
                return try await model.saveDictationKey(provider: id, typed: typed)
            case .modelProvider(let id, _, _):
                return try await model.saveModelProviderKey(id: id, typed: typed)
            }
        }
    }

    private func remove() {
        guard case .dictation(let id, _, _) = target else { return }
        run {
            try await model.removeDictationKey(provider: id)
            return true
        }
    }

    /// Run a request, then close the sheet (dropping the key) or say why not.
    private func run(_ request: @escaping () async throws -> Bool) {
        saving = true
        failure = nil
        Task {
            do {
                let sent = try await request()
                saving = false
                if sent {
                    key = ""
                    dismiss()
                }
            } catch {
                saving = false
                failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
