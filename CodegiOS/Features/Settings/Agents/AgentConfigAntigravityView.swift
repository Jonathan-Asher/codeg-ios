import SwiftUI

/// Google Antigravity settings (ported from the desktop's
/// `AntigravityConfigPanel`).
///
/// Like Cursor it isn't self-contained: it edits the shared ``AgentDraft`` and
/// the host "Save" persists it — through `acp_update_agent_env` alone, as the
/// desktop panel's own Save does. The phone covers what that Save writes: the
/// authentication method and its credentials, the permission mode, the terminal
/// sandbox and telemetry. A bound model provider shows read-only and is kept
/// exactly as stored (choosing one, with its reasoning levels, stays on the
/// desktop), and so do the browser-free sign-in and sign-out, which run the CLI.
struct AntigravityConfigSection: View {
    @Binding var draft: AgentDraft
    let agent: AcpAgentInfo
    let client: CodegClient?

    /// Provider names by id, for the bound one: Antigravity binds any provider
    /// serving a format it talks, in the newer provider shape.
    @State private var providerNames: [Int: String] = [:]

    private var divider: some View { Divider().overlay(Theme.hairline) }
    private var bound: Bool { draft.modelProviderId != nil }
    private var method: AntigravityConfig.AuthMethod { draft.antigravityMethod }

    private func bind(_ kp: WritableKeyPath<AgentDraft, String>) -> Binding<String> {
        Binding(get: { draft[keyPath: kp] }, set: { draft[keyPath: kp] = $0; draft.reapply(.antigravity) })
    }

    private func bindBool(_ kp: WritableKeyPath<AgentDraft, Bool>) -> Binding<Bool> {
        Binding(get: { draft[keyPath: kp] }, set: { draft[keyPath: kp] = $0; draft.reapply(.antigravity) })
    }

    var body: some View {
        VStack(spacing: 16) {
            sourceCard
            permissionsCard
            telemetryCard
        }
        // Bake what the panel shows into `envText` up front, so a Save that
        // touched nothing writes the same keys the desktop's Save does.
        .onAppear { draft.reapply(.antigravity) }
        .task(id: draft.modelProviderId) {
            guard bound, let client else { return }
            if let names = try? await client.modelProviderNames() { providerNames = names }
        }
    }

    // MARK: Authentication / model source

    private var sourceCard: some View {
        EditorSection(title: "Antigravity Configuration",
                      footer: "The Antigravity CLI manages its sign-in; this only decides how it authenticates. Model and session mode are picked per session in the composer.") {
            if bound {
                boundProvider
            } else {
                FieldRow(label: "Authentication Method") {
                    SelectField(selection: Binding(get: { draft.antigravityMethod },
                                                   set: { draft.antigravityMethod = $0; draft.reapply(.antigravity) }),
                                options: AntigravityConfig.AuthMethod.allCases.map {
                                    SelectOption(value: $0, label: Self.methodName($0))
                                })
                }
                caption(Self.methodHint(method))
                credentialFields
                if let reason = AntigravityConfig.incompleteReason(draft.antigravityValues) {
                    caption(Self.incompleteText(reason), tone: Theme.warning)
                }
                if method.usesBrowserSignIn {
                    caption("Signing in without a browser, and signing out, run the Antigravity CLI: do them from the desktop app.")
                }
            }
        }
    }

    @ViewBuilder private var credentialFields: some View {
        switch method {
        case .geminiApiKey:
            divider
            FieldRow(label: "Gemini API Key") { SecretField(placeholder: "AIza…", text: bind(\.geminiApiKey)) }
        case .agentPlatform:
            divider
            FieldRow(label: "Google API Key") { SecretField(placeholder: "AIza…", text: bind(\.googleApiKey)) }
            caption("Optional. If set, the project and location are ignored; empty uses Application Default Credentials.")
            if draft.googleApiKey.trimmingCharacters(in: .whitespaces).isEmpty { projectFields }
        case .oauthBusiness:
            projectFields
        case .oauthPersonal:
            EmptyView()
        }
    }

    @ViewBuilder private var projectFields: some View {
        divider
        FieldRow(label: "GCP Project") { TextField("my-project", text: bind(\.googleCloudProject)).agentField() }
        divider
        FieldRow(label: "GCP Location") { TextField("global", text: bind(\.googleCloudLocation)).agentField() }
    }

