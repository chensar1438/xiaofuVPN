import Foundation
import Darwin

/// Construct a fresh secret for each core launch. The daemon must configure
/// external-controller: 127.0.0.1:<port> and secret: <secret> in its private config.
/// Never expose the controller on a wildcard address or omit authentication.
struct MihomoControllerConfig {
    let port: UInt16
    let secret: String

    init(port: UInt16, secret: String = UUID().uuidString + UUID().uuidString) throws {
        guard port != 0, secret.utf8.count >= 32,
              secret.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" })
        else { throw TrafficError.invalidConfiguration }
        self.port = port
        self.secret = secret
    }

    static func local() throws -> MihomoControllerConfig {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw TrafficError.invalidConfiguration }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        addr.sin_port = 0
        let size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) }
        }
        guard result == 0 else { throw TrafficError.invalidConfiguration }
        var length = size
        let named = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard named == 0 else { throw TrafficError.invalidConfiguration }
        return try MihomoControllerConfig(port: UInt16(bigEndian: addr.sin_port))
    }

    var coreOptions: [String: Any] {
        ["external-controller": "127.0.0.1:\(port)", "secret": secret]
    }
}

enum TrafficError: Error {
    case invalidConfiguration
    case invalidResponse
    case httpStatus(Int)
}

private final class ControllerDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class MihomoControllerClient {
    private let config: MihomoControllerConfig
    private let session: URLSession

    init(config: MihomoControllerConfig, timeout: TimeInterval = 12) {
        self.config = config
        let settings = URLSessionConfiguration.ephemeral
        settings.connectionProxyDictionary = [:]
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.timeoutIntervalForRequest = timeout
        settings.timeoutIntervalForResource = timeout + 3
        session = URLSession(configuration: settings, delegate: ControllerDelegate(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    private func makeRequest(_ path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(config.port)
        components.percentEncodedPath = path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw TrafficError.invalidConfiguration }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + config.secret, forHTTPHeaderField: "Authorization")
        return request
    }

    private func request(_ path: String, query: [URLQueryItem] = [], method: String = "GET",
                         body: [String:Any]? = nil) async throws -> Data {
        var request = try makeRequest(path, query: query)
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw TrafficError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw TrafficError.httpStatus(response.statusCode) }
        guard data.count <= 16 * 1024 * 1024 else { throw TrafficError.invalidResponse }
        return data
    }

    private func get<T: Decodable>(_ type: T.Type, path: String, query: [URLQueryItem] = []) async throws -> T {
        try await JSONDecoder().decode(type, from: request(path, query: query))
    }

    func selectLine(_ name: String) async throws {
        guard name.hasPrefix("line"), name.dropFirst(4).allSatisfy({ $0.isNumber }) else {
            throw TrafficError.invalidConfiguration
        }
        _ = try await request("/proxies/selected", method: "PUT", body: ["name": name])
    }
    func setMode(_ mode: String) async throws {
        guard ["rule", "global", "direct"].contains(mode) else {
            throw TrafficError.invalidConfiguration
        }
        try await patchConfig(["mode": mode])
    }
    func setTunnel(_ enabled: Bool) async throws {
        struct Config: Decodable {
            struct Tun: Decodable { let enable: Bool }
            let tun: Tun
        }
        try await patchConfig(["tun": ["enable": enabled]])
        guard try await get(Config.self, path: "/configs").tun.enable == enabled else {
            throw TrafficError.invalidResponse
        }
    }
    private func patchConfig(_ values: [String:Any]) async throws {
        _ = try await request("/configs", method: "PATCH", body: values)
    }
    func currentMode() async throws -> String {
        struct Mode: Decodable { let mode: String }
        return try await get(Mode.self, path: "/configs").mode.lowercased()
    }

