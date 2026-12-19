import SwiftUI

/// Mistral Vibe's version and sign-in, read-only (desktop: the Version Status
/// card and the "Mistral sign-in" check). Vibe installs with uv and signs in
/// with `vibe --setup` on the machine codeg runs on; the phone only shows them.
/// The sign-in comes from the agent's preflight (`acp_preflight`), which asks
/// `vibe-acp`'s own `_auth/status` (no session, nothing billed).
struct MistralVibeStatusSection: View {
    /// The preflight row with the sign-in state.
    static let signInCheckID = "vibe_sign_in"

    let agent: AcpAgentInfo
    let preflight: PreflightResult?
    let loading: Bool

    private var signInCheck: PreflightCheck? {
        preflight?.checks.first { $0.checkId == Self.signInCheckID }
    }

    var body: some View {
        EditorSection(title: "Status",
                      footer: "Install, upgrade and sign in on the machine codeg runs on; the phone shows where they stand.") {
            HStack(alignment: .top, spacing: 32) {
                stat("Installed", agent.installedVersion ?? String(localized: "Not installed"))
                if let minimum = agent.minimumVersion, !minimum.isEmpty {
                    stat("Minimum", minimum)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            Divider().overlay(Theme.hairline)
            signInRow
        }
    }

    private var signInRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if loading && signInCheck == nil {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                } else {
                    let glyph = Self.glyph(signInCheck)
                    Image(systemName: glyph.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(glyph.color)
                }
            }
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text("Mistral sign-in")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    /// The server's own words for the sign-in, or why there are none.
    private var detail: String {
        if let check = signInCheck, !check.message.isEmpty { return check.message }
        if loading { return String(localized: "Checking…") }
        return String(localized: "Not reported: codeg asks Vibe once a supported version is installed.")
    }

    static func glyph(_ check: PreflightCheck?) -> (symbol: String, color: Color) {
        guard let check else { return ("questionmark.circle", Theme.textTertiary) }
        if check.isOK { return ("checkmark.circle.fill", Theme.accent) }
        if check.isWarning { return ("exclamationmark.triangle.fill", Theme.warning) }
        return ("xmark.circle.fill", Theme.danger)
    }

    private func stat(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).textCase(.uppercase)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.textTertiary)
                .tracking(0.5)
            Text(verbatim: value)
                .font(.callout.weight(.semibold))
                .monospaced()
                .foregroundStyle(Theme.textPrimary)
        }
    }
}

/// Mistral Vibe's setup notes (desktop: `MistralVibeConfigPanel`). Nothing to
/// set: Vibe keeps its own sign-in and config, codeg never passes it a Mistral
/// key, and its modes (Ask, Accept edits, Smart approve, Auto approve) come from
/// the agent per conversation.
struct MistralVibeConfigSection: View {
    private var divider: some View { Divider().overlay(Theme.hairline) }

    var body: some View {
        EditorSection(title: "Mistral Vibe Setup",
                      footer: "Uses Vibe’s own sign-in and config. codeg never passes a Mistral API key to Vibe, so its sessions run on your Vibe allowance, not your API credits.") {
            note("To sign in, run this once in a terminal on the machine codeg runs on. It opens Mistral’s sign-in in a browser there:")
            command("vibe --setup")
            divider
            note("Install or upgrade it there with uv (Vibe 3.2.0 or newer), or from the desktop app:")
            command("uv tool install mistral-vibe")
            divider
            note("Modes (Ask, Accept edits, Smart approve, Auto approve) are per conversation; Smart approve is Vibe’s default.")
            divider
            note("Picking a model or thinking level saves it to Vibe’s shared `~/.vibe/config.toml`, so it also becomes the default for the vibe CLI and new sessions.")
            divider
            note("`MISTRAL_API_KEY` and other Mistral key variables are removed from Vibe’s environment, even when they are set in codeg’s settings or your shell.")
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
    }

    private func command(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.mono(13))
            .foregroundStyle(Theme.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Theme.codeSurface, in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .environment(\.layoutDirection, .leftToRight)
    }
}