    /// The bound provider, read-only: the binding (provider, format, reasoning
    /// levels) is saved back exactly as it is.
    @ViewBuilder private var boundProvider: some View {
        let id = draft.modelProviderId ?? 0
        FieldRow(label: "Model Source") {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: providerNames[id] ?? String(localized: "Model provider \(String(id))"))
                    .foregroundStyle(Theme.textPrimary)
                if let format = AntigravityConfig.protocolLabel(agent.modelProviderProtocol) {
                    Text(verbatim: format)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        caption("Sessions send the model list and every turn to this provider’s endpoint. The Google sign-in settings are kept and apply again when you switch back. Change the model source in the desktop app.")
    }

    // MARK: Permissions

    private var permissionsCard: some View {
        EditorSection(title: "Permissions", footer: "Takes effect for new sessions.") {
            FieldRow(label: "Permission Mode") {
                SelectField(selection: bindBool(\.antigravityTurbo), options: [
                    SelectOption(value: false, label: "Follow session mode (default)"),
                    SelectOption(value: true, label: "Turbo (--dangerously-skip-permissions)"),
                ])
            }
            caption(draft.antigravityTurbo
                    ? "Launches `agy acp --dangerously-skip-permissions`: every tool permission request is approved without asking (explicit deny rules and the system denylist still apply). Sub-agents a chat started before still ask; codeg allows those for you."
                    : "Launches `agy acp` normally, so the composer’s mode selector and your permission rules decide tool approvals.")
            divider
            toggleRow("Terminal Sandbox",
                      "Launches `agy acp --sandbox`: the agent’s terminal commands run under the CLI’s sandbox restrictions.",
                      \.antigravitySandbox)
        }
    }

    private var telemetryCard: some View {
        EditorSection(title: "Telemetry") {
            toggleRow("Disable Telemetry",
                      "Launches `agy acp --disable-telemetry`, so the CLI sends no usage telemetry. Takes effect for new sessions.",
                      \.antigravityDisableTelemetry)
        }
    }

    // MARK: Words

    static func methodName(_ method: AntigravityConfig.AuthMethod) -> String {
        switch method {
        case .oauthPersonal: return "Sign in with Google"
        case .oauthBusiness: return "Gemini Enterprise"
        case .geminiApiKey: return "Gemini API Key"
        case .agentPlatform: return "Gemini Enterprise Agent Platform"
        }
    }

    static func methodHint(_ method: AntigravityConfig.AuthMethod) -> LocalizedStringKey {
        switch method {
        case .oauthPersonal:
            return "Your Google account, on any Antigravity plan including the free tier. The Antigravity CLI caches the sign-in and reuses it for `agy acp`."
        case .oauthBusiness:
            return "Your Gemini Enterprise account. Needs a GCP project and location. The Antigravity CLI signs in when a session starts, in a browser on the machine codeg runs on."
        case .geminiApiKey:
            return "A key for the Gemini Developer API, passed to the agent as `GEMINI_API_KEY`."
        case .agentPlatform:
            return "Use an API key, or a project and location with Application Default Credentials (`gcloud auth application-default login` on the machine codeg runs on)."
        }
    }

    static func incompleteText(_ reason: AntigravityConfig.Incomplete) -> LocalizedStringKey {
        switch reason {
        case .missingGeminiApiKey:
            return "Enter a Gemini API key, or pick another authentication method: sessions won’t start without it."
        case .missingAgentPlatformConfig:
            return "Enter an API key, or both a project and a location: sessions won’t start without one of the two."
        case .missingEnterpriseConfig:
            return "Gemini Enterprise needs both a project and a location."
        }
    }

    // MARK: Chrome

    private func toggleRow(_ title: LocalizedStringKey, _ hint: LocalizedStringKey,
                           _ kp: WritableKeyPath<AgentDraft, Bool>) -> some View {
        Toggle(isOn: bindBool(kp)) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .foregroundStyle(Theme.textPrimary)
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Theme.accent)
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    private func caption(_ text: LocalizedStringKey, tone: Color = Theme.textTertiary) -> some View {
        Text(text)
            .font(.caption).foregroundStyle(tone)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.bottom, 12)
    }
}
