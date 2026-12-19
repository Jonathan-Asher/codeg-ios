import Foundation

/// Google Antigravity's settings, ported from the desktop's
/// `antigravity-config-panel.tsx` (`buildAntigravityEnv`,
/// `inferAntigravityMethod`, `antigravityIncompleteReason`). Everything the panel
/// saves rides the agent's env through `acp_update_agent_env`: `agy acp` owns its
/// own sign-in and reads no codeg-managed file, and codeg never writes its
/// `settings.json`, so the save sends no native config at all.
enum AntigravityConfig {
    /// codeg-side record of the chosen method. `agy acp` doesn't read it; the
    /// launch uses it to decide which credential variables reach the CLI.
    static let authMethodEnv = "AGY_AUTH_METHOD"
    /// The Gemini Developer API key (`gemini-api-key`).
    static let geminiApiKeyEnv = "GEMINI_API_KEY"
    /// Agent Platform's own key. When set, the server ignores project and
    /// location, so they're not written beside it.
    static let googleApiKeyEnv = "GOOGLE_API_KEY"
    static let cloudProjectEnv = "GOOGLE_CLOUD_PROJECT"
    static let cloudLocationEnv = "GOOGLE_CLOUD_LOCATION"
    /// "1" launches `agy acp --dangerously-skip-permissions` (Turbo).
    static let skipPermissionsEnv = "AGY_DANGEROUSLY_SKIP_PERMISSIONS"
    /// "1" launches `agy acp --sandbox`.
    static let sandboxEnv = "AGY_SANDBOX"
    /// "1" launches `agy acp --disable-telemetry`.
    static let disableTelemetryEnv = "AGY_DISABLE_TELEMETRY"

    /// The four auth methods `agy acp` advertises, in its order. The old
    /// `vertex-ai` spelling still works in the CLI but is never written.
    enum AuthMethod: String, CaseIterable, Sendable, Hashable {
        case oauthPersonal = "oauth-personal"
        case oauthBusiness = "oauth-business"
        case geminiApiKey = "gemini-api-key"
        case agentPlatform = "agent-platform"

        /// The two that sign in through Antigravity's own browser flow.
        var usesBrowserSignIn: Bool { self == .oauthPersonal || self == .oauthBusiness }
    }

    /// Why the form can't start a session yet (the server's own
    /// `auth_required` reasons).
    enum Incomplete: Equatable, Sendable {
        case missingGeminiApiKey
        case missingAgentPlatformConfig
        case missingEnterpriseConfig
    }

    /// What the panel edits.
    struct Values: Equatable, Sendable {
        var method: AuthMethod = .oauthPersonal
        var turbo = false
        var sandbox = false
        var disableTelemetry = false
        var geminiApiKey = ""
        var googleApiKey = ""
        var gcpProject = ""
        var gcpLocation = ""
    }

    /// The stored method, defaulting to the browser sign-in (the one that needs
    /// no credential of its own).
    static func inferMethod(_ env: [String: String]) -> AuthMethod {
        let raw = (env[authMethodEnv] ?? "").trimmingCharacters(in: .whitespaces)
        return AuthMethod(rawValue: raw) ?? .oauthPersonal
    }

    /// Only an explicit "1" / "true" turns a launch switch on (the backend's
    /// `antigravity_knob_args`).
    static func knobOn(_ env: [String: String], _ key: String) -> Bool {
        let value = (env[key] ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return value == "1" || value == "true"
    }

    static func values(from env: [String: String]) -> Values {
        Values(method: inferMethod(env),
               turbo: knobOn(env, skipPermissionsEnv),
               sandbox: knobOn(env, sandboxEnv),
               disableTelemetry: knobOn(env, disableTelemetryEnv),
               geminiApiKey: env[geminiApiKeyEnv] ?? "",
               googleApiKey: env[googleApiKeyEnv] ?? "",
               gcpProject: env[cloudProjectEnv] ?? "",
               gcpLocation: env[cloudLocationEnv] ?? "")
    }

    /// The env to save. The three launch switches are always written ("1" /
    /// "0"). Without a bound model provider the method is written and only the
    /// credentials it consumes are kept: one left over from another method
    /// would sign in as something the panel doesn't show. With a provider
    /// bound, the method and its credentials stay exactly as stored (the
    /// gateway launch keeps them away from the CLI, and switching back finds
    /// them as they were). The gateway keys and every other key are left as
    /// they are.
    static func buildEnv(_ previous: [String: String], _ values: Values, bound: Bool) -> [String: String] {
        var env = previous
        func set(_ key: String, _ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { env.removeValue(forKey: key) } else { env[key] = trimmed }
        }
        env[skipPermissionsEnv] = values.turbo ? "1" : "0"
        env[sandboxEnv] = values.sandbox ? "1" : "0"
        env[disableTelemetryEnv] = values.disableTelemetry ? "1" : "0"
        guard !bound else { return env }

        env[authMethodEnv] = values.method.rawValue
        for key in [geminiApiKeyEnv, googleApiKeyEnv, cloudProjectEnv, cloudLocationEnv] {
            env.removeValue(forKey: key)
        }
        switch values.method {
        case .geminiApiKey:
            set(geminiApiKeyEnv, values.geminiApiKey)
        case .agentPlatform:
            set(googleApiKeyEnv, values.googleApiKey)
            if values.googleApiKey.trimmingCharacters(in: .whitespaces).isEmpty {
                set(cloudProjectEnv, values.gcpProject)
                set(cloudLocationEnv, values.gcpLocation)
            }
        case .oauthBusiness:
            set(cloudProjectEnv, values.gcpProject)
            set(cloudLocationEnv, values.gcpLocation)
        case .oauthPersonal:
            break
        }
        return env
    }

    /// Whether the form can produce a working session, and if not, why.
    static func incompleteReason(_ values: Values) -> Incomplete? {
        func has(_ value: String) -> Bool { !value.trimmingCharacters(in: .whitespaces).isEmpty }
        switch values.method {
        case .geminiApiKey:
            return has(values.geminiApiKey) ? nil : .missingGeminiApiKey
        case .agentPlatform:
            if has(values.googleApiKey) { return nil }
            return has(values.gcpProject) && has(values.gcpLocation) ? nil : .missingAgentPlatformConfig
        case .oauthBusiness:
            return has(values.gcpProject) && has(values.gcpLocation) ? nil : .missingEnterpriseConfig
        case .oauthPersonal:
            return nil
        }
    }

    /// A provider format as the desktop names it.
    static func protocolLabel(_ raw: String?) -> String? {
        switch raw {
        case nil, "": return nil
        case "openai_chat": return "OpenAI Chat Completions"
        case "openai_responses": return "OpenAI Responses"
        case "anthropic_messages": return "Anthropic Messages"
        case "gemini": return "Gemini"
        default: return raw
        }
    }
}
