import Foundation
import Security

/// The saved servers as the app hands them to the widget: which there are,
/// where, and which one is selected. Without the tokens: the widget reads
/// those from the app's own keychain items (``Keychain``).
struct AskServers: Codable, Equatable, Sendable {
    var servers: [ServerProfile]
    var selectedID: UUID?

    init(servers: [ServerProfile], selectedID: UUID?) {
        self.servers = servers
        self.selectedID = selectedID
    }

    /// The server the widget is about: the one selected in the app, else the
    /// first (what the app selects itself).
    var current: ServerProfile? {
        servers.first { $0.id == selectedID } ?? servers.first
    }

    func server(_ id: UUID) -> ServerProfile? { servers.first { $0.id == id } }

    /// The server's name, for messages: its address when it has none.
    static func name(of server: ServerProfile) -> String {
        let name = server.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? server.displayHost : name
    }
}

/// Where the app leaves ``AskServers`` for the widget: one keychain item in
/// the app's own access group. The widget extension's entitlements name that
/// group, so there is no App Group, nothing to move, and the sign-ins saved by
/// earlier versions are readable as they are.
enum AskServersStore {
    private static let service = "com.codeg.ios.widget-servers"
    private static let account = "servers"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// Returns false when it could not be stored.
    @discardableResult
    static func save(_ servers: AskServers) -> Bool {
        guard let data = try? JSONEncoder().encode(servers) else { return false }
        // Readable while the phone is locked, as the tokens are: the widget
        // refreshes then too.
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        var status = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        }
        return status == errSecSuccess
    }

    /// Save, and draw the widget again when that changed something.
    static func share(_ servers: AskServers) {
        guard load() != .servers(servers), save(servers) else { return }
        AskWidgetRefresh.now()
    }

    enum Loaded: Equatable {
        case servers(AskServers)
        /// The app has not left any yet: not opened since it has a widget.
        case none
        /// The keychain can't be read now (before the first unlock).
        case locked
    }

    static func load() -> Loaded {
        var result: AnyObject?
        let find = query.merging([
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
        ]) { $1 }
        let status = SecItemCopyMatching(find as CFDictionary, &result)
        if status == errSecInteractionNotAllowed { return .locked }
        guard status == errSecSuccess, let data = result as? Data,
              let servers = try? JSONDecoder().decode(AskServers.self, from: data) else { return .none }
        return .servers(servers)
    }
}
