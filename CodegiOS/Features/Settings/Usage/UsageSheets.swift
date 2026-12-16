import SwiftUI
import UIKit

// The Usage screen's sheets: an account's reserve, its new name, a sign-in,
// the pool's order, and Mistral's plan settings.

/// A sheet's frame: a title, Cancel and a confirming action.
private struct UsageSheetFrame<Content: View>: View {
    let title: String
    var confirmTitle: LocalizedStringKey = "Save"
    var canConfirm = true
    var working = false
    var showsConfirm = true
    /// Cancel and swipe-down stay off while `working`, unless this says
    /// otherwise (a sign-in can always be left).
    var cancelLocked: Bool?
    let confirm: () -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                CodegBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) { content() }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 28)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(Text(verbatim: title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .tint(Theme.textSecondary)
                        .disabled(cancelLocked ?? working)
                }
                if showsConfirm {
                    ToolbarItem(placement: .confirmationAction) {
                        if working {
                            ProgressView().controlSize(.small)
                        } else {
                            Button(confirmTitle, action: confirm)
                                .fontWeight(.semibold)
                                .tint(Theme.accent)
                                .disabled(!canConfirm)
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(cancelLocked ?? working)
    }
}

/// A one-line choice chip.
private struct UsageChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(selected ? Theme.onAccent : Theme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(selected ? Theme.accent : Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Reserve

/// Keep part of each window (5-hour and weekly) unused: none, a preset or a
/// custom whole percent, held fixed or released near the reset.
struct PoolReserveSheet: View {
    static let presets = [5, 10, 15, 20, 25]

    let account: PoolAccount
    let model: UsageModel

    @State private var choice: String
    @State private var custom: String
    @State private var dynamic: Bool
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    init(account: PoolAccount, model: UsageModel) {
        self.account = account
        self.model = model
        let current = account.reserve.map { Int($0.percent.rounded()) }
        if let current {
            _choice = State(initialValue: Self.presets.contains(current) ? String(current) : "custom")
            _custom = State(initialValue: Self.presets.contains(current) ? "" : String(current))
        } else {
            _choice = State(initialValue: "none")
            _custom = State(initialValue: "")
        }
        _dynamic = State(initialValue: account.reserve?.isDynamic ?? false)
    }

    /// The percent to send; nil for none.
    private var percent: Int? {
        switch choice {
        case "none": nil
        case "custom": PlanUsageLogic.validReserve(custom)
        default: Int(choice)
        }
    }

    private var invalid: Bool { choice == "custom" && percent == nil }

    var body: some View {
        UsageSheetFrame(title: String(localized: "Reserve for \(account.name)"), canConfirm: !invalid,
                        working: saving, confirm: save) {
            Text("Keep part of each window (5-hour and weekly) unused. Once the rest is used, the pool stops sending this account new requests and moves on to the next one.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            EditorSection(title: "Keep in reserve") {
                VStack(alignment: .leading, spacing: 12) {
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        UsageChip(title: String(localized: "None"), selected: choice == "none") { choice = "none" }
                        ForEach(Self.presets, id: \.self) { value in
                            UsageChip(title: UsageFormat.percent(value, locale: locale),
                                      selected: choice == String(value)) { choice = String(value) }
                        }
                        UsageChip(title: String(localized: "Custom"), selected: choice == "custom") { choice = "custom" }
                    }
                    if choice == "custom" {
                        TextField(String(localized: "Custom reserve, in percent"), text: $custom)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 160)
                        if invalid && !custom.isEmpty {
                            Text("Enter a whole percent from 1 to 99.")
                                .font(.caption)
                                .foregroundStyle(Theme.danger)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            EditorSection(title: "Once only the reserve is left") {
                modeRow(dynamic: false, title: "Never use it",
                        hint: "The account stops there until the window resets.")
                InsetDivider(leading: 16)
                modeRow(dynamic: true, title: "Release it near the reset",
                        hint: "Over the second half of each window the reserve shrinks, so it is used before the reset instead of lost.")
            }
            .disabled(percent == nil)
            .opacity(percent == nil ? 0.5 : 1)
        }
        .presentationDetents([.large])
    }

    private func modeRow(dynamic value: Bool, title: LocalizedStringKey, hint: LocalizedStringKey) -> some View {
        Button {
            dynamic = value
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: dynamic == value ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(dynamic == value ? Theme.accent : Theme.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.textPrimary)
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func save() {
        guard !invalid else { return }
        saving = true
        let chosen = self.percent
        Task {
            let saved = await model.setReserve(account.name, percent: chosen, dynamic: dynamic)
            saving = false
            if saved { dismiss() }
        }
    }
}

// MARK: - Rename

struct PoolRenameSheet: View {
    let name: String
    let model: UsageModel

    @State private var newName: String
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss

    init(name: String, model: UsageModel) {
        self.name = name
        self.model = model
        _newName = State(initialValue: name)
    }

    private var problem: String? { PlanUsageLogic.renameProblem(newName) }

    var body: some View {
        UsageSheetFrame(title: String(localized: "Rename \(name)"), canConfirm: problem == nil,
                        working: saving, confirm: save) {
            EditorSection(title: "Name", footer: "Up to 64 characters. It cannot start with a dash or be only digits.") {
                TextField(String(localized: "Name"), text: $newName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(save)
                    .padding(14)
            }
            if let problem, !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(verbatim: problem)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        guard problem == nil, !saving else { return }
        saving = true
        Task {
            let saved = await model.rename(name, to: newName)
            saving = false
            if saved { dismiss() }
        }
    }
}

// MARK: - Sign-in

/// Add an account to the pool or sign one in again: a name (adding), then
/// maxpool's sign-in page in Safari, then the address it ends on pasted back.
struct PoolSignInSheet: View {
    @State var flow: PoolSignInFlow
    /// The sign-in went through.
    let onDone: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var copied = false

    private var title: String {
        if let name = flow.reconnectName { return String(localized: "Sign \(name) in again") }
        return String(localized: "Add an account to the pool")
    }

    private var waiting: PoolSignInStart? {
        switch flow.phase {
        case .waiting(let start), .finishing(let start): start
        default: nil
        }
    }

    var body: some View {
        UsageSheetFrame(title: title, confirmTitle: confirmTitle, canConfirm: canConfirm,
                        working: flow.phase == .starting || isFinishing, showsConfirm: showsConfirm,
                        cancelLocked: false, confirm: confirm) {
            Group {
                if flow.reconnectName == nil {
                    Text("Adds the Claude account you sign in with to the pool. To add a different account, sign into it at claude.ai first, or use a private window.")
                } else {
                    Text("Sign in with the same Claude account to bring it back into the pool.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            phaseContent
        }
        .presentationDetents([.large])
        .task(id: waiting?.handle) {
            // A sign-in can finish without a paste (a browser on the server
            // reached its callback): ask now and then while it waits.
            guard waiting != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if Task.isCancelled { return }
                if await flow.poll() { finish() }
            }
        }
        .task {
            if flow.phase == .starting { await flow.start() }
        }
        .onDisappear {
            let leaving = flow
            Task { await leaving.cancel() }
        }
    }

    private var isFinishing: Bool {
        if case .finishing = flow.phase { return true }
        return false
    }

    private var showsConfirm: Bool {
        switch flow.phase {
        case .naming, .waiting, .finishing: true
        default: false
        }
    }

    private var confirmTitle: LocalizedStringKey {
        flow.phase == .naming ? "Continue" : "Submit"
    }

    private var canConfirm: Bool {
        switch flow.phase {
        case .naming: true
        case .waiting: !flow.pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: false
        }
    }

    private func confirm() {
        switch flow.phase {
        case .naming:
            Task { await flow.start() }
        case .waiting:
            Task { if await flow.submit() { finish() } }
        default:
            break
        }
    }

    private func finish() {
        onDone(flow.reconnectName)
        dismiss()
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch flow.phase {
        case .naming:
            EditorSection(title: "Name (optional)") {
                TextField(String(localized: "Defaults to the account email"), text: $flow.name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.continue)
                    .onSubmit { Task { await flow.start() } }
                    .padding(14)
            }
        case .starting:
            HStack(spacing: 10) {
                ProgressView()
                Text("Starting the sign-in…")
                    .foregroundStyle(Theme.textSecondary)
            }
        case .waiting(let start), .finishing(let start):
            waitingContent(start)
        case .done:
            Label("Signed in.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(DiffPalette.addText)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    Text(verbatim: message.isEmpty ? String(localized: "The sign-in didn’t complete. Start again.") : message)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { Task { await flow.start() } }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
            }
        }
    }

    private func waitingContent(_ start: PoolSignInStart) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            EditorSection(title: "Step 1") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Open the sign-in page and approve access.")
                        .foregroundStyle(Theme.textPrimary)
                    HStack(spacing: 10) {
                        Button {
                            if let url = URL(string: start.url) { openURL(url) }
                        } label: {
                            Label("Open Sign-in Page", systemImage: "safari")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        Button {
                            UIPasteboard.general.string = start.url
                            copied = true
                        } label: {
                            if copied {
                                Label("Link Copied", systemImage: "checkmark")
                            } else {
                                Label("Copy Link", systemImage: "doc.on.doc")
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(Theme.accent)
                    }
                    Text(verbatim: start.url)
                        .font(.mono(11))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            EditorSection(title: "Step 2") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your browser ends on a page that won’t load. Copy that page’s address and paste it here.")
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField(String(localized: "http://localhost:…/callback?code=…"), text: $flow.pasted, axis: .vertical)
                        .font(.mono(13))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                        .disabled(isFinishing)
                    if let note = flow.retryNote {
                        Text(verbatim: note)
                            .font(.caption)
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - Order

/// Drag the pool's Claude accounts into the order new requests take them.
struct PoolReorderSheet: View {
    let model: UsageModel
    @State private var names: [String]
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss

    init(names: [String], model: UsageModel) {
        self.model = model
        _names = State(initialValue: names)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(names.enumerated()), id: \.element) { index, name in
                        HStack(spacing: 10) {
                            Text(verbatim: String(index + 1))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.textTertiary)
                                .frame(width: 18)
                            Text(verbatim: name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .onMove { from, to in names.move(fromOffsets: from, toOffset: to) }
                } footer: {
                    Text("New requests go to the first account that can take them, from the top.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(Text("Account Order"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Save") {
                            saving = true
                            let order = names
                            Task {
                                await model.setOrder(order)
                                saving = false
                                dismiss()
                            }
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Mistral

/// The plan's monthly credits and billing day.
struct MistralPlanSettingsSheet: View {
    let model: UsageModel
    @State private var credits: String
    @State private var day: String
    @State private var saving = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    init(read: MistralPlanRead, model: UsageModel) {
        self.model = model
        let value = read.settings.monthlyCreditsUsd
        _credits = State(initialValue: value == value.rounded() ? String(Int(value)) : String(value))
        _day = State(initialValue: String(read.settings.billingDay))
    }

    private var valid: (credits: Double, day: Int)? { PlanUsageLogic.validMistral(credits: credits, day: day) }

    var body: some View {
        UsageSheetFrame(title: String(localized: "Plan Settings"), canConfirm: valid != nil, working: saving,
                        confirm: save) {
            EditorSection(title: "Mistral",
                          footer: "Vibe Pro includes $25.50 of API credits a month (mistral.ai/pricing, December 2026). A month without the day renews on its last day.") {
                FieldRow(label: "Included credits per month (USD)") {
                    TextField(String(localized: "Included credits per month (USD)"), text: $credits)
                        .keyboardType(.decimalPad)
                }
                .padding(14)
                InsetDivider(leading: 16)
                FieldRow(label: "Billing day of the month") {
                    TextField(String(localized: "Billing day of the month"), text: $day)
                        .keyboardType(.numberPad)
                }
                .padding(14)
            }
            if let failure {
                Text(verbatim: failure)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let valid, !saving else { return }
        saving = true
        failure = nil
        Task {
            do {
                try await model.saveMistral(credits: valid.credits, billingDay: valid.day)
                saving = false
                dismiss()
            } catch {
                saving = false
                failure = UsageModel.describe(error)
            }
        }
    }
}
