import AppIntents

// The widget's buttons. iOS runs `perform()` in the extension and draws the
// widget again afterwards. None shows up in Shortcuts: each is about the page
// it was drawn on.

/// The arrow: the next question.
struct ShowNextAskIntent: AppIntent {
    static let title: LocalizedStringResource = "Show the next question"
    static let isDiscoverable = false

    @Parameter(title: "Item") var itemID: String

    init() {}
    init(itemID: String) { self.itemID = itemID }

    func perform() async throws -> some IntentResult {
        await AskEngine.shared.show(itemID: itemID)
        return .result()
    }
}

/// The first tap on an option. It asks for the second one and sends nothing.
struct ChooseAnswerIntent: AppIntent {
    static let title: LocalizedStringResource = "Choose an answer"
    static let isDiscoverable = false

    @Parameter(title: "Server") var serverID: String
    @Parameter(title: "Question") var requestID: String
    @Parameter(title: "Option") var optionID: String

    init() {}
    init(serverID: UUID, requestID: String, optionID: String) {
        self.serverID = serverID.uuidString
        self.requestID = requestID
        self.optionID = optionID
    }

    func perform() async throws -> some IntentResult {
        if let server = UUID(uuidString: serverID) {
            await AskEngine.shared.choose(serverID: server, requestID: requestID, optionID: optionID)
        }
        return .result()
    }
}

/// "Back" after the first tap.
struct BackToQuestionIntent: AppIntent {
    static let title: LocalizedStringResource = "Back to the question"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await AskEngine.shared.back()
        return .result()
    }
}

/// The second tap: sends the answer. Needs an unlocked phone.
struct SendAnswerIntent: AppIntent {
    static let title: LocalizedStringResource = "Send the answer"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Server") var serverID: String
    @Parameter(title: "Question") var requestID: String
    @Parameter(title: "Option") var optionID: String

    init() {}
    init(serverID: UUID, requestID: String, optionID: String) {
        self.serverID = serverID.uuidString
        self.requestID = requestID
        self.optionID = optionID
    }

    func perform() async throws -> some IntentResult {
        if let server = UUID(uuidString: serverID) {
            await AskEngine.shared.send(serverID: server, requestID: requestID, optionID: optionID)
        }
        return .result()
    }
}

/// "Try again" when the server didn't answer.
struct RefreshAsksIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh the waiting list"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await AskEngine.shared.refresh()
        return .result()
    }
}
