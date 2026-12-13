import XCTest
@testable import Codeg

/// What a space page lists (its tabs' sessions in tab order, pinned tabs
/// first, files and settings tabs left out), which sessions no space holds
/// (the Default page's lower part), where a waiting item shows, and the
/// marks a space carries.
final class SpaceContentTests: XCTestCase {
    private func summary(_ id: Int, folder: Int = 1, status: String = "completed", turnState: String? = nil) -> ConversationSummary {
        var object: [String: Any] = [
            "id": id, "folder_id": folder, "title": "Session \(id)", "agent_type": "claude_code",
            "status": status, "message_count": 3, "created_at": "2026-12-01T08:00:00Z",
            "updated_at": "2026-12-01T09:00:00Z",
        ]
        object["turn_state"] = turnState ?? NSNull()
        let data = try! JSONSerialization.data(withJSONObject: object)
        return try! CodegJSON.decoder.decode(ConversationSummary.self, from: data)
    }

    private func tab(_ conversation: Int?, position: Int, anchored: Bool = false, active: Bool = false) -> OpenedTab {
        OpenedTab(id: 100 + position, folderId: 1, conversationId: conversation, agentType: .claudeCode,
                  position: position, isActive: active, isPinned: true, isAnchored: anchored)
    }

    private func byID(_ ids: [Int]) -> [Int: ConversationSummary] {
        Dictionary(uniqueKeysWithValues: ids.map { ($0, summary($0)) })
    }

    func testTabsListInStripOrderWithPinnedTabsFirst() {
        let tabs = [
            tab(30, position: 3), tab(10, position: 0, anchored: true), tab(20, position: 1),
            tab(nil, position: 2), tab(40, position: 4, anchored: true),
        ]
        let content = SpacePageContent.make(tabs: tabs, conversations: byID([10, 20, 30, 40]))
        XCTAssertEqual(content.pinned.map(\.id), [10, 40])
        XCTAssertEqual(content.tabs.map(\.id), [20, 30])
        XCTAssertEqual(content.skipped, 1, "a file or settings tab")
        XCTAssertEqual(content.missing, 0)
        XCTAssertEqual(content.all.map(\.id), [10, 40, 20, 30])
    }

    func testATabOnASessionTheListLacksIsMissingAndADuplicateShowsOnce() {
        let tabs = [tab(10, position: 0), tab(99, position: 1), tab(10, position: 2)]
        let content = SpacePageContent.make(tabs: tabs, conversations: byID([10]))
        XCTAssertEqual(content.tabs.map(\.id), [10])
        XCTAssertEqual(content.missing, 1)
        XCTAssertFalse(content.isEmpty)
        XCTAssertTrue(SpacePageContent.make(tabs: [], conversations: byID([10])).isEmpty)
    }

    func testTheDefaultPageAlsoListsEverySessionNoSpaceHolds() {
        let defaultSpace = SpaceInfo(id: 1, name: "Default", sortOrder: 2, isDefault: true)
        let work = SpaceInfo(id: 5, name: "Work", sortOrder: 0)
        let tabs: [Int: SpaceTabsSnapshot] = [
            1: SpaceTabsSnapshot(version: 3, tabs: [tab(10, position: 0)]),
            5: SpaceTabsSnapshot(version: 8, tabs: [tab(20, position: 0), tab(nil, position: 1)]),
        ]
        XCTAssertEqual(SpaceMembership.sessionsInAnySpace(tabs), [10, 20])
        XCTAssertEqual(SpaceMembership.sessionIDs(page: defaultSpace, tabs: tabs, allSessions: [10, 20, 30, 40]),
                       [10, 30, 40])
        XCTAssertEqual(SpaceMembership.sessionIDs(page: work, tabs: tabs, allSessions: [10, 20, 30, 40]), [20])
        XCTAssertEqual(SpaceMembership.spaces(holding: 20, in: tabs), [5])
        XCTAssertEqual(SpaceMembership.spaces(holding: 30, in: tabs), [])
    }

    func testAWaitingItemShowsWhereItsSessionIsOrOnTheDefaultPage() {
        let defaultSpace = SpaceInfo(id: 1, name: "Default", sortOrder: 2, isDefault: true)
        let work = SpaceInfo(id: 5, name: "Work", sortOrder: 0)
        let home = SpaceInfo(id: 6, name: "Home", sortOrder: 1)
        let tabs: [Int: SpaceTabsSnapshot] = [
            5: SpaceTabsSnapshot(version: 1, tabs: [tab(20, position: 0)]),
            6: SpaceTabsSnapshot(version: 1, tabs: [tab(20, position: 0), tab(21, position: 1)]),
        ]
        XCTAssertTrue(SpaceMembership.shows(item: 20, on: work, tabs: tabs))
        XCTAssertTrue(SpaceMembership.shows(item: 20, on: home, tabs: tabs), "in two spaces: both")
        XCTAssertFalse(SpaceMembership.shows(item: 20, on: defaultSpace, tabs: tabs))
        XCTAssertTrue(SpaceMembership.shows(item: 77, on: defaultSpace, tabs: tabs), "in no space: Default")
        XCTAssertFalse(SpaceMembership.shows(item: 77, on: work, tabs: tabs))
    }

    func testASpaceCountsItsWorkingSessionsAndTheOnesWaitingForYou() {
        let sessions = [
            summary(1, status: "in_progress", turnState: "running"),
            summary(2, status: "in_progress", turnState: "running"),
            summary(3),
            summary(4),
        ]
        let badges = SpaceBadges.of(sessions, attention: { $0 == 2 ? "permission" : nil }, waitingRoots: [4])
        XCTAssertEqual(badges.running, 1, "the one asking for permission isn't counted as working")
        XCTAssertEqual(badges.waiting, 2, "one by attention, one by a waiting item")
        XCTAssertTrue(badges.hasWaiting)
        XCTAssertEqual(SpaceBadges.of([summary(3)], attention: { _ in nil }), SpaceBadges())
    }
}
