import Foundation

// A model list split by provider, as codeg's desktop shows it
// (`src/lib/model-provider.ts`, `model-config-groups.ts` and
// `model-provider-panes.ts` in the codeg repo).
//
// Agents that run models through several providers (Pi, OpenCode, Cline,
// Kilo) list every provider's models in one flat selector whose values read
// `provider/model-id`. Shown as it comes, that is one long list. The options
// sheet groups it by provider instead and, once it is long enough, asks for
// the provider first and then lists only that provider's models.

/// The provider a model is served by, and how it is named.
///
/// Pi is the agent that needs it: pi-acp names every model `provider/model-id`
/// (`mistral/zai-glm-5-3`, `baseten/zai-org/GLM-5.3`) and every display name
/// `provider/Name`, and the same model is commonly configured under several
/// providers. With the shared `provider/` taken off each row, four GLM 5.3 rows
/// read "GLM 5.3"; the provider goes back on as "GLM 5.3 · Mistral".
///
/// Only Pi: OpenCode ids carry a `provider/` prefix too, but other agents keep
/// their own names, and a value's leading segment is not a provider in general.
enum ModelProviderNames {
    /// Whether `agent` names its models `provider/model-id`, so the provider is
    /// shown beside the model and its groups are named by provider.
    static func showsProvider(for agent: AgentType?) -> Bool {
        agent == .pi
    }

    /// Providers whose names are not plain Title Case, keyed by Pi's provider id.
    /// The same table as the desktop's, so both spell a provider alike.
    private static let knownLabels: [String: String] = [
        "mistral": "Mistral",
        "fireworks": "Fireworks",
        "baseten": "BaseTen",
        "friendliai": "FriendliAI",
        "inco": "Inco",
        "zai": "Z.ai",
        "openrouter": "OpenRouter",
        "groq": "Groq",
        "together": "Together",
        "deepinfra": "DeepInfra",
        "cerebras": "Cerebras",
        "openai": "OpenAI",
        "openai-codex": "OpenAI Codex",
        "azure-openai": "Azure OpenAI",
        "xai": "xAI",
        "deepseek": "DeepSeek",
        "minimax": "MiniMax",
        "huggingface": "Hugging Face",
        "github-copilot": "GitHub Copilot",
        "vercel-ai-gateway": "Vercel AI Gateway",
    ]

    /// The short name a provider id is shown by: a known provider's own
    /// spelling, else the id in Title Case (`qwen-serve` → "Qwen Serve").
    static func label(_ provider: String) -> String {
        let id = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        if let known = knownLabels[id.lowercased()] { return known }
        return id
            .split(whereSeparator: { $0 == "-" || $0 == "_" || $0.isWhitespace })
            .map { String($0.prefix(1)).uppercased() + String($0.dropFirst()) }
            .joined(separator: " ")
    }

    /// A `provider/model-id` value split on its FIRST "/", or nil when either
    /// side is empty. The id keeps any slashes of its own.
    static func split(_ value: String) -> (provider: String, id: String)? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash = trimmed.firstIndex(of: "/"), slash > trimmed.startIndex else { return nil }
        let provider = trimmed[..<slash].trimmingCharacters(in: .whitespacesAndNewlines)
        let id = trimmed[trimmed.index(after: slash)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !provider.isEmpty, !id.isEmpty else { return nil }
        return (provider, id)
    }

    /// A model and its provider, ready to show side by side.
    struct ProviderModelName: Equatable {
        var model: String
        var provider: String

        /// "GLM 5.3 · Mistral".
        var formatted: String { "\(model) · \(provider)" }
    }

