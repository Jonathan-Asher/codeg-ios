import Foundation

/// A server's spaces and their tab sets as last seen, so the pager shows
/// every page at once on the next start (and without a network), then
/// brings them up to date in the background.
struct SavedSpaces: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = SavedSpaces.currentVersion
    /// False: the server has no spaces (an older codeg).
    var supported: Bool
    var spaces: [SpaceInfo]
    /// By space id.
    var tabs: [Int: SpaceTabsSnapshot]
    var savedAt: Date

    init(supported: Bool, spaces: [SpaceInfo], tabs: [Int: SpaceTabsSnapshot], savedAt: Date = Date()) {
        self.supported = supported
        self.spaces = spaces
        self.tabs = tabs
        self.savedAt = savedAt
    }
}

/// `spaces.json` in the server's folder of ``TranscriptCache`` (removed with
/// the server, or when its URL or token changes), written with complete
/// file protection like the rest of the saved session data. Small (a few KB),
/// so it's read synchronously when the pager is made: the first frame
/// already has every page.
final class SpacesCache: @unchecked Sendable {
    static let shared = SpacesCache()
    static let fileName = "spaces.json"

    private let root: URL
    private let files: any SavedFileStore
    private let queue = DispatchQueue(label: "codeg.spaces-cache", qos: .utility)
    private let lock = NSLock()
    private var lastWritten: [String: Data] = [:]

    init(root: URL? = nil, files: any SavedFileStore = ProtectedFiles()) {
        self.root = root ?? TranscriptCache.defaultRoot
        self.files = files
    }

    func file(serverKey: String) -> URL {
        root.appendingPathComponent(serverKey, isDirectory: true).appendingPathComponent(Self.fileName)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// The saved spaces, or nil (none, unreadable, or another version).
    func load(serverKey: String) -> SavedSpaces? {
        let url = file(serverKey: serverKey)
        guard let data = try? Data(contentsOf: url),
              let saved = try? Self.decoder.decode(SavedSpaces.self, from: data),
              saved.version == SavedSpaces.currentVersion else { return nil }
        return saved
    }

    /// Save in the background; the same contents aren't written twice.
    func save(_ saved: SavedSpaces, serverKey: String) {
        var stable = saved
        stable.savedAt = Date(timeIntervalSince1970: 0)
        guard let data = try? Self.encoder.encode(saved),
              let fingerprint = try? Self.encoder.encode(stable) else { return }
        let unchanged = lock.withLock { () -> Bool in
            if lastWritten[serverKey] == fingerprint { return true }
            lastWritten[serverKey] = fingerprint
            return false
        }
        guard !unchanged else { return }
        let url = file(serverKey: serverKey)
        let files = self.files
        queue.async { try? files.write(data, to: url) }
    }

    /// Wait for the writes on their way (tests).
    func flush() {
        queue.sync {}
    }
}
