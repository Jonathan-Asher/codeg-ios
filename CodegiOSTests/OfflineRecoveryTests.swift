import XCTest
@testable import Codeg

/// A running turn on screen through a dead zone (1.3.23), against a mock
/// codeg server, scripted event sockets and a network monitor fed by hand:
/// no reconnect is attempted without a network, one goes the moment it is
/// back, and a socket that won't come back keeps trying instead of failing the
/// turn after about 24 seconds. The pace of the attempts is in
/// ``SocketRaceTests``.
@MainActor
final class OfflineRecoveryTests: XCTestCase {
    private var server: MockCodegServer!
    private var models: [SessionDetailViewModel] = []
    private let wifi = NetworkPath(status: .satisfied, interfaces: ["wifi"])
    private let noNetwork = NetworkPath(status: .unsatisfied)

    /// Flips what a route answers from inside a test.
    private final class Switch: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isOn: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    override func setUp() async throws {
        server = MockCodegServer()
        OutboxStore.rootOverride = FileManager.default.temporaryDirectory
            .appendingPathComponent("outbox-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        models.forEach { $0.teardown() }
        models = []
        server = nil
        if let root = OutboxStore.rootOverride { try? FileManager.default.removeItem(at: root) }
        OutboxStore.rootOverride = nil
    }

    private func prompting(_ text: String) -> ScriptedStream.Script {
        .attach(Fixtures.snapshot(status: "prompting", liveText: text))
    }

    /// A screen on a session whose turn runs on the server, attached.
    private func openRunningTurn(_ factory: StreamFactory, monitor: ConnectivityMonitor,
                                 status: LinkStatus? = nil) async -> SessionDetailViewModel {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail(turnState: "running")) }
        server.on("acp_find_connection_for_conversation") { _ in .body(Fixtures.connectionInfo) }
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in factory.make() },
                                           connectivity: monitor, linkStatus: status)
        models.append(model)
        await model.load()
        let live = await eventually { model.isInFlight }
        XCTAssertTrue(live)
        return model
    }

    // MARK: - A dead zone

    func testARunningTurnWaitsOutADeadZoneAndCarriesOnWhenTheNetworkIsBack() async throws {
        let monitor = ConnectivityMonitor(source: nil)
        monitor.apply(wifi)
        let status = LinkStatus(connectivity: monitor)
        let factory = StreamFactory([prompting("Reading the logs")],
                                    fallback: prompting("Reading the logs and the config"))
        let model = await openRunningTurn(factory, monitor: monitor, status: status)

        // The phone loses its network, and with it the socket.
        monitor.apply(noNetwork)
        factory.opened[0].drop("The network connection was lost.")
        try await Task.sleep(for: .milliseconds(1_500))
        XCTAssertEqual(factory.opened.count, 1, "no attempt without a network")
        XCTAssertTrue(model.isInFlight, "the turn stays on screen")
        XCTAssertEqual(model.activity, .working)
        XCTAssertNil(model.notice)
        XCTAssertNil(model.liveTurn?.errorMessage)
        XCTAssertTrue(status.inputs.down, "the capsule says so")

        // Back: the socket goes at once and picks the turn up again.
        monitor.apply(wifi)
        let reattached = await eventually { factory.opened.count == 2 && !status.inputs.down }
        XCTAssertTrue(reattached)
        XCTAssertEqual(factory.opened[1].attachedConnections, ["conn-1"])
        XCTAssertTrue(model.isInFlight)
        XCTAssertNil(model.liveTurn?.errorMessage)
    }

    func testLosingTheNetworkEndsTheAttemptsUnderWay() async throws {
        let monitor = ConnectivityMonitor(source: nil)
        monitor.apply(wifi)
        let factory = StreamFactory([prompting("Reading the logs"), .silent],
                                    fallback: prompting("Reading the logs and the config"))
        let model = await openRunningTurn(factory, monitor: monitor)
        factory.opened[0].drop("The network connection was lost.")
        let trying = await eventually { factory.opened.count == 2 }
        XCTAssertTrue(trying)
        XCTAssertTrue(factory.opened[1].isRetrying)

        monitor.apply(noNetwork)
        XCTAssertTrue(factory.opened[1].isClosed)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(factory.opened.count, 2)
        XCTAssertTrue(model.isInFlight)

        monitor.apply(wifi)
        XCTAssertEqual(factory.opened.count, 3, "back: at once")
        // Another network while it tries: an attempt at once, on the same stream.
        monitor.apply(NetworkPath(status: .satisfied, interfaces: ["cellular"]))
        XCTAssertEqual(factory.opened[2].linkChecks, 1)
        XCTAssertEqual(factory.opened.count, 3)
    }

    func testASocketThatWontComeBackKeepsTryingInsteadOfFailingTheTurn() async throws {
        let monitor = ConnectivityMonitor(source: nil)
        monitor.apply(wifi)
        let drops = Array(repeating: ScriptedStream.Script.dropOnAttach("Could not connect to the server."),
                          count: 12)
        let factory = StreamFactory([prompting("Reading the logs")] + drops,
                                    fallback: prompting("Reading the logs and the config"))
        let model = await openRunningTurn(factory, monitor: monitor)
        model.reconnectTiming = .quick

        // The network is there but the server isn't: the transcript can't be read either.
        let serverDown = Switch()
        server.on("get_folder_conversation") { _ in
            serverDown.isOn ? .fail(.cannotConnectToHost) : .body(Fixtures.detail(turnState: "running"))
        }
        serverDown.isOn = true
        let readsBefore = server.calls("get_folder_conversation").count
        factory.opened[0].drop("The network connection was lost.")

        // After a while the server is asked, and the socket goes on trying
        // with the turn still on screen.
        let asked = await eventually(timeout: 10) {
            factory.opened.count >= 10 && self.server.calls("get_folder_conversation").count > readsBefore
        }
        XCTAssertTrue(asked, "the server was asked whether the turn ended")
        XCTAssertTrue(model.isInFlight, "the turn isn't failed")
        XCTAssertNil(model.liveTurn?.errorMessage)
        XCTAssertNotEqual(model.sendState, .error(SessionDetailViewModel.lostConnectionMessage))

        // The server comes back: the next try attaches and the turn carries on.
        serverDown.isOn = false
        let attached = await eventually(timeout: 10) {
            factory.opened.count == 14 && factory.opened.last?.isClosed == false
        }
        XCTAssertTrue(attached)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(factory.opened.count, 14, "attached: no more tries")
        XCTAssertTrue(model.isInFlight)
        XCTAssertNil(model.liveTurn?.errorMessage)
    }

    func testAConnectionTheServerLetGoStillFailsTheTurnAfterAWhile() async throws {
        let monitor = ConnectivityMonitor(source: nil)
        monitor.apply(wifi)
        let factory = StreamFactory([prompting("Reading the logs")], fallback: .silent)
        let model = await openRunningTurn(factory, monitor: monitor)
        model.reconnectTiming = .quick
        // The server answers, without a reply in the transcript and without
        // the connection: it let the agent go.
        server.on("acp_get_session_snapshot") { _ in .body("null") }

        factory.opened[0].drop("The network connection was lost.")
        let failed = await eventually(timeout: 10) {
            model.sendState == .error(SessionDetailViewModel.lostConnectionMessage)
        }
        XCTAssertTrue(failed)
        XCTAssertEqual(model.liveTurn?.errorMessage, SessionDetailViewModel.lostConnectionMessage,
                       "the partial reply stays, with why it stopped")
        XCTAssertFalse(model.isInFlight)
    }
}
