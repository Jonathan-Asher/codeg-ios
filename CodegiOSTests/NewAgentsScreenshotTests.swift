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
    private func detail(_ model: AgentsSettingsModel, _ agent: AgentType, _ server: MockCodegServer) -> some View {
        NavigationStack {
            AgentDetailView(model: model, agentType: agent, client: server.client)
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
        try Shot.shootPages("agent-antigravity-bound", maxPages: 4) { self.detail(boundModel, .antigravity, bound) }
    }

    func testMistralVibe() async throws {
        let server = AgentsMock.server()
        let model = await AgentsMock.model(server)
        XCTAssertNotNil(model.agent(.mistralVibe))
        try Shot.shootPages("agent-mistral-vibe", maxPages: 4) { self.detail(model, .mistralVibe, server) }
    }
}
