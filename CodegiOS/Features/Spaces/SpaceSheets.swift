import SwiftUI
import UIKit

/// The sheet the pager shows: one at a time from the pager itself. The
/// editor opened from the space list ("New Space…", a row's edit button)
/// goes over the list instead (``SpaceListSheet``), since a screen that
/// already shows a sheet can't show a second one beside it.
enum SpacePagerSheet: Identifiable {
    case list
    case editor(SpaceEditorRequest)
    case picker(SpacePickerRequest)

    var id: String {
        switch self {
        case .list: return "list"
        case .editor(let request): return "editor-\(request.id)"
        case .picker(let request): return "picker-\(request.id)"
        }
    }
}

extension SpacesModel {
    /// What the pager presents now: the space list while it shows (its own
    /// editor then goes over it), else the editor, else the space picker.
    var pagerSheet: SpacePagerSheet? {
        get {
            if listPresented { return .list }
            if let editor { return .editor(editor) }
            if let picker { return .picker(picker) }
            return nil
        }
        set {
            guard newValue == nil else { return }
            // Dismissed: clear what was showing.
            if listPresented {
                listPresented = false
                editor = nil
            } else if editor != nil {
                editor = nil
            } else {
                picker = nil
            }
        }
    }
}

/// The pager's sheets and confirmations: the space list, the space editor,
/// the space picker (Move to / Add to Space…) and Remove from Space.
struct SpaceSheets: ViewModifier {
    let app: AppModel

