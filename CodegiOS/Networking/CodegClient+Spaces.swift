import Foundation

/// The server's spaces (codeg fork.278): named, colored tab sets the desktop
/// windows show one at a time. A server that predates them answers
/// `list_spaces` as an unknown command (``APIError/isEndpointMissing``).
extension CodegClient {
    /// Every space in the server's order, Default among them.
    func listSpaces() async throws -> [SpaceInfo] {
        try await postJSON("list_spaces", EmptyBody(), session: Self.readSession)
    }

    /// One space's tab set and its version.
    func listSpaceTabs(spaceId: Int) async throws -> SpaceTabsSnapshot {
        try await postJSON("list_space_tabs", ListSpaceTabsBody(spaceId: spaceId), session: Self.readSession)
    }

    /// Replace a space's tab set when its version is still `expectedVersion`
    /// (compare-and-set). A stale save comes back `accepted: false` with the
    /// set as it is now.
    func saveSpaceTabs(spaceId: Int, tabs: [OpenedTab], expectedVersion: Int,
                       origin: String = SpaceTabEdits.origin) async throws -> SaveTabsOutcome {
        try await postJSON("save_space_tabs",
                           SaveSpaceTabsBody(spaceId: spaceId, tabs: tabs, expectedVersion: expectedVersion,
                                             origin: origin))
    }

    /// Add tabs to the end of a space's set; a session it already has a tab
    /// on is skipped. Not compare-and-set.
    func appendSpaceTabs(spaceId: Int, tabs: [OpenedTab]) async throws -> SpaceTabsSnapshot {
        try await postJSON("append_space_tabs", AppendSpaceTabsBody(spaceId: spaceId, tabs: tabs))
    }

    func createSpace(name: String, color: String?, icon: String?) async throws -> SpaceInfo {
        try await postJSON("create_space", CreateSpaceBody(name: name, color: color, icon: icon))
    }

    /// Change a space: a nil field is left alone, `""` clears a color or icon.
    func updateSpace(id: Int, name: String? = nil, color: String? = nil, icon: String? = nil) async throws -> SpaceInfo {
        try await postJSON("update_space", UpdateSpaceBody(id: id, name: name, color: color, icon: icon))
    }

    /// Store the order and return every space as stored.
    func reorderSpaces(orderedIds: [Int]) async throws -> [SpaceInfo] {
        try await postJSON("reorder_spaces", ReorderSpacesBody(orderedIds: orderedIds))
    }

    /// Delete a space and close its tabs on every client. Default can't be
    /// deleted.
    func deleteSpace(id: Int) async throws -> DeleteSpaceResult {
        try await postJSON("delete_space", SpaceIDBody(id: id))
    }
}
