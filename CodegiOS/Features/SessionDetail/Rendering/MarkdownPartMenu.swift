import SwiftUI
import UIKit

// The long-press menu of a reply's parts (`MarkdownDocument.copyChoices`):
// it lifts the part under the finger and copies it, or the list, the section
// or the text it is in.
//
// This is UIKit's context menu rather than SwiftUI's `.contextMenu`, because
// the transcript is a `List`: a `.contextMenu` inside a row becomes the menu
// of the whole row, which lifts all of the reply and shows the first menu in
// it wherever the finger is.

/// Where the parts of a text are, in the text's own coordinates, for finding
/// the one under a press. Not observed: writing to it redraws nothing.
final class MarkdownPartFrames {
    static let space = NamedCoordinateSpace.named("markdown-parts")

    fileprivate var frames: [Int: CGRect] = [:]

    /// The part at `point`, or the nearest one when it is between two.
    func part(at point: CGPoint) -> Int? {
        let reach = Theme.Typography.blockSpacing / 2
        return frames
            .map { (part: $0.key, distance: max($0.value.minY - point.y, point.y - $0.value.maxY, 0), frame: $0.value) }
            .filter { $0.distance <= reach && $0.frame.minX <= point.x && point.x <= $0.frame.maxX }
            .min { ($0.distance, $0.part) < ($1.distance, $1.part) }?.part
    }
}

extension View {
    /// Notes where part `part` of a text is, for its long-press menu, and
    /// gives VoiceOver the menu's Copy. Nothing without `menu`.
    func markdownPart(_ part: Int, of document: MarkdownDocument, in frames: MarkdownPartFrames?) -> some View {
        modifier(MarkdownPartModifier(part: part, document: document, frames: frames))
    }
}

private struct MarkdownPartModifier: ViewModifier {
    private struct Place: Equatable {
        let part: Int
        let frame: CGRect
    }

    let part: Int
    let document: MarkdownDocument
    let frames: MarkdownPartFrames?

    func body(content: Content) -> some View {
        if let frames {
            content
                .onGeometryChange(for: Place.self) { [part] geometry in
                    Place(part: part, frame: geometry.frame(in: MarkdownPartFrames.space))
                } action: { place in
                    frames.frames[place.part] = place.frame
                }
                .accessibilityAction(named: Text("Copy")) { [part, document] in
                    UIPasteboard.general.string = document.copyChoices(for: part).part
                }
        } else {
            content
        }
    }
}

/// The menu, as the background of the text whose parts `frames` has.
struct MarkdownPartMenu: UIViewRepresentable {
    let document: MarkdownDocument
    let frames: MarkdownPartFrames

    func makeUIView(context: Context) -> MarkdownPartMenuView { MarkdownPartMenuView() }

    func updateUIView(_ view: MarkdownPartMenuView, context: Context) {
        view.document = document
        view.frames = frames
        view.selectText = context.environment.selectText
        view.openURL = context.environment.openURL
        view.locale = context.environment.locale
        view.attach()
    }

    static func dismantleUIView(_ view: MarkdownPartMenuView, coordinator: ()) {
        view.detach()
    }
}

/// Lies behind the text and takes no touches. The menu's interaction is on
/// the row around it (`pressArea`), so it sees every press on the text while
/// taps on links and buttons go where they always did.
final class MarkdownPartMenuView: UIView, UIContextMenuInteractionDelegate {
    var document: MarkdownDocument?
    var frames: MarkdownPartFrames?
    var selectText: SelectTextAction?
    var openURL: OpenURLAction?
    var locale = Locale.autoupdatingCurrent

    private lazy var interaction = UIContextMenuInteraction(delegate: self)
    private weak var area: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: - The view that takes the press

    /// The outermost view inside the scroll view: the list's cell, or the
    /// scrolled content.
    private var pressArea: UIView? {
        guard window != nil, var view = superview else { return nil }
        while let parent = view.superview, !(parent is UIScrollView), !(parent is UIWindow) { view = parent }
        return view
    }

    func attach() {
        let wanted = pressArea
        guard wanted !== area else { return }
        detach()
        wanted?.addInteraction(interaction)
        area = wanted
    }

    func detach() {
        area?.removeInteraction(interaction)
        area = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        attach()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        attach()
    }

    // MARK: - The menu

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let area, isDescendant(of: area), let document,
              let part = frames?.part(at: convert(location, from: area)), document.parts.indices.contains(part)
        else { return nil }
        return UIContextMenuConfiguration(identifier: part as NSNumber, previewProvider: nil) { [weak self] _ in
            self?.menu(for: part, of: document)
        }
    }

    private func menu(for part: Int, of document: MarkdownDocument) -> UIMenu {
        let copies = document.copyChoices(for: part)
        var actions: [UIAction] = []
        func add(_ title: String.LocalizationValue, _ symbol: String, copying text: String?) {
            guard let text, !text.isEmpty else { return }
            actions.append(action(title, symbol) { UIPasteboard.general.string = text })
        }
        add("Copy", "doc.on.doc", copying: copies.part)
        add("Copy List", "list.bullet", copying: copies.list)
        add("Copy Section", "text.alignleft", copying: copies.section)
        add("Copy Whole Message", "text.bubble", copying: copies.message)
        if let selectText {
            actions.append(action("Select Text", "selection.pin.in.out") { [openURL] in
                selectText(.markdown(document.raw), openURL: openURL)
            })
        }
        return UIMenu(children: actions)
    }

    /// An entry in the app's own language, which may not be the phone's.
    private func action(_ title: String.LocalizationValue, _ symbol: String,
                        perform: @escaping () -> Void) -> UIAction {
        let title = String(localized: LocalizedStringResource(title, locale: locale))
        return UIAction(title: title, image: UIImage(systemName: symbol)) { _ in perform() }
    }

    // MARK: - The lifted part

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview(of: identifier)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview(of: identifier)
    }

    /// A picture of the part on a card, over its place in the text.
    private func preview(of identifier: any NSCopying) -> UITargetedPreview? {
        guard let part = (identifier as? NSNumber)?.intValue, let frame = frames?.frames[part],
              let area, area.window != nil, isDescendant(of: area) else { return nil }
        let place = convert(frame, to: area)
        guard place.width > 0, place.height > 0,
              let picture = area.resizableSnapshotView(from: place, afterScreenUpdates: false, withCapInsets: .zero)
        else { return nil }
        let margin = CGSize(width: 8, height: 6)
        let card = UIView(frame: CGRect(x: 0, y: 0, width: place.width + 2 * margin.width,
                                        height: place.height + 2 * margin.height))
        picture.frame = CGRect(origin: CGPoint(x: margin.width, y: margin.height), size: place.size)
        card.addSubview(picture)
        let parameters = UIPreviewParameters()
        // The menu is drawn in a window of the system's, which has the phone's
        // light or dark; the picture of the text has the app's.
        parameters.backgroundColor = UIColor(Theme.bgElevated).resolvedColor(with: area.traitCollection)
        parameters.visiblePath = UIBezierPath(roundedRect: card.bounds, cornerRadius: Theme.Radius.sm)
        return UITargetedPreview(view: card, parameters: parameters,
                                 target: UIPreviewTarget(container: area, center: CGPoint(x: place.midX, y: place.midY)))
    }
}
