import Foundation
import Security
import CryptoKit

enum SubscriptionError: Error {
    case invalidURL, unsafeRedirect, response(Int), tooLarge, invalidText, keychain(OSStatus), missing
}

struct StoredNode: Codable, Identifiable {
    var id: String
    var name: String
    var configuration: Data

    var dictionary: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: configuration)) as? [String: Any]
    }

    init(_ fields: [String: Any]) throws {
        name = fields["name"] as? String ?? "线路"
        configuration = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        var identity = fields
        identity.removeValue(forKey: "name")
        let bytes = try JSONSerialization.data(withJSONObject: identity, options: [.sortedKeys])
        id = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

struct SubscriptionProfile: Codable, Identifiable {
    var id = UUID()
    var name: String
    var source: String?
    var nodes: [StoredNode]
    var updated = Date()
    var favorites: Set<String> = []
    var refreshHours: Int? = nil
}

struct RouteHealth: Codable {
    var latency: Double?
    var failures = 0
}

enum RoutePolicy: String, Codable {
    case manual, fastest, failover
}

enum RoutingMode: String, Codable, CaseIterable, Identifiable {
    case rule, global, direct
    var id: Self { self }
}

struct SubscriptionState: Codable {
    var profiles: [SubscriptionProfile] = []
    var policy: RoutePolicy = .manual
    var selectedNodeID: String?
    var health: [String: RouteHealth] = [:]
    var splitRouting: Bool? = nil
    var routingMode: RoutingMode? = nil
    var autoCheckUpdates: Bool? = nil
    var skippedUpdateVersion: String? = nil
    var lastUpdateCheck: Date? = nil
    // nil denotes legacy/all profiles; an empty set deliberately disables all.
    var candidateProfileIDs: Set<UUID>? = nil

    var effectiveRoutingMode: RoutingMode {
        if let routingMode { return routingMode }
        return (splitRouting ?? true) ? .rule : .global
    }

    var enabledCandidateProfileIDs: Set<UUID> {
        let live = Set(profiles.map(\.id))
        return candidateProfileIDs.map { $0.intersection(live) } ?? live
    }
}

// One request, with bounded decoded response size and same-origin HTTPS redirects only.
private final class SubscriptionDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let origin: URL
    private var redirects = 0
    private var body = Data()
    private var failure: Error?
    private var continuation: CheckedContinuation<Data, Error>?
    private var session: URLSession?

    init(url: URL) { origin = url }

    private func sameOrigin(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.user == nil && url.password == nil &&
        url.host?.lowercased() == origin.host?.lowercased() && (url.port ?? 443) == (origin.port ?? 443)
    }

    func start() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCache = nil
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 30
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            self.session = session
            var request = URLRequest(url: origin)
            request.setValue("clash.meta/1.19.35", forHTTPHeaderField: "User-Agent")
            session.dataTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= 3, let url = request.url, sameOrigin(url) else {
            failure = SubscriptionError.unsafeRedirect
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            failure = SubscriptionError.invalidText
            completionHandler(.cancel); return
        }
        guard (200..<300).contains(http.statusCode) else {
            if failure == nil { failure = SubscriptionError.response(http.statusCode) }
            completionHandler(.cancel); return
        }
        guard response.expectedContentLength <= 2_000_000 else {
            failure = SubscriptionError.tooLarge
            completionHandler(.cancel); return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= 2_000_000 - body.count else {
            failure = SubscriptionError.tooLarge
            dataTask.cancel(); return
        }
        body.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let pending = continuation
        continuation = nil
        if let error = failure ?? error { pending?.resume(throwing: error) }
        else { pending?.resume(returning: body) }
        session.finishTasksAndInvalidate()
        self.session = nil
    }
}

