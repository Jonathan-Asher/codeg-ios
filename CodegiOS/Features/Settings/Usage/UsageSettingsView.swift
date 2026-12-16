import SwiftUI

/// Settings › Usage & Subscriptions: every saved server, each opening its own
/// usage screen (each server has its own subscriptions and account pool).
/// With a single server, its screen directly.
struct UsageSettingsView: View {
    let store: ServerStore
    let selectedServerID: ServerProfile.ID?

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        if store.servers.count == 1, let only = store.servers.first {
            ServerUsageView(server: only, client: store.client(for: only))
        } else {
            ZStack {
                CodegBackground()
                if store.servers.isEmpty {
                    EmptyStateView(icon: "gauge.with.dots.needle.67percent", title: "No Servers",
                                   message: "Add a codeg server first. Its subscriptions and usage are shown here.")
                } else {
                    serverList
                }
            }
            .screenTitle("Usage & Subscriptions", compact: horizontalSizeClass == .compact)
        }
    }

    private var serverList: some View {
        ScrollView {
            EditorSection(
                title: "Servers",
                footer: "Each codeg server has its own subscriptions and account pool. Pick the one to see."
            ) {
                ForEach(Array(store.servers.enumerated()), id: \.element.id) { index, server in
                    if index > 0 { SettingsRowDivider() }
                    NavigationLink {
                        ServerUsageView(server: server, client: store.client(for: server))
                    } label: {
                        UsageServerRow(name: ServerKeysView.name(of: server), host: server.displayHost,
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

private struct UsageServerRow: View {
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

/// One server's subscriptions and usage, as codeg's desktop Usage page shows
/// them: the Claude account pool (or Claude Code's own reading), Codex with
/// its resets, Grok, Google Antigravity, Mistral and the agents that report
/// nothing. Pull to refresh asks past the server's caches; the readings are
/// read again every minute while the screen is open.
struct ServerUsageView: View {
    let serverName: String
    let host: String
    /// Load on appear and every minute after (off in screenshots).
    var autoload = true

    @State private var model: UsageModel
    @State private var sheet: UsageSheet?
    @State private var confirming: UsageConfirm?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.locale) private var locale

    init(server: ServerProfile, client: CodegClient?) {
        self.init(serverName: ServerKeysView.name(of: server), host: server.displayHost,
                  model: UsageModel(transport: client))
    }

    init(serverName: String, host: String, model: UsageModel, autoload: Bool = true) {
        self.serverName = serverName
        self.host = host
        self.autoload = autoload
        _model = State(initialValue: model)
    }

    private var actions: UsageActions {
        UsageActions(present: { sheet = $0 }, confirm: { confirming = $0 })
    }

    var body: some View {
        ZStack {
            CodegBackground()
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                screen(now: model.now)
            }
        }
        .screenTitle("Usage & Subscriptions", compact: horizontalSizeClass == .compact)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await model.load(force: true) }
                } label: {
                    if model.refreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(model.refreshing)
                .accessibilityLabel(Text("Refresh"))
            }
        }
        .task {
            guard autoload else { return }
            await model.load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if Task.isCancelled { break }
                await model.loadReport()
                await model.loadManage()
            }
        }
        .sheet(item: $sheet) { sheet in
            sheetView(sheet)
        }
        .alert(confirmTitle, isPresented: confirmShown, presenting: confirming) { item in
            confirmButtons(item)
        } message: { item in
            Text(verbatim: confirmMessage(item))
        }
        .overlay(alignment: .bottom) { noticeView }
        .animation(.snappy(duration: 0.25), value: model.notice)
    }

    // MARK: - Content

    private func screen(now: TimeInterval) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                if let error = model.reportError {
                    UsageNoteBox(tone: .error) {
                        Text("Couldn’t load usage: \(error)")
                        Button("Try Again") { Task { await model.load() } }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                            .tint(Theme.danger)
                    }
                }
                if model.loadingReport && model.report == nil {
                    loadingCard
                } else if model.report != nil {
                    cards(now: now)
                }
                privacyNote
            }
            .padding(.horizontal, Theme.Layout.screenHMargin)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .scrollContentBackground(.hidden)
        .refreshable { await model.load(force: true) }
    }

    @ViewBuilder
    private func cards(now: TimeInterval) -> some View {
        if let pool = model.pool, pool.agent == "claude_code" {
            PoolUsageCard(model: model, pool: pool, now: now, actions: actions)
        } else {
            ClaudeUsageCard(report: model.report, now: now)
        }
        CodexUsageCard(model: model, now: now, actions: actions)
        if PlanUsageLogic.showsGrok(model.grokSnapshot, model.providers?.grok) {
            GrokUsageCard(snapshot: model.grokSnapshot, read: model.providers?.grok, now: now)
        }
        if PlanUsageLogic.showsAntigravity(model.providers), let read = model.providers?.antigravity {
            AntigravityUsageCard(read: read, now: now)
        }
        if PlanUsageLogic.showsMistral(model.providers), let read = model.providers?.mistral {
            MistralUsageCard(read: read, now: now, actions: actions)
        }
        if model.loadingProviders && model.providers == nil {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Asking Grok, Google Antigravity and Mistral…")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        } else if let error = model.providersError, model.providers == nil {
            UsageNoteBox(tone: .warning) { Text("Couldn’t ask the other providers: \(error)") }
        }
        if let rows = model.providers?.unreported, !rows.isEmpty {
            OtherSubscriptionsCard(rows: rows, now: now)
        }
    }

    /// Which server this is, first and plain to see.
    private var header: some View {
        GlassCard(cornerRadius: Theme.Radius.lg, padding: 14) {
            HStack(spacing: 12) {
                AccentIconTile(symbol: "gauge.with.dots.needle.67percent", size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Usage on \(serverName)")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(verbatim: host)
                        .font(.mono(11))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("How much of your Claude Code, Codex, Grok and Google Antigravity plan limits is used, and how much of Mistral’s monthly credits Pi has spent.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var loadingCard: some View {
        GlassCard(cornerRadius: Theme.Radius.lg, padding: 16) {
            HStack(spacing: 10) {
                ProgressView()
                Text("Asking \(serverName)…")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
            }
        }
    }

    private var privacyNote: some View {
        var parts = [String(localized: "Readings come from the agents themselves: Claude Code reports its limits during a turn in codeg, and Codex records them in its session logs. codeg never signs in to either provider or reads your credentials.")]
        if let grok = model.providers?.grok, grok.state != "not_installed" {
            parts.append(String(localized: "Grok is asked through its own billing method: codeg starts Grok for a moment, and Grok signs in with its own login."))
        }
        if PlanUsageLogic.showsAntigravity(model.providers) {
            parts.append(String(localized: "Google Antigravity is asked through its own CLI’s usage command (agy usage), at most every 10 minutes: it starts no conversation and spends no quota, and the CLI signs in with its own login."))
        }
        if PlanUsageLogic.showsMistral(model.providers) {
            parts.append(String(localized: "Mistral’s numbers are codeg’s estimate from Pi’s session logs: codeg doesn’t call Mistral or read your key."))
        }
        if model.report?.pool != nil {
            parts.append(String(localized: "Account-pool numbers come from maxpool’s local status endpoint; codeg reads only the proxy’s address and key from its config, never the accounts’ sign-ins."))
        }
        return Label {
            Text(verbatim: parts.joined(separator: " "))
        } icon: {
            Image(systemName: "checkmark.shield")
        }
        .font(.caption2)
        .foregroundStyle(Theme.textTertiary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    // MARK: - Sheets

    @ViewBuilder
    private func sheetView(_ sheet: UsageSheet) -> some View {
        switch sheet {
        case .reserve(let account):
            PoolReserveSheet(account: account, model: model)
        case .rename(let name):
            PoolRenameSheet(name: name, model: model)
        case .signIn(let mode):
            if let transport = model.transport {
                PoolSignInSheet(flow: PoolSignInFlow(mode: mode, transport: transport)) { name in
                    Task { await model.signedIn(reconnected: name) }
                }
            }
        case .reorder(let names):
            PoolReorderSheet(names: names, model: model)
        case .mistral(let read):
            MistralPlanSettingsSheet(read: read, model: model)
        }
    }

    // MARK: - Confirmations

    private var confirmShown: Binding<Bool> {
        Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } })
    }

    private var confirmTitle: Text {
        switch confirming {
        case .remove(let name)?: Text("Remove \(name) from the pool?")
        default: Text("Use a reset?")
        }
    }

    @ViewBuilder
    private func confirmButtons(_ item: UsageConfirm) -> some View {
        switch item {
        case .poolReset(let account, let grant, let renewsSoon):
            Button("Cancel", role: .cancel) {}
            Button(renewsSoon ? String(localized: "Use Reset Anyway") : String(localized: "Use Reset")) {
                Task { await model.redeem(account.name, grant: grant, force: renewsSoon) }
            }
        case .codexReset(let group, _):
            Button("Cancel", role: .cancel) {}
            Button(String(localized: "Use Reset")) {
                Task { await model.useCodexReset(group) }
            }
        case .remove(let name):
            Button("Cancel", role: .cancel) {}
            Button(String(localized: "Remove"), role: .destructive) {
                Task { await model.remove(name) }
            }
        }
    }

    private func confirmMessage(_ item: UsageConfirm) -> String {
        switch item {
        case .poolReset(let account, let grant, let renewsSoon):
            return PoolText.confirmMessage(account: account, grant: grant, renewsSoon: renewsSoon,
                                           pool: model.pool, now: model.now, locale: locale)
        case .codexReset(let group, let available):
            let first = available <= 1 ? String(localized: "Use your only reset?")
                : String(localized: "Use 1 of \(String(available)) resets?")
            var text = first + " " + String(localized: "This refills \(CodexResetsSection.refills(group.kind)) now. It can’t be undone.")
            if let label = group.label, !label.isEmpty { text += "\n\n" + label }
            return text
        case .remove:
            return String(localized: "The pool stops using this account, and its sign-in is deleted from maxpool’s config. You can add it again later.")
        }
    }

    // MARK: - Notice

    @ViewBuilder
    private var noticeView: some View {
        if let notice = model.notice {
            VStack(spacing: 2) {
                Text(verbatim: notice.text)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(notice.tone == .error ? Theme.danger : Theme.textPrimary)
                if let detail = notice.detail {
                    Text(verbatim: detail)
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .glassEffect(.regular.tint(tint(notice.tone).opacity(0.18)),
                         in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            .padding(.horizontal, 24)
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .onTapGesture { model.notice = nil }
            .task(id: notice.id) {
                try? await Task.sleep(for: .seconds(notice.tone == .error ? 6 : 4))
                if !Task.isCancelled, model.notice?.id == notice.id { model.notice = nil }
            }
        }
    }

    private func tint(_ tone: UsageNotice.Tone) -> Color {
        switch tone {
        case .success: DiffPalette.addText
        case .info: Theme.accent
        case .warning: Theme.warning
        case .error: Theme.danger
        }
    }
}
