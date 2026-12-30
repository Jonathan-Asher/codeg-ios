import Foundation

// In a file of its own: the widget extension answers questions too.

/// One question's answer: the per-question id plus the chosen option label
/// strings (a free-text "Other" entry is appended verbatim). Encode-only; the
/// request encoder keeps keys camelCase, matching the server's `questionId`.
struct QuestionAnswerItem: Encodable, Sendable {
    let questionId: String
    let labels: [String]
}

/// The full reply to a `question_request`. `declined == true` (with empty
/// `answers`) dismisses the prompt and lets the agent use its own judgment.
struct QuestionAnswer: Encodable, Sendable {
    var answers: [QuestionAnswerItem]
    var declined: Bool

    static let dismissed = QuestionAnswer(answers: [], declined: true)
}
