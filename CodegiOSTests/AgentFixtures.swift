import XCTest
@testable import Codeg

/// The box's codeg answers for its two newest agents (2026-12-19,
/// 0.52.1-fork.282), read-only routes, home paths replaced: `acp_list_agents`
/// (Google Antigravity and Mistral Vibe as listed) and `acp_preflight` for each.
enum AgentFixtures {
    static let agents = #"""
[
 {
  "agent_type": "antigravity",
  "skills_capable": true,
  "registry_id": "antigravity-acp",
  "registry_version": "1.5.30",
  "supports_custom_version": true,
  "name": "Google Antigravity",
  "description": "Google's AI coding agent (native ACP via agy acp)",
  "available": true,
  "distribution_type": "binary",
  "is_acp_adapter": false,
  "supports_self_update": false,
  "installs_with_uv": false,
  "custom_source": null,
  "enabled": true,
  "sort_order": 4,
  "installed_version": "1.5.25",
  "env": {},
  "host_tools_agent_mode": false,
  "config_json": null,
  "config_file_path": "/Users/me/.gemini/antigravity-cli/settings.json",
  "system_instructions_file_path": "/Users/me/.gemini/AGENTS.md",
  "system_instructions_content": null,
  "codex_auth_json": null,
  "codex_config_toml": null,
  "codex_model_catalog": null,
  "codex_sandbox_settings": null,
  "cline_secrets_json": null,
  "hermes_config_yaml": null,
  "grok_config_toml": null,
  "grok_settings": null,
  "cursor_cli_config_json": null,
  "cursor_settings": null,
  "claude_model_picker": null,
  "model_provider_id": null,
  "model_provider_protocol": null,
  "model_provider_model": null,
  "icon_url": null
 },
 {
  "agent_type": "mistral_vibe",
  "skills_capable": false,
  "registry_id": "codeg-mistral-vibe",
  "registry_version": null,
  "supports_custom_version": false,
  "name": "Mistral Vibe",
  "description": "Mistral's coding agent (native ACP via vibe-acp)",
  "available": true,
  "distribution_type": "system",
  "is_acp_adapter": false,
  "install_url": "https://docs.mistral.ai/vibe/code/use-vibe-in-other-ides",
  "supports_self_update": true,
  "installs_with_uv": true,
  "minimum_version": "3.2.0",
  "custom_source": null,
  "enabled": true,
  "sort_order": 20,
  "installed_version": "3.2.4",
  "env": {},
  "host_tools_agent_mode": false,
  "config_json": null,
  "config_file_path": null,
  "system_instructions_file_path": null,
  "system_instructions_content": null,
  "codex_auth_json": null,
  "codex_config_toml": null,
  "codex_model_catalog": null,
  "codex_sandbox_settings": null,
  "cline_secrets_json": null,
  "hermes_config_yaml": null,
  "grok_config_toml": null,
  "grok_settings": null,
  "cursor_cli_config_json": null,
  "cursor_settings": null,
  "claude_model_picker": null,
  "model_provider_id": null,
  "model_provider_protocol": null,
  "model_provider_model": null,
  "icon_url": null
 }
]
"""#

    /// Antigravity bound to a model provider, as the desktop saves it: the
    /// provider's gateway in the env, the Google method and key left as they
    /// were, and the binding's format and reasoning levels.
    static let boundAntigravity = #"""
[
 {
  "agent_type": "antigravity",
  "registry_id": "antigravity-acp",
  "registry_version": "1.5.30",
  "name": "Google Antigravity",
  "description": "Google's AI coding agent (native ACP via agy acp)",
  "available": true,
  "distribution_type": "binary",
  "enabled": true,
  "sort_order": 4,
  "installed_version": "1.5.25",
  "env": {
   "AGY_AUTH_METHOD": "gemini-api-key",
   "GEMINI_API_KEY": "AIza-test-key",
   "AGY_DANGEROUSLY_SKIP_PERMISSIONS": "1",
   "AGY_SANDBOX": "0",
   "AGY_DISABLE_TELEMETRY": "1",
   "AGY_LLM_GATEWAY_URL": "https://inference.example.com/v1",
   "AGY_LLM_GATEWAY_API_KEY": "sk-gateway-test",
   "AGY_ACP_DEFAULT_MODEL": "glm-5.3"
  },
  "config_json": null,
  "config_file_path": "/Users/me/.gemini/antigravity-cli/settings.json",
  "model_provider_id": 3,
  "model_provider_protocol": "openai_chat",
  "model_provider_model": "{\"default\":\"glm-5.3\",\"models\":[{\"id\":\"glm-5.3\",\"levels\":[\"high\",\"max\"],\"defaultLevel\":\"high\"}]}",
  "icon_url": null
 }
]
"""#

    /// `list_model_providers` in the shape the current server sends: an
    /// endpoint per API format and the agents bound to it, no `api_url` or
    /// `agent_type` (key replaced).
    static let providers = #"""
[
 {
  "id": 3,
  "name": "Example Gateway",
  "api_key": "sk-gateway-test",
  "api_key_masked": "sk-g…test",
  "endpoints": [
   {"protocol": "openai_chat", "base_url": "https://inference.example.com/v1"}
  ],
  "models": [{"id": "glm-5.3"}],
  "preset_id": null,
  "bound_agents": [{"agent_type": "antigravity", "protocol": "openai_chat"}],
  "created_at": "2026-12-01T10:00:00Z",
  "updated_at": "2026-12-01T10:00:00Z"
 }
]
"""#

    static let vibePreflight = #"""
{
 "agent_type": "mistral_vibe",
 "agent_name": "Mistral Vibe",
 "passed": true,
 "checks": [
  {
   "check_id": "system_cli",
   "label": "vibe-acp",
   "status": "pass",
   "message": "Using the system-installed vibe-acp at /Users/me/.local/bin/vibe-acp",
   "fixes": []
  },
  {
   "check_id": "uv_available",
   "label": "uv",
   "status": "pass",
   "message": "uv is available to install and upgrade Mistral Vibe",
   "fixes": []
  },
  {
   "check_id": "vibe_sign_in",
   "label": "Mistral sign-in",
   "status": "pass",
   "message": "Signed in to Mistral Vibe 3.2.4 with your Mistral account",
   "fixes": []
  }
 ],
 "adapter": null
}
"""#

    static let antigravityPreflight = #"""
{
 "agent_type": "antigravity",
 "agent_name": "Google Antigravity",
 "passed": true,
 "checks": [
  {
   "check_id": "platform_supported",
   "label": "Platform",
   "status": "pass",
   "message": "Platform darwin-aarch64 is supported",
   "fixes": []
  },
  {
   "check_id": "binary_cached",
   "label": "Binary cache",
   "status": "pass",
   "message": "Binary 1.5.25 is cached locally (recommended: 1.5.30)",
   "fixes": []
  }
 ],
 "adapter": null
}
"""#
}
