import UIKit

/// The app's first moments in the background, used to finish a reply. When
/// the app leaves while a session on screen is receiving a turn (Jonathan
/// sent a message and switched away), it holds background time
/// (``BackgroundTime``, about 30 seconds) so the session's socket keeps
/// receiving: the turn's end, its reconcile with the server's copy and the
/// save to the cache all happen then, and the reply is there on return.
/// It lets go once no such session is receiving any more (and their
/// transcripts are saved), when iOS's time runs out, or when the app is back.
///
/// Other parts of the app can call ``appLeft()`` and ``appCameBack()``
/// themselves; ``start()`` follows the app's own background and foreground
/// notifications.
@MainActor
final class ReplyFinishingTime {
    static let shared = ReplyFinishingTime()

    /// The sessions on screen (tests replace it).
    var models: @MainActor () -> [SessionDetailViewModel] = { KeptSessionStores.all.flatMap(\.heldModels) }
    /// How often a turn's end is looked for.
    var poll: Duration = .milliseconds(250)
    /// Begins the background time (tests count it).
    var beginTime: @MainActor (String) -> BackgroundTime = { BackgroundTime(name: $0) }

    /// While held: the sessions it waits for.
    private(set) var waitingFor: [SessionDetailViewModel] = []
    private var watch: Task<Void, Never>?
    private var round = 0
    private var observers: [NSObjectProtocol] = []

    /// Follow the app's background and foreground notifications.
    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                            queue: .main) { _ in
            MainActor.assumeIsolated { ReplyFinishingTime.shared.appLeft() }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil,
                                            queue: .main) { _ in
            MainActor.assumeIsolated { ReplyFinishingTime.shared.appCameBack() }
        })
    }

    /// The app went to the background: hold time while a session on screen
    /// is receiving a turn.
    func appLeft() {
        guard watch == nil else { return }
        let receiving = models().filter(\.isReceivingReply)
        guard !receiving.isEmpty else { return }
        round &+= 1
        let current = round
        let time = beginTime("Finish the reply")
        waitingFor = receiving
        Breadcrumbs.add("reply_finish", "hold \(receiving.count)")
        let poll = self.poll
        watch = Task { [weak self] in
            while !Task.isCancelled, receiving.contains(where: \.isReceivingReply) {
                try? await Task.sleep(for: poll)
            }
            if !Task.isCancelled {
                for model in receiving { await model.saveCacheNow() }
                Breadcrumbs.add("reply_finish", "done")
            }
            time.end()
            guard let self, self.round == current else { return }
            self.watch = nil
            self.waitingFor = []
        }
    }

    /// The app is back: the screens take over.
    func appCameBack() {
        round &+= 1
        watch?.cancel()
        watch = nil
        waitingFor = []
    }
}
