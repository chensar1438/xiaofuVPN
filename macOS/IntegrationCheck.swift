import Foundation

@main struct IntegrationCheck {
    static func main() async throws {
        let links = "trojan://synthetic@example.com:443#Example"
        let nodes = try parseNodes(links)
        precondition(nodes.count == 1)
        let a = try StoredNode(nodes[0])
        var renamed = nodes[0]
        renamed["name"] = "Renamed"
        let b = try StoredNode(renamed)
        precondition(a.id == b.id)
        let key = Data(repeating: 1, count: 32).base64EncodedString()
        let peer = Data(repeating: 2, count: 32).base64EncodedString()
        let conf = """
        [Interface]
        PrivateKey = \(key)
        Address = 10.0.0.2/32
        DNS = 1.1.1.1
        [Peer]
        PublicKey = \(peer)
        Endpoint = example.com:51820
        AllowedIPs = 0.0.0.0/0
        PersistentKeepalive = 25
        """
        let wg = try parseWireGuard(conf)
        precondition(wg["type"] as? String == "wireguard")
        precondition(wg["persistent-keepalive"] as? Int == 25)
        do {
            _ = try parseWireGuard(conf.replacingOccurrences(of: "[Peer]", with: "PostUp = forbidden\n[Peer]"))
            fatalError("Script accepted")
        } catch {}
        var wgOptions = wg
        wgOptions["mtu"] = 1420
        let checkedWG = try validateWireGuardNode(wgOptions)
        precondition(checkedWG["mtu"] as? Int == 1420)
        precondition(checkedWG["persistent-keepalive"] as? Int == 25)
        let realityKey = Data(repeating: 3, count: 32).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let uuid = "12345678-1234-4234-8234-123456789abc"
        let reality = "vless://\(uuid)@example.com:443?security=reality&pbk=\(realityKey)&sid=abcd&fp=chrome&flow=xtls-rprx-vision"
        let realityNodes = try parseNodes(reality)
        precondition(realityNodes[0]["reality-opts"] != nil)
        _ = try validateNode(realityNodes[0])
        let yaml = """
        proxies:
          - name: Example
            type: vless
            server: example.com
            port: 443
            uuid: \(uuid)
            tls: true
            flow: xtls-rprx-vision
            client-fingerprint: chrome
            reality-opts:
              public-key: \(realityKey)
              short-id: "abcd"
        rules:
          - MATCH,DIRECT
        """
        let parsedYAML = try parseNodes(yaml)
        precondition(parsedYAML.count == 1 && parsedYAML[0]["reality-opts"] != nil)
        let mixedYAML = """
        proxies:
          - name: Hy2Fast
            type: hysteria2
            server: example.com
            port: 443
            password: synthetic
            up: "100 Mbps"
            down: "500 Mbps"
            tfo: true
          - name: SkipUnsupported
            type: tuic
            server: example.com
            port: 443
        """
        let parsedMixed = try parseNodes(mixedYAML)
        precondition(parsedMixed.count == 1 && parsedMixed[0]["up"] as? String == "100 Mbps")
        do {
            _ = try parseNodes("proxies: [*alias]")
            fatalError("YAML alias accepted")
        } catch {}
        // UpdateChecker offline SemVer and macOS release filtering checks
        precondition(UpdateChecker.isNewer("mac-v0.9.0", than: "0.8.0"))
        precondition(!UpdateChecker.isNewer("mac-v0.8.0", than: "0.8.0"))
        let sampleReleases = """
        [
          {"tag_name":"v1.1.0","name":"Windows v1.1.0","body":"Windows only","html_url":"https://github.com/chensar1438/xiaofuVPN/releases/tag/v1.1.0","draft":false,"prerelease":false,"assets":[{"name":"XiaoFu-Setup.exe","browser_download_url":"https://github.com/chensar1438/xiaofuVPN/releases/download/v1.1.0/XiaoFu-Setup.exe"}]},
          {"tag_name":"mac-v0.9.0","name":"Mac v0.9.0","body":"Mac release","html_url":"https://github.com/chensar1438/xiaofuVPN/releases/tag/mac-v0.9.0","draft":false,"prerelease":false,"assets":[{"name":"XiaoFu-VPN-macOS-arm64-v0.9.0.dmg","browser_download_url":"https://github.com/chensar1438/xiaofuVPN/releases/download/mac-v0.9.0/XiaoFu-VPN-macOS-arm64-v0.9.0.dmg"}]}
        ]
        """
        let foundUpdate = try UpdateChecker.parseReleases(from: Data(sampleReleases.utf8), currentVersion: "0.8.0")
        precondition(foundUpdate?.version == "0.9.0" && foundUpdate?.assetName?.hasSuffix(".dmg") == true)
        let store = try SubscriptionStore(volatile: true)
        let profile = try await store.importText(links, name: "Synthetic")
        try await store.rename(profile.id, name: "RenamedSub")
        try await store.updatePreferences(autoCheck: true, skippedVersion: .some("0.9.0"))
        let id = profile.nodes[0].id
        try await store.favorite(id, in: profile.id, enabled: true)
        try await store.select(id, policy: .fastest)
        try await store.recordMany([id: 42])
        try await store.setRoutingMode(.rule)
        let second = try await store.importText(reality, name: "Backup")
        try await store.setCandidateProfile(second.id, enabled: false)
        let state = await store.snapshot()
        precondition(state.profiles[0].name == "RenamedSub")
        precondition(state.skippedUpdateVersion == "0.9.0")
        precondition(!state.enabledCandidateProfileIDs.contains(second.id))
        precondition(state.profiles[0].favorites.contains(id))
        precondition(state.health[id]?.latency == 42 && state.policy == .fastest)
        // Legacy keys should not prevent loading subscriptions after an upgrade.
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! [String:Any]
        legacy["economy"] = false
        legacy["updateURL"] = "https://example.com/legacy"
        legacy.removeValue(forKey: "routingMode")
        let migrated = try JSONDecoder().decode(SubscriptionState.self, from: JSONSerialization.data(withJSONObject: legacy))
        precondition(migrated.effectiveRoutingMode == .rule && migrated.profiles.first?.nodes.first?.id == id)
        precondition(migrated.profiles.first?.favorites.contains(id) == true && migrated.policy == .fastest)
        precondition(state.routingMode == .rule)
        try await store.remove(profile.id)
        let empty = await store.snapshot()
        precondition(empty.profiles.count == 1)
        try await store.remove(second.id)
        let removed = await store.snapshot()
        precondition(removed.profiles.isEmpty)
        precondition(CommandLine.arguments.count == 7)
        var testReality = realityNodes[0]
        testReality["name"] = "reality-test"
        testReality["server"] = "127.0.0.1"
        var testWG = checkedWG
        testWG["name"] = "wg-test"
        testWG["server"] = "127.0.0.1"
        let coreConfig: [String:Any] = ["proxies":[testReality,testWG], "rules":["MATCH,REJECT"]]
        let data = try JSONSerialization.data(withJSONObject: coreConfig, options: [.withoutEscapingSlashes])
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
        let config = try MihomoControllerConfig(port: UInt16(CommandLine.arguments[1])!, secret: CommandLine.arguments[2])
        let client = MihomoControllerClient(config: config)
        let monitor = TrafficMonitor(client: client)
        _ = try await monitor.sample()
        let args = CommandLine.arguments
        let temporary = LatencyProbe()
        let local = try StoredNode(["name":"local", "type":"vless", "server":"127.0.0.1",
                                    "port":Int(args[5])!, "uuid":uuid])
        do {
            defer { temporary.stop() }
            let offline = try await temporary.start([local, try StoredNode(testWG)], executable: URL(fileURLWithPath: args[4]))
            let ms = try await offline.delay(proxy: "line0", url: "http://127.0.0.1:" + args[6] + "/test")
            precondition(ms > 0)
            print("Disconnected local VLESS latency passed, WireGuard loaded:", ms, "ms")
        }
        let sampled = try await monitor.sample()
        precondition(sampled.uploadPerSecond > 0 && sampled.downloadPerSecond > 0)
        try await client.selectLine("line1")
        for mode in ["global", "direct", "rule"] {
            try await client.setMode(mode)
            // Exercise the hot-switch API without creating a real network interface.
            try await client.setTunnel(false)
            let actual = try await client.currentMode()
            precondition(actual == mode)
        }
        var hosts = [String]()
        let alternate = try await ProxyHealth.measure(name: "a", attempts: 1) { target in
            hosts.append(URL(string: target)!.host!)
            if hosts.count == 1 { throw TrafficError.invalidResponse }
            return 95
        }
        precondition(hosts == ["www.gstatic.com", "cp.cloudflare.com"] && alternate.latencyMS == 95)
        let failed = try await ProxyHealth.measure(name: "offline", attempts: 1) { _ in
            throw TrafficError.invalidResponse
        }
        let small = ProxyHealth(name: "b", latencyMS: 90, jitterMS: 0, successRate: 1)
        let large = ProxyHealth(name: "c", latencyMS: 55, jitterMS: 0, successRate: 1)
        precondition(ProxyHealth.replacement(in: ["a":alternate,"b":small], current: "a") == nil)
        precondition(ProxyHealth.replacement(in: ["a":alternate,"c":large], current: "a") == "c")
        precondition(ProxyHealth.replacement(in: ["a":failed,"b":small], current: "a") == "b")
        precondition(ProxyHealth.replacement(in: ["a":failed], current: "a") == nil)
        print("Offline fallback and selection tolerance passed")
        let simulated = TrafficMonitor(client: client)
        let baseline = TrafficSnapshot(upTotal: 100, downTotal: 200)
        let initial = try await simulated.ingest(baseline, now: 10)
        precondition(initial.uploadPerSecond == 0 && initial.downloadPerSecond == 0)
        let snapshotData = Data(#"{"upTotal":500,"downTotal":8300}"#.utf8)
        let snapshot = try JSONDecoder().decode(TrafficSnapshot.self, from: snapshotData)
        let reading = try await simulated.ingest(snapshot, now: 12)
        precondition(reading.uploadPerSecond == 200 && reading.downloadPerSecond == 4050)
        let quiet = try await simulated.ingest(snapshot, now: 14)
        precondition(quiet.uploadPerSecond == 0 && quiet.downloadPerSecond == 0)
        let reset = try await simulated.ingest(TrafficSnapshot(upTotal: 0, downTotal: 0), now: 16)
        precondition(reset.uploadPerSecond == 0 && reset.downloadPerSecond == 0)
        let resumed = try await simulated.ingest(TrafficSnapshot(upTotal: 80, downTotal: 120), now: 18)
        precondition(resumed.uploadPerSecond == 40 && resumed.downloadPerSecond == 60)
        print("Aggregate rates, idle and counter reset passed")
        _ = try await monitor.sample()
        print("Offline parsing, identity, script rejection, controller selection, mode switching and traffic sampling passed")
    }
}
