import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// The options sheet of a Pi session whose model list spans seven providers
/// (``PiModelFixtures``), through the same window capture as
/// ``SessionListScreenshotTests``: in `$COMPOSE_SHOTS_DIR`,
/// `model-providers-sheet-*.png` (the sheet's one Model row),
/// `model-providers-list-*.png` (the providers, Mistral's marked),
/// `model-providers-models-*.png` (Mistral's models),
/// `model-providers-search-*.png` ("glm mistral") and
/// `model-providers-search-all-*.png` ("glm 5.3 flash" across providers), in
/// light and dark, and the provider list in Simplified Chinese.
@MainActor
final class ModelProviderScreenshotTests: XCTestCase {
    private var server: MockCodegServer!
    private var options: AgentOptionsModel!

    override func setUp() async throws {
        server = MockCodegServer()
        let model = AgentOptionsModel(client: server.client)
        model.resolveConnection = { "conn-1" }
        let snapshot = PiModelFixtures.snapshot()
        model.loadSnapshot = { snapshot }
        model.prepare(agentType: .pi, workingDir: "/Users/me/codeg")
        options = model
        let loaded = await eventually { model.phase == .loaded && model.snapshot != nil }
        XCTAssertTrue(loaded, "the sheet loads the session's lists")
    }

    override func tearDown() async throws {
        options?.teardown()
        options = nil
        server = nil
    }

    private var context: ModelPickerContext {
        ModelPickerContext(options: options, isBusy: false, cardWaiting: false, close: {})
    }

    private func shoot<Content: View>(_ name: String, chinese: Bool = false,
                                      _ content: @escaping () -> Content) throws {
        for style in Shot.styles {
            try Shot.capture(name, style, in: Shot.composeDirectory) { content() }
        }
        if chinese {
            try Shot.capture("\(name)-zh", .light, in: Shot.composeDirectory) {
                content().environment(\.locale, Locale(identifier: "zh-Hans"))
            }
        }
    }

    func testTheSheetShowsTheModelAsOneRow() throws {
        let option = try XCTUnwrap(context.option("model"))
        XCTAssertEqual(context.picker(for: option)?.currentLabel, "GLM 5.3 · Mistral")
        // The short Thinking list keeps its inline rows.
        let thinking = try XCTUnwrap(context.option("thought_level"))
        XCTAssertNil(context.picker(for: thinking))
        try shoot("model-providers-sheet") {
            AgentOptionsSheet(isBusy: false, cardWaiting: false, options: self.options, newSession: nil, branch: nil)
        }
    }

    func testTheProviderList() throws {
        try shoot("model-providers-list", chinese: true) {
            NavigationStack { ModelProviderListView(optionID: "model", context: self.context) }
        }
    }

    func testOneProvidersModels() throws {
        try shoot("model-providers-models") {
            NavigationStack {
                ModelProviderModelsView(optionID: "model", providerKey: "mistral", context: self.context)
            }
        }
    }

    func testASearch() throws {
        try shoot("model-providers-search") {
            NavigationStack { ModelProviderListView(optionID: "model", context: self.context, query: "glm mistral") }
        }
        try shoot("model-providers-search-all") {
            NavigationStack { ModelProviderListView(optionID: "model", context: self.context, query: "glm 5.3 flash") }
        }
    }
}
