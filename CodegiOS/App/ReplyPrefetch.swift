import UIKit

/// Reads a session's reply while the app is in the background, so the reply
/// is on screen the moment the app is back (codeg `docs/ios-push.md`,
/// "Reply prefetch").
///
/// The app registers with each server with `prefetch` (``isEnabled``). Such
/// a server makes its turn-finished alert to this iPhone a background push
/// as well (`content-available`), and when no alert goes to the iPhone (its
/// notification settings, or "only when away" while Jonathan is at the
/// desk) it sends a silent `prefetch` push instead, for a session an iPhone
/// showed lately. Either way iOS hands the push to the app in the background
/// (`application(_:didReceiveRemoteNotification:fetchCompletionHandler:)`),
/// with about 30 seconds to use, and ``handle(_:appActive:)``:
/// - brings the kept session screen of that session up to date
///   (``SessionDetailViewModel/catchUpInBackground()``): one read of what
///   changed, no socket; a turn still shown running settles from it. This
///   is the usual case: the app was suspended with the session open, and its
///   turns are in memory, readable even while the phone is locked.
/// - otherwise refreshes the session's saved transcript
///   (``TranscriptPrefetcher/refreshCached(_:client:cache:)``), which the
///   screen draws from when it opens. Only while the phone is unlocked: the
///   saved transcripts have complete file protection.
///
/// Anything it can't do is left to the return, as before: an older server
/// sends neither push, a push iOS holds back (Low Power Mode, Background App
/// Refresh off, the app swiped away) never arrives, and a session nothing
/// was kept of is read when it opens. In the foreground it does nothing: the
/// screen's socket and Activity keep up.
@MainActor
final class ReplyPrefetch {
    static let shared = ReplyPrefetch()

    /// The setting (Settings › Notifications), on unless turned off; sent
    /// with the push registration as `prefetch`.
    static let enabledKey = "codeg.push.prefetchReplies"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// The time the work may take: iOS gives a background push about 30
    /// seconds, and the completion handler must be called within them.
    static let budget: Duration = .seconds(20)

    /// The pushes that bring a reply to read.
    nonisolated static func bringsReply(_ payload: PushPayload) -> Bool {
        payload.kind == "turn_finished" || payload.kind == "prefetch"
    }

    /// What a push did.
    enum Outcome: String, Equatable {
        /// A kept session screen has the reply.
        case screen
        /// The session's saved transcript has it.
        case saved
        /// Nothing to do, or nothing could be done.
        case nothing
        /// Out of time.
        case timedOut

        var fetchResult: UIBackgroundFetchResult {
            switch self {
            case .screen, .saved: return .newData
            case .nothing: return .noData
            case .timedOut: return .failed
            }
        }
    }

    // Where the reply can go, and the push's server (tests replace these).
    var stores: @MainActor () -> [SessionModelStore] = { KeptSessionStores.all }
    var cache: TranscriptCache? = .shared
    var protectedDataAvailable: @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable }
    var savedServers: @MainActor () -> [ServerProfile] = { ServerStore.persistedServers() }
    var recordedServerIDs: @MainActor () -> [UUID: String] = { PushServerIndex.serverIDs() }
    var makeClient: @MainActor (ServerProfile) -> CodegClient? = { ServerStore.makeClient(for: $0) }

    /// A push the app got while not in the foreground (or in it: `appActive`).
    func handle(_ payload: PushPayload?, appActive: Bool) async -> Outcome {
        guard !appActive, Self.isEnabled, let payload, Self.bringsReply(payload),
              let conversationID = payload.conversationID
        else { return .nothing }
        let saved = savedServers()
        guard let profileID = PushRouting.serverProfileID(for: payload.serverID, recorded: recordedServerIDs(),
                                                          saved: saved.map(\.id)),
              let profile = saved.first(where: { $0.id == profileID }),
              let client = makeClient(profile)
        else { return .nothing }
        // iOS lets a background push run until its completion handler; the
        // assertion covers the last saves should it end the push's time first.
        let time = BackgroundTime(name: "Read the finished reply")
        defer { time.end() }
        let started = Date()
        let outcome: Outcome
        do {
            outcome = try await NotificationTimeout.run(within: Self.budget) { [self] in
                await catchUp(conversationID, profile: profile, client: client)
            }
        } catch {
            outcome = .timedOut
        }
        let millis = Int(Date().timeIntervalSince(started) * 1000)
        Breadcrumbs.add("reply_prefetch", "\(payload.kind) \(outcome.rawValue) \(millis)ms")
        return outcome
    }

    private func catchUp(_ conversationID: Int, profile: ServerProfile, client: CodegClient) async -> Outcome {
        let endpoint = TranscriptCache.serverKey(for: client)
        let models = stores().compactMap {
            $0.existingModel(server: profile.id, endpoint: endpoint, conversationID: conversationID)
        }
        if !models.isEmpty {
            var caughtUp = false
            for model in models {
                if await model.catchUpInBackground() { caughtUp = true }
            }
            return caughtUp ? .screen : .nothing
        }
        guard let cache, protectedDataAvailable() else { return .nothing }
        return await TranscriptPrefetcher.refreshCached(conversationID, client: client, cache: cache) ? .saved : .nothing
    }
}

/// Every window's ``SessionModelStore``, for work no window owns: a push
/// that arrives in the background (``ReplyPrefetch``), the app leaving with
/// a turn running (``ReplyFinishingTime``).
@MainActor
enum KeptSessionStores {
    private final class Entry {
        weak var store: SessionModelStore?
        init(_ store: SessionModelStore) { self.store = store }
    }

    private static var entries: [Entry] = []

    static func add(_ store: SessionModelStore) {
        entries.removeAll { $0.store == nil }
        entries.append(Entry(store))
    }

    static var all: [SessionModelStore] { entries.compactMap(\.store) }
}
