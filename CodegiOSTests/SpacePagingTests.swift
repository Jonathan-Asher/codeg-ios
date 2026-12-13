import XCTest
@testable import Codeg

/// The Sessions pager's pages (their order, a server without spaces, where a
/// page that's gone leads) and its swipe (the desktop's 35% / flick rule).
final class SpacePagingTests: XCTestCase {
    private let box = ServerProfile(id: UUID(), name: "Box", urlString: "http://box:3080")
    private let mac = ServerProfile(id: UUID(), name: "Mac", urlString: "http://mac:3080")

    private func space(_ id: Int, _ name: String, order: Int, isDefault: Bool = false) -> SpaceInfo {
        SpaceInfo(id: id, name: name, sortOrder: order, isDefault: isDefault)
    }

    // MARK: - Pages

    func testPagesFollowTheServersThenEachServersOwnOrder() {
        let info: [UUID: ServerSpacesInfo] = [
            box.id: ServerSpacesInfo(supported: true, spaces: [
                space(1, "Default", order: 6, isDefault: true), space(5, "Legalix", order: 0),
                space(3, "Ecom", order: 1), space(9, "Tie B", order: 2), space(8, "Tie A", order: 2),
            ]),
            mac.id: ServerSpacesInfo(supported: true, spaces: [
                space(1, "Default", order: 0, isDefault: true), space(2, "Web agents", order: 1),
            ]),
        ]
        let pages = SpacePaging.pages(servers: [box, mac]) { info[$0] }
        XCTAssertEqual(pages.map(\.title), ["Legalix", "Ecom", "Tie A", "Tie B", "Default", "Default", "Web agents"])
        XCTAssertEqual(pages.map(\.server.id), [box.id, box.id, box.id, box.id, box.id, mac.id, mac.id])
        XCTAssertTrue(pages[4].isDefault)
        // Same space id on two servers: two pages.
        XCTAssertNotEqual(pages[4].key, pages[5].key)
    }

    func testAServerWithoutSpacesOrNotKnownYetHasOnePageWithItsList() {
        let info: [UUID: ServerSpacesInfo] = [box.id: ServerSpacesInfo(supported: false)]
        let pages = SpacePaging.pages(servers: [box, mac]) { info[$0] }
        XCTAssertEqual(pages.count, 2)
        XCTAssertTrue(pages.allSatisfy(\.isList))
        XCTAssertEqual(pages.map(\.title), ["Box", "Mac"])
        XCTAssertEqual(pages[0].key, SpacePageKey(server: box.id, space: nil))
    }

    func testAPageThatIsGoneLeadsToItsServersDefaultThenFirstPage() {
        let info: [UUID: ServerSpacesInfo] = [
            box.id: ServerSpacesInfo(supported: true, spaces: [space(1, "Default", order: 1, isDefault: true),
                                                                space(5, "Legalix", order: 0)]),
        ]
        let pages = SpacePaging.pages(servers: [box, mac]) { info[$0] }
        // The list page of a server whose spaces just loaded: its Default.
        XCTAssertEqual(SpacePaging.resolve(SpacePageKey(server: box.id, space: nil), in: pages),
                       SpacePageKey(server: box.id, space: 1))
        // A deleted space: its server's Default.
        XCTAssertEqual(SpacePaging.resolve(SpacePageKey(server: box.id, space: 42), in: pages),
                       SpacePageKey(server: box.id, space: 1))
        // A server that's gone: the first page.
        XCTAssertEqual(SpacePaging.resolve(SpacePageKey(server: UUID(), space: 1), in: pages), pages.first?.key)
        XCTAssertEqual(SpacePaging.resolve(nil, in: pages), pages.first?.key)
        // Still there: itself.
        XCTAssertEqual(SpacePaging.resolve(SpacePageKey(server: box.id, space: 5), in: pages),
                       SpacePageKey(server: box.id, space: 5))
    }

    func testComingToAServerLandsOnTheSpaceItShowedLastElseItsDefault() {
        let info: [UUID: ServerSpacesInfo] = [
            box.id: ServerSpacesInfo(supported: true, spaces: [space(1, "Default", order: 1, isDefault: true),
                                                                space(5, "Legalix", order: 0)]),
        ]
        let pages = SpacePaging.pages(servers: [box, mac]) { info[$0] }
        XCTAssertEqual(SpacePaging.landing(server: box.id, remembered: SpacePageKey(server: box.id, space: 5), in: pages),
                       SpacePageKey(server: box.id, space: 5))
        XCTAssertEqual(SpacePaging.landing(server: box.id, remembered: nil, in: pages),
                       SpacePageKey(server: box.id, space: 1))
        XCTAssertEqual(SpacePaging.landing(server: box.id, remembered: SpacePageKey(server: mac.id, space: nil), in: pages),
                       SpacePageKey(server: box.id, space: 1), "another server's page is no memory of this one")
        XCTAssertEqual(SpacePaging.landing(server: mac.id, remembered: nil, in: pages),
                       SpacePageKey(server: mac.id, space: nil))
    }