    func body(content: Content) -> some View {
        @Bindable var spaces = app.spaces
        content
            .sheet(item: $spaces.pagerSheet) { sheet in
                switch sheet {
                case .list: SpaceListSheet(app: app)
                case .editor(let request): SpaceEditorSheet(app: app, request: request)
                case .picker(let request): SpacePickerSheet(app: app, request: request)
                }
            }
            .confirmationDialog(
                spaces.removal.map { removalTitle($0) } ?? "",
                isPresented: Binding(get: { spaces.removal != nil }, set: { if !$0 { spaces.removal = nil } }),
                titleVisibility: .visible,
                presenting: spaces.removal
            ) { request in
                Button("Remove from “\(request.space.name)”", role: .destructive) {
                    Task { await spaces.remove(request.conversation, server: request.server, from: request.space.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { request in
                Text("This closes its tab in “\(request.space.name)” on the computer too. The session itself stays.")
            }
    }

    private func removalTitle(_ request: SpaceRemovalRequest) -> String {
        let title = request.conversation.trimmedTitle ?? String(localized: "Untitled session")
        return String(localized: "Remove “\(title)” from “\(request.space.name)”?")
    }
}

// MARK: - The space list

/// Every server's spaces, grouped by server, with what's working and what
/// waits for you in each: a tap goes there, "New Space…" adds one, Edit
/// reorders them (drag), and each row's edit button (or swipe) opens its
/// editor.
struct SpaceListSheet: View {
    let app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive

    private var spaces: SpacesModel { app.spaces }

    var body: some View {
        let pages = spaces.pages
        let badges = spaces.badges(for: pages)
        let shown = spaces.shownKey
        @Bindable var model = app
        NavigationStack {
            List {
                ForEach(app.serverStore.servers) { server in
                    serverSection(server, pages: pages.filter { $0.server.id == server.id },
                                  badges: badges, shown: shown)
                }
                Section {
                    // The title used to be the server menu: managing servers
                    // lives here now (Settings doesn't list them).
                    NavigationLink {
                        ServerListView(store: model.serverStore, selectedServerID: $model.selectedServerID)
                    } label: {
                        Label("Manage Servers…", systemImage: "server.rack")
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .sheet(item: Binding(get: { spaces.editor }, set: { spaces.editor = $0 })) { request in
                SpaceEditorSheet(app: app, request: request)
            }
            .navigationTitle("Spaces")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode.isEditing ? "Done" : "Reorder") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func serverSection(_ server: ServerProfile, pages: [SpacePage],
                               badges: [SpacePageKey: SpaceBadges], shown: SpacePageKey?) -> some View {
        let state = spaces.state(server.id)
        Section {
            ForEach(pages) { page in
                SpaceListRow(page: page, badges: badges[page.key] ?? SpaceBadges(), isShown: page.key == shown,
                             onEdit: page.space == nil ? nil : { spaces.editor = SpaceEditorRequest(server: server.id, space: page.space) })
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !editMode.isEditing else { return }
                        spaces.show(page.key)
                        dismiss()
                    }
                    .swipeActions(edge: .trailing) {
                        if let space = page.space {
                            Button("Edit") { spaces.editor = SpaceEditorRequest(server: server.id, space: space) }
                                .tint(.gray)
                        }
                    }
            }
            .onMove { from, to in
                var ids = pages.compactMap { $0.space?.id }
                guard ids.count == pages.count else { return }
                ids.move(fromOffsets: from, toOffset: to)
                Task { await spaces.reorderSpaces(server: server.id, orderedIDs: ids) }
            }
            .moveDisabled(state.supported != true)
            if state.supported == true {
                Button {
                    spaces.editor = SpaceEditorRequest(server: server.id, space: nil)
                } label: {
                    Label("New Space…", systemImage: "plus")
                }
            }
        } header: {
            Label {
                Text(verbatim: server.name)
            } icon: {
                Image(systemName: "desktopcomputer")
            }
        } footer: {
            if state.supported == false {
                Text("This server's codeg has no spaces. Update it to use them; its sessions show as one list.")
            } else if state.supported == nil {
                Text("Its spaces show once it answers.")
            }
        }
    }
}

/// A row of the space list: icon, name, what's working and what waits.
struct SpaceListRow: View {
    let page: SpacePage
    let badges: SpaceBadges
    let isShown: Bool
    var onEdit: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            SpaceIcon(space: page.space, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: page.space?.name ?? String(localized: "All Sessions"))
                    .font(.body.weight(isShown ? .semibold : .regular))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if page.isDefault {
                    Text("Default space")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer(minLength: 8)
            if badges.running > 0 {
                HStack(spacing: 4) {
                    LivePulse().scaleEffect(0.7)
                    Text(verbatim: "\(badges.running)").monospacedDigit()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(badges.running) working"))
            }
            if badges.waiting > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "hand.raised.fill")
                    Text(verbatim: "\(badges.waiting)").monospacedDigit()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.warning)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Theme.warning.opacity(0.14), in: Capsule())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(badges.waiting) waiting for you"))
            }
            if isShown {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .accessibilityLabel(Text("Shown"))
            }
            if let onEdit {
                Button(action: onEdit) {
                    Image(systemName: "info.circle")
                        .font(.body)
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Edit \(page.space?.name ?? "")"))
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - The space editor

/// Create or edit a space: its name, an emoji, its color (the desktop's
/// palette, a custom color, and how strongly the page takes it), and for an
/// existing space other than Default, Delete (which closes its tabs on the
/// computer too).
struct SpaceEditorSheet: View {
    let app: AppModel
    let request: SpaceEditorRequest
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var icon: String
    @State private var color: String?
    @State private var saving = false
    @State private var confirmingDelete = false

    init(app: AppModel, request: SpaceEditorRequest) {
        self.app = app
        self.request = request
        _name = State(initialValue: request.space?.name ?? "")
        _icon = State(initialValue: request.space?.icon ?? "")
        _color = State(initialValue: request.space?.color)
    }

    private var spaces: SpacesModel { app.spaces }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var serverName: String { spaces.server(request.server)?.name ?? "" }
    private var tabCount: Int {
        guard let space = request.space else { return 0 }
        return spaces.state(request.server).tabs[space.id]?.tabs.count ?? 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                    EmojiPickerRow(icon: $icon)
                } footer: {
                    Text("On \(serverName), for every computer and phone using it.")
                }
                Section("Color") {
                    SpaceColorPicker(value: $color)
                }
                Section("Preview") {
                    SpaceEditorPreview(name: trimmedName.isEmpty ? String(localized: "New Space") : trimmedName,
                                       icon: icon, color: color)
                        .listRowInsets(EdgeInsets())
                }
                if let space = request.space, !space.isDefault {
                    Section {
                        Button("Delete Space…", role: .destructive) { confirmingDelete = true }
                    }
                }
            }
            .navigationTitle(request.space == nil ? "New Space" : "Edit Space")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(request.space == nil ? "Create" : "Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(trimmedName.isEmpty || saving)
                }
            }
            .confirmationDialog(
                "Delete “\(request.space?.name ?? "")”?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete Space", role: .destructive) { delete() }
                Button("Cancel", role: .cancel) {}
            } message: {
                if tabCount > 0 {
                    Text("This also closes its \(tabCount) tabs on the computer. The sessions themselves stay.")
                } else {
                    Text("This also closes its tabs on the computer. The sessions themselves stay.")
                }
            }
        }
    }

    private func save() {
        let name = trimmedName
        let icon = self.icon.trimmingCharacters(in: .whitespacesAndNewlines)
        saving = true
        Task {
            if let space = request.space {
                let ok = await spaces.updateSpace(
                    server: request.server, id: space.id,
                    name: name == space.name ? nil : name,
                    color: color == space.color ? nil : (color ?? ""),
                    icon: icon == (space.icon ?? "") ? nil : icon
                )
                saving = false
                if ok { dismiss() }
            } else {
                let made = await spaces.createSpace(server: request.server, name: name, color: color,
                                                    icon: icon.isEmpty ? nil : icon)
                saving = false
                if made != nil {
                    // Closes the editor and, when it came from there, the
                    // space list: the new space shows.
                    spaces.editor = nil
                    spaces.listPresented = false
                }
            }
        }
    }

    private func delete() {
        guard let space = request.space else { return }
        saving = true
        Task {
            let ok = await spaces.deleteSpace(server: request.server, id: space.id)
            saving = false
            if ok { dismiss() }
        }
    }
}

/// The icon field: an emoji keyboard, and a row of quick picks.
struct EmojiPickerRow: View {
    @Binding var icon: String

    static let suggestions = ["🚀", "💼", "🏠", "⚖️", "💰", "🛒", "🧪", "📚", "🎨", "🛠️", "🌐", "🤖", "📈", "❤️"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Icon")
                Spacer()
                EmojiTextField(text: $icon)
                    .frame(width: 64, height: 32)
                if !icon.isEmpty {
                    Button {
                        icon = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textTertiary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("No icon"))
                }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Self.suggestions, id: \.self) { emoji in
                        Button {
                            icon = emoji
                        } label: {
                            Text(verbatim: emoji)
                                .font(.title3)
                                .frame(width: 38, height: 38)
                                .background(icon == emoji ? Theme.accent.opacity(0.18) : Theme.surface,
                                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.vertical, 4)
    }
}

/// A text field that opens on the emoji keyboard and keeps one short icon.
struct EmojiTextField: UIViewRepresentable {
    @Binding var text: String

    final class Field: UITextField {
        override var textInputMode: UITextInputMode? {
            UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
        }
    }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.textAlignment = .center
        field.font = .systemFont(ofSize: 24)
        field.placeholder = "🙂"
        field.borderStyle = .none
        field.backgroundColor = UIColor.secondarySystemFill
        field.layer.cornerRadius = 8
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.accessibilityLabel = String(localized: "Icon")
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        if field.text != text { field.text = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        @objc func changed(_ field: UITextField) {
            // The last character typed replaces the icon: one emoji (or a
            // short word, up to the server's limit).
            let value = field.text ?? ""
            let kept = value.count > 1 && value.allSatisfy({ $0.isEmojiLike }) ? String(value.suffix(1)) : String(value.prefix(8))
            if kept != value { field.text = kept }
            text.wrappedValue = kept
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.resignFirstResponder()
            return true
        }
    }
}

extension Character {
    /// Drawn as an emoji.
    var isEmojiLike: Bool {
        unicodeScalars.contains { $0.properties.isEmojiPresentation }
            || (unicodeScalars.count > 1 && unicodeScalars.contains { $0.properties.isEmoji })
    }
}

/// The color field: no color, the desktop's 18 colors, a custom color (hue,
/// the system color picker, or a hex code), and how strongly the page takes
/// it. The value is the stored color text (``SpaceColors``).
struct SpaceColorPicker: View {
    @Binding var value: String?
    @State private var customOpen = false
    @State private var hexDraft: String?

    private var parsed: SpaceColor? { SpaceColors.parse(value) }
    private var palette: SpacePaletteEntry? { SpaceColors.paletteEntry(of: parsed) }
    private var intensity: SpaceIntensity { parsed?.intensity ?? .default }
    private var showsCustom: Bool { customOpen || (parsed != nil && palette == nil) }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: columns, spacing: 10) {
                swatch(selected: parsed == nil, label: Text("No color")) {
                    Circle().strokeBorder(Theme.textTertiary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                        .overlay(Text(verbatim: "∅").font(.caption).foregroundStyle(Theme.textSecondary))
                } action: {
                    customOpen = false
                    hexDraft = nil
                    value = nil
                }
                ForEach(SpaceColors.palette) { entry in
                    swatch(selected: palette?.id == entry.id, label: Text(LocalizedStringKey(entry.id.capitalized))) {
                        Circle().fill(SpaceRGB(entry.oklch).color)
                    } action: {
                        customOpen = false
                        hexDraft = nil
                        value = SpaceColors.format(spec: SpaceColors.paletteSpec(entry), intensity: intensity)
                    }
                }
                swatch(selected: showsCustom, label: Text("Custom color")) {
                    if showsCustom, let parsed {
                        Circle().fill(SpaceRGB(parsed.oklch).color)
                    } else {
                        Circle().fill(AngularGradient(
                            colors: (0...6).map { SpaceRGB(Oklch(l: 0.7, c: 0.16, h: Double($0) * 60)).color },
                            center: .center))
                    }
                } action: {
                    customOpen = true
                    if parsed == nil || palette != nil {
                        value = SpaceColors.format(spec: SpaceColors.customSpec(hue: parsed?.h ?? 250), intensity: intensity)
                    }
                }
            }
            if showsCustom {
                customControls
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Intensity")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                Picker("Intensity", selection: Binding(
                    get: { intensity },
                    set: { next in if let parsed { value = SpaceColors.format(spec: parsed.spec, intensity: next) } }
                )) {
                    Text("Subtle").tag(SpaceIntensity.subtle)
                    Text("Medium").tag(SpaceIntensity.medium)
                    Text("Vivid").tag(SpaceIntensity.vivid)
                }
                .pickerStyle(.segmented)
                .disabled(parsed == nil)
            }
        }
        .padding(.vertical, 6)
    }