actor SubscriptionStore {
    private let service: String
    private let volatile: Bool
    private var state: SubscriptionState

    // Use a distinct service per app. Call once at startup; errors are surfaced to the caller.
    init(service: String = "local.xiaofu.subscriptions", volatile: Bool = false) throws {
        self.service = service
        self.volatile = volatile
        if volatile { state = SubscriptionState(); return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "state",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { state = SubscriptionState() }
        else {
            guard status == errSecSuccess else { throw SubscriptionError.keychain(status) }
            guard let data = result as? Data else { throw SubscriptionError.invalidText }
            state = try JSONDecoder().decode(SubscriptionState.self, from: data)
        }
    }

    private func save(_ next: SubscriptionState) throws {
        if volatile { state = next; return }
        let data = try JSONEncoder().encode(next)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "state"
        ]
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var entry = query
            entry[kSecValueData as String] = data
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(entry as CFDictionary, nil)
            guard added == errSecSuccess else { throw SubscriptionError.keychain(added) }
        } else if status != errSecSuccess { throw SubscriptionError.keychain(status) }
        state = next
    }

    func snapshot() -> SubscriptionState { state }

    // UI: read snapshot().enabledCandidateProfileIDs, then replace the selection.
    // Explicit selections exclude subsequently imported profiles until enabled.
    func setCandidateProfiles(_ ids: Set<UUID>) throws {
        let live = Set(state.profiles.map(\.id))
        guard ids.isSubset(of: live) else { throw SubscriptionError.missing }
        var next = state
        next.candidateProfileIDs = ids
        try save(next)
    }

    func setCandidateProfile(_ id: UUID, enabled: Bool) throws {
        guard state.profiles.contains(where: { $0.id == id }) else { throw SubscriptionError.missing }
        var ids = state.enabledCandidateProfileIDs
        if enabled { ids.insert(id) } else { ids.remove(id) }
        try setCandidateProfiles(ids)
    }

    // Restore automatic inclusion of existing and future profiles.
    func useAllCandidateProfiles() throws {
        var next = state
        next.candidateProfileIDs = nil
        try save(next)
    }

    private func validatedURL(_ text: String) throws -> URL {
        guard text.utf8.count <= 8192, !text.contains("\\"),
              text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              var c = URLComponents(string: text), c.scheme?.lowercased() == "https",
              let host = c.host, !host.isEmpty, c.user == nil, c.password == nil,
              c.port.map({ (1...65535).contains($0) }) ?? true else { throw SubscriptionError.invalidURL }
        c.fragment = nil
        guard let url = c.url else { throw SubscriptionError.invalidURL }
        return url
    }

    private func parse(_ text: String, filename: String?) throws -> [StoredNode] {
        guard text.utf8.count <= 2_000_000 else { throw SubscriptionError.tooLarge }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isWG = clean.components(separatedBy: .newlines).contains {
            $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("[interface]")
        }
        let fields: [[String: Any]]
        if isWG {
            let name = filename.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "WireGuard"
            fields = [try parseWireGuard(clean, name: name)]
        } else { fields = try parseNodes(clean) }
        var seen = Set<String>()
        let nodes = try fields.map { try StoredNode($0) }.filter { seen.insert($0.id).inserted }
        guard !nodes.isEmpty else { throw SubscriptionError.invalidText }
        return nodes
    }

    // Import local text, including WireGuard. For a file, read at most 2 MB via importFile.
    @discardableResult
    func importText(_ text: String, name: String, filename: String? = nil) throws -> SubscriptionProfile {
        let profile = SubscriptionProfile(name: name, nodes: try parse(text, filename: filename))
        var next = state
        next.profiles.append(profile)
        try save(next)
        return profile
    }

    @discardableResult
    func importFile(_ url: URL, name: String) throws -> SubscriptionProfile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let part = try handle.read(upToCount: 65536), !part.isEmpty {
            guard part.count <= 2_000_000 - data.count else { throw SubscriptionError.tooLarge }
            data.append(part)
        }
        guard let text = String(data: data, encoding: .utf8) else { throw SubscriptionError.invalidText }
        return try importText(text, name: name, filename: url.lastPathComponent)
    }

    @discardableResult
    func addSubscription(_ address: String, name: String) async throws -> SubscriptionProfile {
        let url = try validatedURL(address.trimmingCharacters(in: .whitespacesAndNewlines))
        let data = try await SubscriptionDownload(url: url).start()
        guard let text = String(data: data, encoding: .utf8) else { throw SubscriptionError.invalidText }
        let profile = SubscriptionProfile(name: name, source: url.absoluteString, nodes: try parse(text, filename: nil))
        var next = state
        next.profiles.append(profile)
        try save(next)
        return profile
    }

    // Failed downloads/parses preserve the previous profile. Recheck after suspension.
    func update(_ id: UUID) async throws {
        guard let profile = state.profiles.first(where: { $0.id == id }), let source = profile.source else {
            throw SubscriptionError.missing
        }
        let url = try validatedURL(source)
        let data = try await SubscriptionDownload(url: url).start()
        guard let text = String(data: data, encoding: .utf8) else { throw SubscriptionError.invalidText }
        let nodes = try parse(text, filename: nil)
        var next = state
        guard let index = next.profiles.firstIndex(where: { $0.id == id && $0.source == source }) else {
            throw SubscriptionError.missing
        }
        next.profiles[index].nodes = nodes
        next.profiles[index].updated = Date()
        next.profiles[index].favorites.formIntersection(Set(nodes.map(\.id)))
        try save(next)
    }

    func setRoutingMode(_ mode: RoutingMode) throws {
        var next = state
        next.routingMode = mode
        next.splitRouting = (mode == .rule)
        try save(next)
    }
    func rename(_ id: UUID, name: String) throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80 else { throw SubscriptionError.invalidText }
        var next = state
        guard let index = next.profiles.firstIndex(where: { $0.id == id }) else { throw SubscriptionError.missing }
        next.profiles[index].name = clean
        try save(next)
    }
    func updatePreferences(autoCheck: Bool? = nil,
                           skippedVersion: String?? = nil, lastCheck: Date? = nil) throws {
        var next = state
        if let autoCheck { next.autoCheckUpdates = autoCheck }
        if let skippedVersion { next.skippedUpdateVersion = skippedVersion }
        if let lastCheck { next.lastUpdateCheck = lastCheck }
        try save(next)
    }
    func setRefresh(_ hours: Int, for id: UUID) throws {
        guard [0,6,12,24].contains(hours) else { throw SubscriptionError.invalidText }
        var next = state
        guard let index = next.profiles.firstIndex(where: { $0.id == id }) else { throw SubscriptionError.missing }
        next.profiles[index].refreshHours = hours
        try save(next)
    }
    func remove(_ id: UUID) throws {
        var next = state
        next.profiles.removeAll { $0.id == id }
        next.candidateProfileIDs?.remove(id)
        let live = Set(next.profiles.flatMap { $0.nodes.map(\.id) })
        next.health = next.health.filter { live.contains($0.key) }
        if let selected = next.selectedNodeID, !live.contains(selected) { next.selectedNodeID = nil }
        try save(next)
    }

    func favorite(_ nodeID: String, in profileID: UUID, enabled: Bool) throws {
        var next = state
        guard let i = next.profiles.firstIndex(where: { $0.id == profileID }),
              next.profiles[i].nodes.contains(where: { $0.id == nodeID }) else { throw SubscriptionError.missing }
        if enabled { next.profiles[i].favorites.insert(nodeID) }
        else { next.profiles[i].favorites.remove(nodeID) }
        try save(next)
    }

    func select(_ nodeID: String?, policy: RoutePolicy) throws {
        var next = state
        if let id = nodeID, !next.profiles.contains(where: { $0.nodes.contains(where: { $0.id == id }) }) {
            throw SubscriptionError.missing
        }
        next.selectedNodeID = nodeID
        next.policy = policy
        try save(next)
    }

    func recordMany(_ results: [String:Double]) throws {
        var next = state
        let live = Set(next.profiles.flatMap { $0.nodes.map(\.id) })
        for (id, ms) in results where live.contains(id) {
            var health = next.health[id] ?? RouteHealth()
            if ms.isFinite && ms >= 0 {
                health.latency = ms
                health.failures = 0
            } else {
                health.latency = nil
                health.failures = min(health.failures + 1, 1000)
            }
            next.health[id] = health
        }
        try save(next)
    }
}
