import Foundation

/// The widget's work: reading the list, and what its buttons do. The buttons
/// only change ``AskMemory``; the page follows from it on the render iOS makes
/// after every tap. ``send(serverID:requestID:optionID:)`` is the one that
/// talks to an agent.
actor AskEngine {
    static let shared = AskEngine()

    private let store: AskMemoryStore
    private let servers: @Sendable () -> AskServersStore.Loaded
    private let service: @Sendable (ServerProfile) -> AskService?
    private let now: @Sendable () -> Date
    /// Answers on their way, by question.
    private var sending: Set<String> = []

    init(store: AskMemoryStore = AskMemoryStore(),
         servers: @escaping @Sendable () -> AskServersStore.Loaded = { AskServersStore.load() },
         service: @escaping @Sendable (ServerProfile) -> AskService? = {
             AskHTTPService(server: $0, token: Keychain.token(for: $0.id))
         },
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.servers = servers
        self.service = service
        self.now = now
    }

    // MARK: - Rendering

    struct Timeline {
        var pages: [(date: Date, page: AskPage)]
        var refreshAt: Date
    }

    /// Read the list (unless a tap just changed the page) and say what to show.
    func timeline() async -> Timeline {
        let loaded = servers()
        var asIs = false
        if case .servers(let saved) = loaded, let server = saved.current {
            asIs = store.update { memory -> Bool in
                memory.keepOnly(server.id)
                return memory.list != nil && (memory.renderAsIsUntil ?? .distantPast) > now()
            }
            if !asIs { await read(server) }
        }
        let memory = store.load()
        return Timeline(pages: AskPage.upcoming(memory, servers: loaded, now: now()),
                        refreshAt: AskPage.nextRefresh(memory, now: now(), asIs: asIs))
    }

    /// What the last read said, without a request.
    func lastPage() -> AskPage {
        AskPage.make(store.load(), servers: servers(), now: now())
    }

    private func read(_ server: ServerProfile) async {
        do {
            guard let service = service(server) else { throw AskFailure.signedOut }
            let items = try await service.waiting()
            let waits = store.update { memory -> Bool in
                memory.received(items, from: server.id, at: now())
                return !memory.items(of: server.id).isEmpty
            }
            // A question comes first: only without one is there time for this.
            if !waits { await readStatus(server, service) }
        } catch {
            store.update { $0.failure = AskMemory.Reason(error) }
        }
    }

    /// The work status. One that can't be read leaves the last one, which says
    /// how old it is.
    private func readStatus(_ server: ServerProfile, _ service: AskService) async {
        do {
            let answer = try await service.workStatus()
            store.update { memory in
                if let status = answer.status {
                    memory.status = AskMemory.Status(serverID: server.id, value: status)
                } else if !answer.configured {
                    memory.status = nil
                }
            }
        } catch AskFailure.tooOld {
            store.update { $0.status = nil }
        } catch {}
    }

    // MARK: - Buttons

    /// The arrow.
    func show(itemID: String) {
        store.update { memory in
            memory.shownID = itemID
            memory.choice = nil
            memory.notice = nil
            renderAsIs(&memory)
        }
    }

    /// The first tap on an option. Sends nothing.
    func choose(serverID: UUID, requestID: String, optionID: String) {
        store.update { memory in
            guard let item = memory.items(of: serverID).first(where: { $0.requestID == requestID }),
                  item.option(optionID) != nil else { return }
            memory.shownID = item.id
            memory.choice = AskMemory.Choice(serverID: serverID, requestID: requestID, optionID: optionID, at: now())
            memory.notice = nil
            renderAsIs(&memory)
        }
    }

    /// "Back" after the first tap. Sends nothing.
    func back() {
        store.update { memory in
            memory.choice = nil
            renderAsIs(&memory)
        }
    }

    /// "Try again": the next render reads the list.
    func refresh() {
        store.update { $0.renderAsIsUntil = nil }
    }

    /// The second tap: send the answer, if this very question still waits.
    ///
    /// The server answers "OK" also for a question that is already closed
    /// (the first answer wins), so the list is read right before, to tell
    /// "handled elsewhere", and right after, to tell that it was taken.
    func send(serverID: UUID, requestID: String, optionID: String) async {
        let memory = store.load()
        // A second tap on a button that did its work, or is doing it.
        guard !memory.answered.contains(requestID), !sending.contains(requestID) else { return }
        guard let choice = memory.choice, choice.serverID == serverID, choice.requestID == requestID,
              choice.optionID == optionID,
              // A little longer than the page shows it, for a tap at the last moment.
              now().timeIntervalSince(choice.at) < AskMemory.choiceHolds + 30,
              let shown = memory.items(of: serverID).first(where: { $0.requestID == requestID }),
              let option = shown.option(optionID) else {
            back()
            return
        }
        // The second half of a double tap: the page stays and waits for a real one.
        guard now().timeIntervalSince(choice.at) >= AskMemory.choiceSettles else {
            store.update { renderAsIs(&$0) }
            return
        }
        guard case .servers(let saved) = servers(), let server = saved.server(serverID),
              let service = service(server) else {
            finish(.notSent(.signedOut), requestID: requestID)
            return
        }
        sending.insert(requestID)
        defer { sending.remove(requestID) }

        let before: [AskItem]
        do {
            before = try await service.waiting()
        } catch {
            finish(.notSent(AskMemory.Reason(error)), requestID: requestID)
            return
        }
        guard let waiting = before.first(where: { $0.requestID == requestID }) else {
            finish(.handledElsewhere, requestID: requestID, list: before, serverID: serverID)
            return
        }
        // The answer goes to what was on the screen, or not at all.
        guard waiting.questionID == shown.questionID, waiting.text == shown.text, waiting.options == shown.options else {
            finish(.notSent(.refused), requestID: requestID, list: before, serverID: serverID)
            return
        }

        var failure: AskMemory.Reason?
        do {
            try await service.answer(waiting, with: option)
        } catch {
            failure = AskMemory.Reason(error)
        }
        let after = try? await service.waiting()
        let stillWaits = after?.contains { $0.requestID == requestID }

        let outcome: AskMemory.Outcome
        switch (failure, stillWaits) {
        case (nil, .some(true)): outcome = .notSent(.refused)
        case (nil, _): outcome = .answered(option.title)
        case (.some(let reason), .some(true)): outcome = .notSent(reason)
        // The request broke off, or something on the way gave an error of its
        // own: the server may have taken it.
        case (.unreachable, _), (.refused, _): outcome = .unsure
        case (.some(let reason), _): outcome = .notSent(reason)
        }
        finish(outcome, requestID: requestID, list: after ?? before, serverID: serverID)
    }

    /// Note what became of an answer, and which question comes next.
    private func finish(_ outcome: AskMemory.Outcome, requestID: String, list: [AskItem]? = nil, serverID: UUID? = nil) {
        store.update { memory in
            let earlier = memory.list?.items ?? []
            memory.choice = nil
            memory.notice = AskMemory.Notice(outcome: outcome, at: now())
            if let list, let serverID {
                var items = list
                switch outcome {
                case .answered, .unsure:
                    // Gone, or not to be asked again before it was looked at.
                    items.removeAll { $0.requestID == requestID }
                case .handledElsewhere, .notSent:
                    break
                }
                memory.received(items, from: serverID, at: now())
                if !items.contains(where: { $0.requestID == requestID }),
                   let index = earlier.firstIndex(where: { $0.requestID == requestID }) {
                    // The one that came after it, not the oldest again.
                    let later = Set(earlier[(index + 1)...].map(\.id))
                    memory.shownID = items.first { later.contains($0.id) }?.id
                }
            }
            if case .answered = outcome { memory.markAnswered(requestID) }
            renderAsIs(&memory)
        }
    }

    /// The render right after a tap uses what is there.
    private func renderAsIs(_ memory: inout AskMemory) {
        memory.renderAsIsUntil = now().addingTimeInterval(3)
    }
}