    private func swatch<Content: View>(selected: Bool, label: Text, @ViewBuilder content: () -> Content,
                                       action: @escaping () -> Void) -> some View {
        Button(action: action) {
            content()
                .frame(width: 30, height: 30)
                .overlay {
                    if selected {
                        Circle().strokeBorder(Theme.textPrimary.opacity(0.75), lineWidth: 2)
                            .padding(-4)
                    }
                }
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var customControls: some View {
        let hex = parsed.map { SpaceColors.hex($0.oklch) } ?? "#6b7cff"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Slider(value: Binding(
                    get: { parsed?.h ?? 250 },
                    set: { hue in
                        hexDraft = nil
                        value = SpaceColors.format(spec: SpaceColors.customSpec(hue: hue), intensity: intensity)
                    }
                ), in: 0...359, step: 1)
                .accessibilityLabel(Text("Hue"))
                ColorPicker("Pick a color", selection: Binding(
                    get: { Color(hexString: hex) ?? .blue },
                    set: { picked in
                        hexDraft = nil
                        if let text = Self.hex(of: picked) { setHex(text) }
                    }
                ), supportsOpacity: false)
                .labelsHidden()
            }
            .background(alignment: .center) {
                LinearGradient(colors: (0...12).map { SpaceRGB(Oklch(l: 0.7, c: 0.16, h: Double($0) * 30)).color },
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 4)
                    .clipShape(Capsule())
                    .padding(.trailing, 44)
                    .opacity(0.5)
                    .allowsHitTesting(false)
            }
            HStack {
                Text("Hex")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                TextField("#3b82f6", text: Binding(
                    get: { hexDraft ?? hex },
                    set: { text in
                        hexDraft = text
                        setHex(text)
                    }
                ))
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(maxWidth: 120)
            }
        }
    }

