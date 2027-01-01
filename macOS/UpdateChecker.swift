import Foundation

struct UpdateInfo: Equatable {
    let version: String
    let tag: String
    let title: String
    let notes: String
    let releaseURL: URL
    let assetURL: URL?
    let assetName: String?
}

enum UpdateError: Error {
    case invalidURL, unsafeRedirect, httpStatus(Int), invalidResponse, tooLarge, noInstaller
}

private struct GitHubAsset: Decodable {
    let name: String
    let browser_download_url: String
    let size: Int?
}

private struct GitHubRelease: Decodable {
    let tag_name: String
    let name: String?
    let body: String?
    let html_url: String
    let draft: Bool?
    let prerelease: Bool?
    let assets: [GitHubAsset]?
}

enum UpdateChecker {
    static let defaultEndpoint = "https://api.github.com/repos/chensar1438/xiaofuVPN/releases?per_page=10"
    static let defaultReleasesPage = "https://github.com/chensar1438/xiaofuVPN/releases"

    static func normalizedVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["mac-v", "macos-v", "mac-", "macos-", "v", "V"] {
            if s.lowercased().hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
                break
            }
        }
        return s
    }

    static func versionParts(_ raw: String) -> [Int]? {
        let core = normalizedVersion(raw).split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
        let parts = core.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty, parts.count == core.split(separator: ".").count else { return nil }
        return parts
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = versionParts(candidate), let b = versionParts(current) else { return false }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    static func validatedHTTPS(_ text: String) throws -> URL {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.utf8.count <= 4096, !clean.contains("\\"),
              clean.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              var c = URLComponents(string: clean),
              c.scheme?.lowercased() == "https",
              let host = c.host, !host.isEmpty,
              c.user == nil, c.password == nil,
              c.port.map({ (1...65535).contains($0) }) ?? true else { throw UpdateError.invalidURL }
        c.fragment = nil
        guard let url = c.url else { throw UpdateError.invalidURL }
        return url
    }

    static func parseReleases(from data: Data, currentVersion: String) throws -> UpdateInfo? {
        let decoder = JSONDecoder()
        let releases: [GitHubRelease]
        if let list = try? decoder.decode([GitHubRelease].self, from: data) {
            releases = list
        } else if let single = try? decoder.decode(GitHubRelease.self, from: data) {
            releases = [single]
        } else {
            throw UpdateError.invalidResponse
        }

        let candidates = releases.filter { $0.draft != true && $0.prerelease != true }
        // Prefer macOS-tagged releases or releases with a .dmg / macOS asset.
        func isMacAsset(_ asset: GitHubAsset) -> Bool {
            let lower = asset.name.lowercased()
            return lower.hasSuffix(".dmg") ||
                ((lower.contains("mac") || lower.contains("darwin") || lower.contains("arm64")) && lower.hasSuffix(".zip"))
        }
        func isMacRelease(_ rel: GitHubRelease) -> Bool {
            rel.tag_name.lowercased().hasPrefix("mac") ||
                (rel.assets ?? []).contains(where: isMacAsset)
        }

        let macReleases = candidates.filter(isMacRelease)
        let best = macReleases.compactMap { rel -> (GitHubRelease, String)? in
            let ver = normalizedVersion(rel.tag_name)
            guard versionParts(ver) != nil else { return nil }
            return (rel, ver)
        }.max { !isNewer($0.1, than: $1.1) }

        guard let (release, version) = best, isNewer(version, than: currentVersion),
              let pageURL = try? validatedHTTPS(release.html_url) else { return nil }

        let macAsset = (release.assets ?? []).first(where: { $0.name.lowercased().hasSuffix(".dmg") })
            ?? (release.assets ?? []).first(where: isMacAsset)
        let assetURL = macAsset.flatMap { try? validatedHTTPS($0.browser_download_url) }

        return UpdateInfo(
            version: version,
            tag: release.tag_name,
            title: (release.name?.isEmpty == false ? release.name! : release.tag_name),
            notes: String((release.body ?? "").prefix(2000)),
            releaseURL: pageURL,
            assetURL: assetURL,
            assetName: macAsset?.name
        )
    }

    static func check(currentVersion: String) async throws -> UpdateInfo? {
        let url = try validatedHTTPS(defaultEndpoint)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("XiaoFuVPN-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw UpdateError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw UpdateError.httpStatus(http.statusCode) }
        guard data.count <= 2_000_000 else { throw UpdateError.tooLarge }
        return try parseReleases(from: data, currentVersion: currentVersion)
    }

    static func downloadInstaller(for info: UpdateInfo) async throws -> URL {
        guard let assetURL = info.assetURL else { throw UpdateError.noInstaller }
        let safeBase = (info.assetName ?? "XiaoFu-VPN-\(info.version).dmg")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "..", with: "")
        let filename = safeBase.isEmpty ? "XiaoFu-VPN-\(info.version).dmg" : safeBase
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let destination = downloads.appendingPathComponent(filename)

        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: assetURL)
        request.setValue("XiaoFuVPN-macOS", forHTTPHeaderField: "User-Agent")
        let (tempURL, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse else { throw UpdateError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw UpdateError.httpStatus(http.statusCode) }
        if let size = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? Int),
           size > 200_000_000 {
            try? FileManager.default.removeItem(at: tempURL)
            throw UpdateError.tooLarge
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: tempURL, to: destination)
        return destination
    }
}
