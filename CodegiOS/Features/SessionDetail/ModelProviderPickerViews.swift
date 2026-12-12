import SwiftUI

/// Where the options sheet navigates for a model list split by provider
/// (``ModelProviderPicker``). The branch picker keeps its own link.
enum AgentOptionsRoute: Hashable {
    /// The providers of the model selector `optionID`.
    case modelProviders(optionID: String)
    /// One provider's models.
    case modelProvider(optionID: String, providerKey: String)
}

/// What the pushed model screens share with the options sheet: the model
/// behind it, the gating inputs, and the way back to the sheet once a model
/// is picked.
@MainActor
struct ModelPickerContext {
    let options: AgentOptionsModel
    let isBusy: Bool
    let cardWaiting: Bool
    /// Pops back to the sheet.
    let close: () -> Void

    func option(_ id: String) -> SessionConfigOption? {
        options.snapshot?.configOptions.first { $0.id == id }
    }

    /// The picker for `option`, on the sheet's current selection.
    func picker(for option: SessionConfigOption) -> ModelProviderPicker? {
        ModelProviderPicker(option: option, agent: options.agentType,
                            currentValue: options.selectedConfig[option.id])
    }

    func availability(_ option: SessionConfigOption) -> AgentOptionsGate.Availability {
        AgentOptionsGate.availability(of: .config(option), isBusy: isBusy, cardWaiting: cardWaiting,
                                      applying: options.applying)
    }

    /// Apply `value` exactly as the sheet's inline rows do, then go back to
    /// the sheet, whose row shows the change on its way.
    func pick(_ option: SessionConfigOption, _ value: String) {
        options.selectConfig(optionId: option.id, valueId: value)
        close()
    }
}

/// The model selector's row in the options sheet when its list is split by
/// provider: the current model with its provider ("GLM 5.3 · Mistral"),
/// pushing the provider list.
struct ModelProviderSheetRow: View {
    let option: SessionConfigOption
    let picker: ModelProviderPicker
    let isApplying: Bool
    let enabled: Bool

