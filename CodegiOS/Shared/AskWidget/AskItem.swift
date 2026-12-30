import Foundation

// The "Waiting for you" widget (docs/FORK.md, "Home Screen widget").
//
// Everything in Shared/AskWidget is compiled into the app and into the widget
// extension (AskWidget/). The extension shows and answers; the app has it to
// hand over its servers, to refresh the widget, and for the unit tests.

/// One option of a waiting question.
struct AskOption: Codable, Hashable, Sendable {
    /// What the answer carries: the agent's label in full.
    let id: String
    /// What the button says: the label without its "(Recommended)".
    let title: String
    let recommended: Bool

    init(id: String, title: String, recommended: Bool = false) {
        self.id = id
        self.title = title
        self.recommended = recommended
    }
}

/// One item of `list_pending_items` as the widget shows and keeps it.
struct AskItem: Codable, Hashable, Sendable, Identifiable {
    /// The list's own id (`question:<uuid>`).
    let id: String
    /// `permission`, `question` or `plan`.
    let kind: String
    let text: String
    /// The session that asks, by its title or its folder.
    let session: String?
    /// The session to open: the parent of a sub-agent.
    let conversationID: Int
    let askedAt: Date
    let connectionID: String
    /// The question set's id. The server makes a new one for every ask, so an
    /// answer that carries it can't reach another question.
    let requestID: String
    /// The question's id inside its set.
    let questionID: String?
    /// The two options, when the widget can answer; empty when only the app can.
    let options: [AskOption]

    var isAnswerable: Bool { !options.isEmpty }

    func option(_ id: String) -> AskOption? { options.first { $0.id == id } }

    /// The longest label the widget answers with. The second tap shows the
    /// label in full, and this is what fits there.
    static let maxLabel = 60

    init(id: String, kind: String, text: String, session: String?, conversationID: Int, askedAt: Date,
         connectionID: String = "", requestID: String, questionID: String? = nil, options: [AskOption] = []) {
        self.id = id
        self.kind = kind
        self.text = text
        self.session = session
        self.conversationID = conversationID
        self.askedAt = askedAt
        self.connectionID = connectionID
        self.requestID = requestID
        self.questionID = questionID
        self.options = options
    }

    init(_ item: PendingItem) {
        id = item.id
        kind = item.kind
        text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        session = item.displayTitle
        conversationID = item.rootConversationId
        askedAt = item.askedAt
        connectionID = item.connectionId
        requestID = item.requestId
        questionID = item.question?.itemId
        options = Self.answerOptions(item)
    }

    /// The options to offer: exactly two, on a single question with a single
    /// choice. Anything else (more options, several choices, several questions
    /// in one form, free text, a secret, a permission, a plan) opens in the app.
    static func answerOptions(_ item: PendingItem) -> [AskOption] {
        guard item.source == "question", let question = item.question,
              question.count == 1, !question.multiSelect, !question.secret,
              !question.itemId.isEmpty, !item.connectionId.isEmpty, !item.requestId.isEmpty,
              item.options.count == 2 else { return [] }
        let options = item.options.map { option -> AskOption in
            let label = RecommendedLabel.split(option.id)
            return AskOption(id: option.id, title: label.text, recommended: label.recommended)
        }
        let titles = options.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
        // Two buttons that read the same can't be told apart.
        guard titles.allSatisfy({ !$0.isEmpty && $0.count <= maxLabel }), titles[0] != titles[1] else { return [] }
        return options
    }
}

/// "Send it (Recommended)": the marker agents put at the end of the option
/// they would pick.
enum RecommendedLabel {
    static func split(_ label: String) -> (text: String, recommended: Bool) {
        let marker = #"\s*\(recommended\)\s*$"#
        guard let range = label.range(of: marker, options: [.regularExpression, .caseInsensitive]) else {
            return (label, false)
        }
        let text = label[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? (label, false) : (text, true)
    }
}