    // The first stream frame contains totals without the potentially large per-connection list.
    func totals() async throws -> TrafficSnapshot {
        let (stream, response) = try await session.bytes(for: makeRequest("/traffic"))
        defer { stream.task.cancel() }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TrafficError.invalidResponse }
        for try await line in stream.lines {
            return try JSONDecoder().decode(TrafficSnapshot.self, from: Data(line.utf8))
        }
        throw TrafficError.invalidResponse
    }

    /// Mihomo performs the network request through the named proxy.
    func delay(proxy: String, url: String, timeoutMS: Int = 5000) async throws -> Int {
        guard !proxy.isEmpty, proxy != ".", proxy != "..",
              let target = URL(string: url), ["http", "https"].contains(target.scheme?.lowercased() ?? ""),
              target.host != nil, (100...10000).contains(timeoutMS),
              let encoded = proxy.addingPercentEncoding(withAllowedCharacters:
                CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_~.")))
        else { throw TrafficError.invalidConfiguration }
        struct Delay: Decodable { let delay: Int }
        let result = try await get(Delay.self, path: "/proxies/" + encoded + "/delay",
                                   query: [URLQueryItem(name: "url", value: url),
                                           URLQueryItem(name: "timeout", value: String(timeoutMS))])
        guard result.delay > 0 else { throw TrafficError.invalidResponse }
        return result.delay
    }
}

struct TrafficSnapshot: Decodable {
    let upTotal: Int64
    let downTotal: Int64
}

struct TrafficReading {
    let uploadPerSecond: Double
    let downloadPerSecond: Double
}

/// Serialize samples through this actor.
actor TrafficMonitor {
    private let client: MihomoControllerClient
    private var previous: TrafficSnapshot?
    private var previousTime: TimeInterval?

    init(client: MihomoControllerClient) { self.client = client }

    func sample() async throws -> TrafficReading {
        let snapshot = try await client.totals()
        return try ingest(snapshot, now: ProcessInfo.processInfo.systemUptime)
    }

    func ingest(_ snapshot: TrafficSnapshot, now: TimeInterval) throws -> TrafficReading {
        // Ignore stale responses from overlapping sample requests.
        guard previousTime == nil || now > previousTime! else { throw TrafficError.invalidResponse }
        let elapsed = previousTime.map { now - $0 } ?? 0
        func rate(_ current: Int64, _ old: Int64?) -> Double {
            guard elapsed > 0, let old, old >= 0, current >= old else { return 0 }
            return Double(current - old) / elapsed
        }
        let reading = TrafficReading(uploadPerSecond: rate(snapshot.upTotal, previous?.upTotal),
                                     downloadPerSecond: rate(snapshot.downTotal, previous?.downTotal))
        previous = snapshot
        previousTime = now
        return reading
    }
}

struct ProxyHealth {
    let name: String
    let latencyMS: Int?
    let jitterMS: Double
    let successRate: Double

    /// Lower is better. Failed probes carry a substantial penalty.
    var score: Double {
        guard let latencyMS, latencyMS > 0, successRate > 0 else { return .infinity }
        return Double(latencyMS) + max(0, jitterMS) * 2 + (1 - min(1, successRate)) * 2000
    }

    // Hold a working route when the improvement is small enough to be noise.
    static func replacement(in samples: [String:ProxyHealth], current: String) -> String? {
        guard let best = samples.filter({ $0.value.score.isFinite }).min(by: {
            $0.value.score == $1.value.score ? $0.key < $1.key : $0.value.score < $1.value.score
        }), best.key != current else { return nil }
        if let old = samples[current], old.score.isFinite,
           old.score - best.value.score < max(20, old.score * 0.10) { return nil }
        return best.key
    }

    static func measure(name: String, attempts: Int,
                        probe: (String) async throws -> Int) async throws -> ProxyHealth {
        guard (1...5).contains(attempts) else { throw TrafficError.invalidConfiguration }
        let primary = "https://www.gstatic.com/generate_204"
        let backup = "https://cp.cloudflare.com/generate_204"
        var values: [Int] = []
        var target = primary
        for _ in 0..<attempts {
            try Task.checkCancellation()
            do { values.append(try await probe(target)) }
            catch {
                try Task.checkCancellation()
                if target == primary {
                    target = backup
                    do { values.append(try await probe(target)) }
                    catch { try Task.checkCancellation() }
                }
            }
        }
        let sorted = values.sorted()
        let median = sorted.isEmpty ? nil : sorted[sorted.count / 2]
        let jitter = median.map { m in
            Double(values.reduce(0) { $0 + abs($1 - m) }) / Double(values.count)
        } ?? 0
        return ProxyHealth(name: name, latencyMS: median, jitterMS: jitter,
                           successRate: Double(values.count) / Double(attempts))
    }
}

extension MihomoControllerClient {
    func health(proxy: String, attempts: Int) async throws -> ProxyHealth {
        try await ProxyHealth.measure(name: proxy, attempts: attempts) { url in
            try await self.delay(proxy: proxy, url: url)
        }
    }
}