    /// The model name and provider label for a `provider/model-id` value, or nil
    /// when the value names no provider.
    ///
    /// `name` is the agent's display name for the value, if known. Pi's
    /// `provider/` prefix is taken off it, and so is a trailing "(Provider)"
    /// that repeats the provider (custom providers in Pi's `models.json` are
    /// often named "GLM 5.3 (BaseTen)"), so every row reads the same way. With
    /// no name, the model id stands in.
    static func providerModelName(value: String, name: String?) -> ProviderModelName? {
        guard let split = split(value) else { return nil }
        let provider = label(split.provider)
        var model = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = split.provider.lowercased() + "/"
        if model.lowercased().hasPrefix(prefix) {
            model = String(model.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let parens = trailingParens(model),
           namesProvider(parens.inner, split.provider) || namesProvider(parens.inner, provider) {
            model = parens.head
        }
        return ProviderModelName(model: model.isEmpty ? split.id : model, provider: provider)
    }

    /// A name's trailing "(…)" and the text before it ("GLM 5.3 (BaseTen)" →
    /// "GLM 5.3", "BaseTen"), or nil when it has none.
    private static func trailingParens(_ text: String) -> (head: String, inner: String)? {
        var rest = Substring(text)
        while let last = rest.last, last.isWhitespace { rest = rest.dropLast() }
        guard rest.last == ")" else { return nil }
        rest = rest.dropLast()
        guard let open = rest.lastIndex(of: "(") else { return nil }
        let inner = rest[rest.index(after: open)...]
        guard !inner.isEmpty, !inner.contains(")") else { return nil }
        var head = rest[..<open]
        while let last = head.last, last.isWhitespace { head = head.dropLast() }
        guard !head.isEmpty else { return nil }
        return (String(head), String(inner))
    }

    /// Lowercase letters and digits only, so "Friendli AI", "friendli-ai" and
    /// "FriendliAI" compare equal.
    private static func squash(_ text: String) -> String {
        String(text.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
    }

    /// Whether a name's trailing "(X)" names `provider`: the same letters, or
    /// one a prefix of the other ("Fireworks AI" for `fireworks`), never a
    /// short stub.
    private static func namesProvider(_ text: String, _ provider: String) -> Bool {
        let a = squash(text)
        let b = squash(provider)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        return short.count >= 4 && long.hasPrefix(short)
    }
}

/// A model list's group: a provider's models, or (`name` nil) the models that
/// name no provider.
struct ModelOptionGroup: Equatable {
    /// The `provider/` prefix of its values, or the agent's own group id.
    let key: String
    let name: String?
    let options: [SessionConfigSelectOption]
}

/// A model selector's values grouped by provider.
enum ModelOptionGroups {
    /// Only the model selector groups by `/` prefix, never a mode or effort
    /// selector. Every agent codeg runs publishes it as `model` (or with the
    /// `model` category).
    static func isModelOption(_ option: SessionConfigOption) -> Bool {
        option.id == "model" || option.category == "model"
    }

    /// The groups to show for `option`: `provider/` groups derived from its
    /// values when that adds something, else the agent's own groups, else one
    /// headerless group. Empty for an option that isn't a select.
    static func listGroups(_ option: SessionConfigOption) -> [ModelOptionGroup] {
        guard case .select(_, let options, let groups) = option.kind else { return [] }
        if let derived = derivedGroups(option) { return derived }
        if !groups.isEmpty {
            return groups.map { ModelOptionGroup(key: $0.group, name: $0.name, options: $0.options) }
        }
        return [ModelOptionGroup(key: "__all__", name: nil, options: options)]
    }

    /// Groups by each value's first-"/" segment, or nil to leave the list as it
    /// is: not the model selector, the agent grouped it itself, no value has a
    /// prefix, or one provider alone with no repeated name prefix to strip.
    ///
    /// Membership is by the VALUE's prefix (the stable id). The header and the
    /// row names come from the display names: when every row of a group repeats
    /// the same leading `Provider/`, that becomes the header and is taken off
    /// each row; otherwise the header is the value prefix and names stay.
    static func derivedGroups(_ option: SessionConfigOption) -> [ModelOptionGroup]? {
        guard isModelOption(option), case .select(_, let options, let groups) = option.kind,
              groups.isEmpty else { return nil }
        let prefixes = options.map { prefixOf($0.value) }
        guard prefixes.contains(where: { $0 != nil }) else { return nil }

        var floating: [SessionConfigSelectOption] = []
        var order: [String] = []
        var byPrefix: [String: [SessionConfigSelectOption]] = [:]
        for (choice, prefix) in zip(options, prefixes) {
            guard let prefix else { floating.append(choice); continue }
            if byPrefix[prefix] == nil { order.append(prefix) }
            byPrefix[prefix, default: []].append(choice)
        }

        if order.count == 1, floating.isEmpty {
            let items = byPrefix[order[0]] ?? []
            guard strippablePrefix(order[0], items) != nil else { return nil }
            return [buildGroup(order[0], items)]
        }
        var result: [ModelOptionGroup] = []
        if !floating.isEmpty {
            result.append(ModelOptionGroup(key: "__ungrouped__", name: nil, options: floating))
        }
        for prefix in order {
            result.append(buildGroup(prefix, byPrefix[prefix] ?? []))
        }
        return result
    }

    /// `groups` with each provider's header spelled by
    /// ``ModelProviderNames/label(_:)`` and each row named without the provider
    /// it sits under (for Pi). A group whose rows span several providers, or
    /// name none, keeps its header. Values never change.
    static func withProviderLabels(_ groups: [ModelOptionGroup]) -> [ModelOptionGroup] {
        groups.map { group in
            var providers: [String] = []
            let options = group.options.map { option -> SessionConfigSelectOption in
                let provider = ModelProviderNames.split(option.value)?.provider ?? ""
                if !providers.contains(provider) { providers.append(provider) }
                guard let parts = ModelProviderNames.providerModelName(value: option.value, name: option.name),
                      parts.model != option.name else { return option }
                return SessionConfigSelectOption(value: option.value, name: parts.model, description: option.description)
            }
            let name = providers.count == 1 && !providers[0].isEmpty
                ? ModelProviderNames.label(providers[0]) : group.name
            return ModelOptionGroup(key: group.key, name: name, options: options)
        }
    }

    /// Every word of `query` must appear (ignoring case) in a row's name, its
    /// value or its group's header, so "glm mistral" finds Mistral's GLM rows
    /// though their names no longer say Mistral. Groups left empty are dropped;
    /// an empty query keeps everything.
    static func filter(_ groups: [ModelOptionGroup], query: String) -> [ModelOptionGroup] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return groups }
        return groups.compactMap { group in
            let header = group.name?.lowercased() ?? ""
            let options = group.options.filter { option in
                // Newline-joined so no word matches across two fields.
                let text = "\(option.name.lowercased())\n\(option.value.lowercased())\n\(header)"
                return words.allSatisfy { text.contains($0) }
            }
            return options.isEmpty ? nil : ModelOptionGroup(key: group.key, name: group.name, options: options)
        }
    }

    // MARK: - Prefixes

    /// The namespace before the FIRST "/", or nil with no usable prefix (no
    /// slash, a leading one, or nothing after it).
    private static func prefixOf(_ value: String) -> String? {
        guard let slash = value.firstIndex(of: "/"), slash > value.startIndex,
              value.index(after: slash) < value.endIndex else { return nil }
        return String(value[..<slash])
    }

    /// A display name split on its first "/", both sides trimmed and non-empty.
    private static func splitNamePrefix(_ name: String) -> (head: String, tail: String)? {
        guard let slash = name.firstIndex(of: "/") else { return nil }
        let head = name[..<slash].trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = name[name.index(after: slash)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !head.isEmpty, !tail.isEmpty else { return nil }
        return (head, tail)
    }

    /// The leading name segment EVERY row repeats ("OpenCode Zen" for names
    /// like "OpenCode Zen/Big Pickle"), or nil.
    private static func sharedNamePrefix(_ items: [SessionConfigSelectOption]) -> String? {
        var shared: String?
        for item in items {
            guard let split = splitNamePrefix(item.name) else { return nil }
            if shared == nil { shared = split.head } else if shared != split.head { return nil }
        }
        return shared
    }

    /// The shared name prefix worth taking off a group's rows, or nil. One row
    /// alone is only stripped when its name's prefix IS the value's (a real
    /// `provider/model`), so a lone "GPT-4o/preview" keeps its name.
    private static func strippablePrefix(_ valuePrefix: String, _ items: [SessionConfigSelectOption]) -> String? {
        guard let shared = sharedNamePrefix(items) else { return nil }
        if items.count < 2 && shared != valuePrefix { return nil }
        return shared
    }

    private static func buildGroup(_ valuePrefix: String, _ items: [SessionConfigSelectOption]) -> ModelOptionGroup {
        guard let shared = strippablePrefix(valuePrefix, items) else {
            return ModelOptionGroup(key: valuePrefix, name: valuePrefix, options: items)
        }
        return ModelOptionGroup(key: valuePrefix, name: shared, options: items.map { item in
            SessionConfigSelectOption(value: item.value, name: splitNamePrefix(item.name)?.tail ?? item.name,
                                      description: item.description)
        })
    }
}

/// A model selector split by provider for the options sheet: one row in the
/// sheet, a provider list behind it, and each provider's models behind that.
/// Nil (see ``init(option:agent:currentValue:)``) when the list reads fine as
/// it is, which keeps the sheet's inline rows.
struct ModelProviderPicker: Equatable {
    /// One provider and its models, named as the rows show them.
    struct Provider: Equatable, Identifiable {
        /// The group's key: the `provider/` prefix of its values, or the
        /// agent's own group id. Stable across updates.
        let key: String
        /// The provider's name, or nil for the models that name no provider
        /// (shown as "Other").
        let label: String?
        let models: [SessionConfigSelectOption]

        var id: String { key }
    }

    /// A list needs this many models before it is split by provider: the
    /// desktop's `PROVIDER_PANES_MIN_OPTIONS`. A short list across two
    /// providers reads fine as one list.
    static let minimumModels = 9

    let providers: [Provider]
    /// The value the session is on (empty when none).
    let currentValue: String
    /// The agent names its models `provider/model-id` (Pi).
    let showsProvider: Bool

    /// The picker for `option`, or nil when it stays inline: not the model
    /// selector, fewer than two providers with models, no named provider, or
    /// fewer than ``minimumModels`` models. Provider order is the agent's.
    init?(option: SessionConfigOption, agent: AgentType?, currentValue: String?) {
        guard ModelOptionGroups.isModelOption(option) else { return nil }
        let showsProvider = ModelProviderNames.showsProvider(for: agent)
        let listed = ModelOptionGroups.listGroups(option)
        let groups = showsProvider ? ModelOptionGroups.withProviderLabels(listed) : listed
        let providers = groups.filter { !$0.options.isEmpty }.map { group in
            Provider(key: group.key, label: Self.providerLabel(group), models: group.options)
        }
        guard providers.count >= 2,
              providers.contains(where: { $0.label != nil }),
              providers.reduce(0, { $0 + $1.models.count }) >= Self.minimumModels else { return nil }
        self.providers = providers
        self.currentValue = currentValue ?? option.kind.selectCurrentValue ?? ""
        self.showsProvider = showsProvider
    }

    /// A header that is just the value prefix (`anthropic`, when the names
    /// carry no provider of their own) gets the provider's proper spelling.
    private static func providerLabel(_ group: ModelOptionGroup) -> String? {
        guard let name = group.name else { return nil }
        return name == group.key ? ModelProviderNames.label(name) : name
    }

    var modelCount: Int { providers.reduce(0) { $0 + $1.models.count } }

    func provider(_ key: String) -> Provider? {
        providers.first { $0.key == key }
    }

    /// The provider serving the current model.
    var currentProvider: Provider? {
        guard !currentValue.isEmpty else { return nil }
        return providers.first { $0.models.contains { $0.value == currentValue } }
    }

    /// The current model's row.
    var currentModel: SessionConfigSelectOption? {
        guard !currentValue.isEmpty else { return nil }
        for provider in providers {
            if let model = provider.models.first(where: { $0.value == currentValue }) { return model }
        }
        return nil
    }

    /// What the sheet's row shows for the current model: "GLM 5.3 · Mistral",
    /// the model alone when its provider has no name, or nil with no model.
    var currentLabel: String? {
        guard !currentValue.isEmpty else { return nil }
        let model = currentModel
        if showsProvider,
           let parts = ModelProviderNames.providerModelName(value: currentValue, name: model?.name) {
            return parts.formatted
        }
        guard let model else { return currentValue }
        if let label = currentProvider?.label { return "\(model.name) · \(label)" }
        return model.name
    }

    /// The providers with the models matching `query` (every word in the
    /// model's name, its value or the provider's name; `other` names the
    /// models with no provider). Empty query: every provider, every model.
    func search(_ query: String, other: String = "Other") -> [Provider] {
        let groups = providers.map { ModelOptionGroup(key: $0.key, name: $0.label ?? other, options: $0.models) }
        let matching = ModelOptionGroups.filter(groups, query: query)
        return matching.compactMap { group in
            guard let match = self.provider(group.key) else { return nil }
            return Provider(key: match.key, label: match.label, models: group.options)
        }
    }
}
