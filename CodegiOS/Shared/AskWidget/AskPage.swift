import Foundation

/// What the widget shows at one moment.
enum AskPage: Equatable, Sendable {
    /// Something waits.
    case ask(Ask)
    case nothing(Nothing)
    case problem(Problem)

    struct Ask: Equatable, Sendable {
        var item: AskItem
        var serverID: UUID
        /// 1 is the oldest.
        var position: Int
        var total: Int
        /// The item the arrow goes to, when there is another.
        var nextID: String?
        /// The option of the first tap, waiting for the second.
        var chosen: AskOption?
        /// The server's name, when there are several.
        var serverName: String?
        var notice: AskMemory.Outcome?
        /// What is wrong with the list this comes from.
        var warning: Warning?
    }

    enum Warning: Equatable, Sendable {
        /// The last read failed.
        case unreachable(server: String)
        /// iOS hasn't refreshed the widget for long.
        case old(since: Date)
    }

    struct Nothing: Equatable, Sendable {
        var serverName: String?
        var checkedAt: Date
        var isOld: Bool
        var notice: AskMemory.Outcome?
        /// The state of the work, when the server has it.
        var status: AskStatus?
        /// How old that is, once it is old.
        var statusHours: Int?
    }

    enum Problem: Equatable, Sendable {
        /// The app hasn't shared its servers yet.
        case openApp
        case noServer
        case locked
        case signedOut(server: String)
        case unreachable(server: String)
        case tooOld(server: String)
        case refused(server: String)
    }

    static func make(_ memory: AskMemory, servers loaded: AskServersStore.Loaded, now: Date) -> AskPage {
        let servers: AskServers
        switch loaded {
        case .locked: return .problem(.locked)
        case .none: return .problem(.openApp)
        case .servers(let saved): servers = saved
        }
        guard let server = servers.current else { return .problem(.noServer) }
        let name = AskServers.name(of: server)

        switch memory.failure {
        case .signedOut: return .problem(.signedOut(server: name))
        case .tooOld: return .problem(.tooOld(server: name))
        case .refused: return .problem(.refused(server: name))
        case .unreachable, .none: break
        }

        let items = memory.items(of: server.id)
        guard let list = memory.list, list.serverID == server.id, memory.failure == nil || !items.isEmpty else {
            return .problem(.unreachable(server: name))
        }
        let isOld = now.timeIntervalSince(list.fetchedAt) >= AskMemory.listIsOld
        let notice = memory.notice.flatMap {
            now.timeIntervalSince($0.at) < AskMemory.noticeHolds ? $0.outcome : nil
        }
        let shownName = servers.servers.count > 1 ? name : nil

        guard let index = memory.shownIndex(in: items) else {
            var nothing = Nothing(serverName: shownName, checkedAt: list.fetchedAt, isOld: isOld, notice: notice)
            // What became of the last answer has the page to itself, and so
            // has a list too old to say that nothing waits.
            if notice == nil, !isOld, let status = memory.status, status.serverID == server.id {
                nothing.status = status.value
                let age = now.timeIntervalSince(status.value.asOf)
                if age >= AskStatus.isOldAfter { nothing.statusHours = Int(age / 3600) }
            }
            return .nothing(nothing)
        }
        let item = items[index]
        var chosen: AskOption?
        if let choice = memory.choice, choice.serverID == server.id, choice.requestID == item.requestID,
           now.timeIntervalSince(choice.at) < AskMemory.choiceHolds {
            chosen = item.option(choice.optionID)
        }
        var warning: Warning?
        if memory.failure != nil {
            warning = .unreachable(server: name)
        } else if isOld {
            warning = .old(since: list.fetchedAt)
        }
        return .ask(Ask(
            item: item, serverID: server.id, position: index + 1, total: items.count,
            nextID: items.count > 1 ? items[(index + 1) % items.count].id : nil,
            chosen: chosen, serverName: shownName, notice: notice, warning: warning))
    }

    /// The pages from `now` on, each with the moment it starts: iOS shows them
    /// without waking the widget, so a first tap runs out, "Answered: …" goes
    /// away and an old list says so on time.
    static func upcoming(_ memory: AskMemory, servers: AskServersStore.Loaded, now: Date) -> [(date: Date, page: AskPage)] {
        var moments = [
            memory.choice?.at.addingTimeInterval(AskMemory.choiceHolds),
            memory.notice?.at.addingTimeInterval(AskMemory.noticeHolds),
            memory.list?.fetchedAt.addingTimeInterval(AskMemory.listIsOld),
            memory.status?.value.asOf.addingTimeInterval(AskStatus.isOldAfter),
        ].compactMap { $0 }.filter { $0 > now }
        moments.sort()
        var pages = [(date: now, page: make(memory, servers: servers, now: now))]
        for moment in moments {
            let page = make(memory, servers: servers, now: moment)
            if page != pages[pages.count - 1].page { pages.append((moment, page)) }
        }
        return pages
    }

    /// When to ask iOS for the next refresh. A question's push refreshes the
    /// widget sooner, but not in the seconds after a tap, whose render reads
    /// nothing (`asIs`): then it looks again in a minute.
    static func nextRefresh(_ memory: AskMemory, now: Date, asIs: Bool = false) -> Date {
        if asIs { return now.addingTimeInterval(60) }
        if memory.failure != nil || memory.list == nil { return now.addingTimeInterval(10 * 60) }
        let due = (memory.list?.fetchedAt ?? now).addingTimeInterval(30 * 60)
        return max(due, now.addingTimeInterval(60))
    }
}

/// The widget's links into the app: `codegplus://waiting/<session>?server=<saved server's id>`.
enum AskLink {
    static let host = "waiting"

    static func url(conversationID: Int, serverID: UUID, scheme: String = AskLink.scheme) -> URL? {
        var link = URLComponents()
        link.scheme = scheme
        link.host = host
        link.path = "/\(conversationID)"
        link.queryItems = [URLQueryItem(name: "server", value: serverID.uuidString)]
        return link.url
    }

    /// The app's front page.
    static var app: URL? { URL(string: "\(scheme)://tab/chats") }

    static func parse(_ url: URL) -> (serverID: UUID, conversationID: Int)? {
        guard let link = URLComponents(url: url, resolvingAgainstBaseURL: false),
              link.host?.lowercased() == host,
              let conversationID = Int(link.path.dropFirst()), conversationID > 0,
              let server = link.queryItems?.first(where: { $0.name == "server" })?.value,
              let serverID = UUID(uuidString: server) else { return nil }
        return (serverID, conversationID)
    }

    /// The app's own scheme, which the extension has in its Info.plist too.
    static let scheme = ((Bundle.main.object(forInfoDictionaryKey: "CodegURLScheme") as? String) ?? "codegplus")
        .lowercased()
}
