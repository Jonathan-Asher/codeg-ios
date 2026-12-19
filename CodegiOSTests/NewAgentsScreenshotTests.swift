import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// Settings › Agents › Google Antigravity and Mistral Vibe on the box's real
/// answers (``AgentFixtures``), into `$COMPOSE_SHOTS_DIR`:
/// `agent-antigravity-*.png` (as the box has it), `agent-antigravity-bound-*.png`
/// (bound to a model provider, Turbo on), `agent-antigravity-rtl-*.png` and
/// `agent-mistral-vibe-*.png`.
@MainActor
final class NewAgentsScreenshotTests: XCTestCase {
    /// The box's preflight answer for `agent`, handed to the screen: it asks
    /// through the client's probe session, which doesn't reach the test server.
    private func preflight(_ agent: AgentType) throws -> PreflightResult {
        let json = agent == .mistralVibe ? AgentFixtures.vibePreflight : AgentFixtures.antigravityPreflight
        return try CodegJSON.decoder.decode(PreflightResult.self, from: Data(json.utf8))
    }

    private func detail(_ model: AgentsSettingsModel, _ agent: AgentType, _ server: MockCodegServer) -> some View {
        let answer = try? preflight(agent)
        return NavigationStack {
            AgentDetailView(model: model, agentType: agent, client: server.client, preflight: answer)
        }
    }

    func testAntigravity() async throws {
        let server = AgentsMock.server()
        let model = await AgentsMock.model(server)
        XCTAssertNotNil(model.agent(.antigravity))
        try Shot.shootPages("agent-antigravity", maxPages: 4) { self.detail(model, .antigravity, server) }
        try Shot.shootPages("agent-antigravity-rtl", styles: [.light], maxPages: 4) {
            self.detail(model, .antigravity, server)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "he"))
        }

        let bound = AgentsMock.server(agents: AgentFixtures.boundAntigravity)
        let boundModel = await AgentsMock.model(bound)
        // Read before the capture, as the usage screenshots load their model:
        // a view's own task doesn't finish inside it.
        await boundModel.loadProviderNames()
        XCTAssertEqual(boundModel.providerNames[3], "Example Gateway")
        try Shot.shootPages("agent-antigravity-bound", maxPages: 4) { self.detail(boundModel, .antigravity, bound) }
    }

    func testMistralVibe() async throws {
        let server = AgentsMock.server()
        let model = await AgentsMock.model(server)
        XCTAssertNotNil(model.agent(.mistralVibe))
        try Shot.shootPages("agent-mistral-vibe", maxPages: 4) { self.detail(model, .mistralVibe, server) }
    }
}