    func testTheKeyIsRememberedAsJSON() throws {
        let key = SpacePageKey(server: box.id, space: 7)
        let back = try JSONDecoder().decode(SpacePageKey.self, from: JSONEncoder().encode(key))
        XCTAssertEqual(back, key)
    }

    // MARK: - The swipe

    private let width = 400.0

    func testALiftPast35PercentGoesOnAndShortOfItSpringsBack() {
        XCTAssertEqual(SpaceSwipe.target(start: 2, offset: 800 + 141, width: width, velocity: 0, count: 5), 3)
        XCTAssertEqual(SpaceSwipe.target(start: 2, offset: 800 + 139, width: width, velocity: 0, count: 5), 2)
        XCTAssertEqual(SpaceSwipe.target(start: 2, offset: 800 - 141, width: width, velocity: 0, count: 5), 1)
        XCTAssertEqual(SpaceSwipe.target(start: 2, offset: 800 - 100, width: width, velocity: 0, count: 5), 2)
    }

    func testAFlickGoesOnFromAShortDragButNotFromATwitch() {
        // 10% of the way at 0.6 pt/ms: on.
        XCTAssertEqual(SpaceSwipe.target(start: 1, offset: 400 + 40, width: width, velocity: 0.6, count: 4), 2)
        XCTAssertEqual(SpaceSwipe.target(start: 1, offset: 400 - 40, width: width, velocity: -0.6, count: 4), 0)
        // Too slow: back.
        XCTAssertEqual(SpaceSwipe.target(start: 1, offset: 400 + 40, width: width, velocity: 0.3, count: 4), 1)
        // Under 4% of the width: a twitch, back.
        XCTAssertEqual(SpaceSwipe.target(start: 1, offset: 400 + 10, width: width, velocity: 2, count: 4), 1)
    }

    func testFarButFlickedBackSpringsBack() {
        XCTAssertEqual(SpaceSwipe.target(start: 1, offset: 400 + 200, width: width, velocity: -0.8, count: 4), 1)
        XCTAssertEqual(SpaceSwipe.target(start: 1, offset: 400 + 200, width: width, velocity: -0.2, count: 4), 2)
    }

    func testTheEndsAlwaysSpringBack() {
        XCTAssertEqual(SpaceSwipe.target(start: 0, offset: -60, width: width, velocity: -1, count: 3), 0)
        XCTAssertEqual(SpaceSwipe.target(start: 2, offset: 800 + 90, width: width, velocity: 1, count: 3), 2)
        XCTAssertEqual(SpaceSwipe.target(start: 0, offset: 0, width: width, velocity: 0, count: 1), 0)
    }

    func testADragPastAWholePageDecidesFromThePageItIsLeaving() {
        // From 0 dragged to 1.5 pages: leaving page 1, half way → page 2.
        XCTAssertEqual(SpaceSwipe.target(start: 0, offset: 600, width: width, velocity: 0, count: 5), 2)
        // To 1.2 pages: page 1.
        XCTAssertEqual(SpaceSwipe.target(start: 0, offset: 480, width: width, velocity: 0, count: 5), 1)
    }

    func testVelocityIsTheRecentTravelAndNoneAfterARest() {
        let samples = [
            SpaceSwipe.Sample(at: 0, offset: 0),
            SpaceSwipe.Sample(at: 100, offset: 10),
            SpaceSwipe.Sample(at: 150, offset: 40),
            SpaceSwipe.Sample(at: 190, offset: 80),
        ]
        // The last 90 ms: 100…190, 70 pt.
        XCTAssertEqual(SpaceSwipe.velocity(samples, at: 195), 70.0 / 90.0, accuracy: 1e-9)
        XCTAssertEqual(SpaceSwipe.velocity(samples, at: 190 + 61), 0, "the finger rested before lifting")
        XCTAssertEqual(SpaceSwipe.velocity([SpaceSwipe.Sample(at: 0, offset: 0)], at: 1), 0)
    }

    func testTheTrackerSnapsToTheNearestPageWithoutADrag() {
        let tracker = SpaceSwipeTracker()
        XCTAssertEqual(tracker.target(width: width, count: 4, proposed: 790, fallbackStart: 0), 2)
        XCTAssertEqual(tracker.target(width: width, count: 4, proposed: 5000, fallbackStart: 0), 3)
        tracker.began(offset: 400, width: width)
        tracker.moved(offset: 400 + 160)
        XCTAssertEqual(tracker.target(width: width, count: 4, proposed: 420, fallbackStart: 1), 2,
                       "40% of the way: on, whatever the scroll view proposed")
        tracker.ended()
        XCTAssertEqual(tracker.target(width: width, count: 4, proposed: 420, fallbackStart: 1), 1)
    }
}