    private func setHex(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SpaceColors.oklch(hex: trimmed) != nil else { return }
        let normalized = (trimmed.hasPrefix("#") ? trimmed : "#" + trimmed).lowercased()
        value = SpaceColors.format(spec: normalized, intensity: intensity)
    }

    private static func hex(of color: Color) -> String? {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        func byte(_ v: CGFloat) -> String { String(format: "%02x", Int((min(1, max(0, v)) * 255).rounded())) }
        return "#" + byte(r) + byte(g) + byte(b)
    }
}

/// A little page wearing the color: the backdrop, a card, the accent.
struct SpaceEditorPreview: View {
    let name: String
    let icon: String
    let color: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.self) private var environment

    var body: some View {
        let parsed = SpaceColors.parse(color)
        let look = SpaceLook.of(parsed, mode: SpaceMode(colorScheme),
                                appBackdrop: SpaceRGB(Theme.bg.resolve(in: environment)),
                                appAccent: SpaceRGB(Theme.accent.resolve(in: environment)))
        let accent = look.accent?.color ?? Theme.accent
        ZStack {
            SpaceBackdrop(look: look)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    let trimmed = icon.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { Text(verbatim: trimmed) }
                    Text(verbatim: name).font(.headline.weight(.bold)).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Image(systemName: "square.and.pencil").foregroundStyle(accent)
                }
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.bgElevated)
                    .frame(height: 44)
                    .overlay(alignment: .leading) {
                        HStack(spacing: 8) {
                            Circle().fill(accent).frame(width: 18, height: 18)
                            Capsule().fill(Theme.textTertiary.opacity(0.5)).frame(width: 120, height: 6)
                        }
                        .padding(.horizontal, 12)
                    }
            }
            .padding(14)
        }
        .frame(height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Move to / Add to Space

/// The spaces of the session's server to move it to (out of the page's
/// space) or add it to.
struct SpacePickerSheet: View {
    let app: AppModel
    let request: SpacePickerRequest
    @Environment(\.dismiss) private var dismiss

    private var spaces: SpacesModel { app.spaces }

    var body: some View {
        let state = spaces.state(request.server)
        let from: Int? = { if case .move(let id) = request.mode { return id } else { return nil } }()
        let choices = state.spaces.filter { $0.id != from }
        let held = SpaceMembership.spaces(holding: request.conversation.id, in: state.tabs)
        NavigationStack {
            List {
                Section {
                    ForEach(choices) { space in
                        Button {
                            pick(space)
                        } label: {
                            HStack(spacing: 12) {
                                SpaceIcon(space: space, size: 22)
                                Text(verbatim: space.name).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                if held.contains(space.id) {
                                    Text("Already there")
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                        }
                        .disabled(held.contains(space.id) && from == nil)
                    }
                } header: {
                    Text(verbatim: spaces.server(request.server)?.name ?? "")
                } footer: {
                    if from != nil {
                        Text("Its tab moves on the computer too.")
                    } else {
                        Text("It opens as a tab in that space on the computer.")
                    }
                }
            }
            .navigationTitle(from == nil ? "Add to Space" : "Move to Space")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .top) {
                Text(verbatim: request.conversation.trimmedTitle ?? String(localized: "Untitled session"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func pick(_ space: SpaceInfo) {
        let request = self.request
        dismiss()
        Task {
            switch request.mode {
            case .move(let from):
                await spaces.move(request.conversation, server: request.server, from: from, to: space.id)
            case .add:
                await spaces.add(request.conversation, server: request.server, to: space.id)
            }
        }
    }
}