    var body: some View {
        NavigationLink(value: AgentOptionsRoute.modelProviders(optionID: option.id)) {
            HStack(spacing: 10) {
                Group {
                    if let label = picker.currentLabel {
                        Text(verbatim: label)
                    } else {
                        Text("Choose a model")
                    }
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                Spacer(minLength: 8)
                if isApplying {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled || isApplying ? 1 : 0.5)
        .accessibilityLabel(Text(verbatim: option.name))
        .accessibilityValue(picker.currentLabel.map { Text(verbatim: $0) } ?? Text("Choose a model"))
    }
}

/// The providers of a model selector, pushed from the options sheet: each
/// provider with its number of models, the current model's provider marked.
/// The search field matches provider and model names and lists the matching
/// models under their providers, to pick from at once.
struct ModelProviderListView: View {
    let optionID: String
    let context: ModelPickerContext

    @State private var query: String

    init(optionID: String, context: ModelPickerContext, query: String = "") {
        self.optionID = optionID
        self.context = context
        _query = State(initialValue: query)
    }

    var body: some View {
        let option = context.option(optionID)
        let picker = option.flatMap(context.picker(for:))
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ModelSearchField(text: $query)
                if let option, let picker {
                    let gate = context.availability(option)
                    VStack(alignment: .leading, spacing: 16) {
                        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            providers(option, picker)
                        } else {
                            results(option, picker, gate: gate)
                        }
                    }
                    if let note = gate.hint { ModelPickerHint(text: Text(verbatim: note)) }
                } else {
                    ModelPickerHint(text: Text("These models aren’t available any more."))
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(CodegBackground())
        .navigationTitle(Text(verbatim: option?.name ?? ""))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func providers(_ option: SessionConfigOption, _ picker: ModelProviderPicker) -> some View {
        let current = picker.currentProvider?.key
        return OptionSection(title: Text("Providers")) {
            ForEach(Array(picker.providers.enumerated()), id: \.element.id) { index, provider in
                if index > 0 { ModelPickerSeparator() }
                providerRow(option, provider, isCurrent: provider.key == current,
                            currentModel: provider.key == current ? picker.currentModel?.name : nil)
            }
        }
    }

    private func providerRow(_ option: SessionConfigOption, _ provider: ModelProviderPicker.Provider,
                             isCurrent: Bool, currentModel: String?) -> some View {
        NavigationLink(value: AgentOptionsRoute.modelProvider(optionID: option.id, providerKey: provider.key)) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    ModelProviderName(label: provider.label)
                        .font(.callout.weight(isCurrent ? .semibold : .medium))
                        .foregroundStyle(isCurrent ? Theme.accent : Theme.textPrimary)
                        .lineLimit(1)
                    if let currentModel {
                        Text(verbatim: currentModel)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.accent)
                }
                Text(verbatim: "\(provider.models.count)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(provider.label.map { Text(verbatim: $0) } ?? Text("Other"))
        .accessibilityValue(Text("\(provider.models.count) models"))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    @ViewBuilder
    private func results(_ option: SessionConfigOption, _ picker: ModelProviderPicker,
                         gate: AgentOptionsGate.Availability) -> some View {
        let matches = picker.search(query, other: String(localized: "Other", bundle: .codegApp))
        if matches.isEmpty {
            ModelPickerHint(text: Text("No models match “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”."))
        } else {
            ForEach(matches) { provider in
                OptionSection(title: provider.label.map { Text(verbatim: $0) } ?? Text("Other")) {
                    ModelRows(option: option, models: provider.models, context: context, enabled: gate.enabled)
                }
            }
        }
    }
}

/// One provider's models, pushed from the provider list. Picking one applies
/// it and goes back to the options sheet.
struct ModelProviderModelsView: View {
    let optionID: String
    let providerKey: String
    let context: ModelPickerContext

    var body: some View {
        let option = context.option(optionID)
        let provider = option.flatMap(context.picker(for:))?.provider(providerKey)
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if let option, let provider {
                    let gate = context.availability(option)
                    OptionSection(title: Text("\(provider.models.count) models")) {
                        ModelRows(option: option, models: provider.models, context: context, enabled: gate.enabled)
                    }
                    if let note = gate.hint { ModelPickerHint(text: Text(verbatim: note)) }
                } else {
                    ModelPickerHint(text: Text("These models aren’t available any more."))
                }
            }
            .padding(16)
        }
        .background(CodegBackground())
        .navigationTitle(provider.map { ModelProviderName.title($0.label) } ?? Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A provider's models as option rows: the current one checked (spinning
/// while it applies), each applying as the sheet's inline rows do.
private struct ModelRows: View {
    let option: SessionConfigOption
    let models: [SessionConfigSelectOption]
    let context: ModelPickerContext
    let enabled: Bool

    var body: some View {
        let selected = context.options.selectedConfig[option.id]
        let applying = context.options.applying.contains(option.id)
        ForEach(Array(models.enumerated()), id: \.element.id) { index, model in
            if index > 0 { ModelPickerSeparator() }
            OptionRow(
                title: model.name,
                subtitle: model.description,
                isSelected: selected == model.value,
                isApplying: applying && selected == model.value,
                disabled: !enabled,
                action: { context.pick(option, model.value) }
            )
        }
    }
}

/// A provider's name, or "Other" for the models that name none.
private struct ModelProviderName: View {
    let label: String?

    var body: some View { Self.title(label) }

    static func title(_ label: String?) -> Text {
        label.map { Text(verbatim: $0) } ?? Text("Other")
    }
}

/// The search field atop the provider list, styled as the branch picker's.
private struct ModelSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
            TextField("Search providers and models", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .font(.callout)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }
}

private struct ModelPickerHint: View {
    let text: Text

    var body: some View {
        text
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

private struct ModelPickerSeparator: View {
    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 0.75)
            .padding(.leading, 14)
    }
}
