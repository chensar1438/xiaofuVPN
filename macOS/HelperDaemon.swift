import Foundation
import Security
import SystemConfiguration
import Darwin

// Once the listener starts, all mutable service state is confined to queue.
final class TunnelService: @unchecked Sendable {
    static let shared = TunnelService()
    private let queue = DispatchQueue(label: "local.xiaofu.helper.state")
    private var core: Process?
    private var owner: Int32?
    private var ownerConnection: UUID?
    private var controllerConfig: MihomoControllerConfig?
    func controller(_ pid: Int32, reply: @escaping (Int,String)->Void) {
        queue.async {
            guard self.owner == pid, let config = self.controllerConfig else { reply(0, ""); return }
            reply(Int(config.port), config.secret)
        }
    }
    private var tunnel = false
    private var switching = false
    private var startupConfirmed = false
    private var originalInterfaces = Set<String>()
    private func tunnels() -> Set<String> {
        guard let list = if_nameindex() else { return [] }
        defer { if_freenameindex(list) }
        var names = Set<String>(), item = list
        while let name = item.pointee.if_name {
            let value = String(cString: name)
            if value.hasPrefix("utun") { names.insert(value) }
            item = item.advanced(by: 1)
        }
        return names
    }
    private var lastRouteCheck: TimeInterval = 0
    private var routeReady = false
    private var routingModeActive = "rule"
    private var geoDataActive = false
    private var startedAt: Date?
    private func localPortOpen() -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(17893).bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }
    private func queryDefaultRouteInterface() -> String? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/sbin/route")
        p.arguments = ["-n", "get", "-inet", "8.8.4.4"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let output = String(decoding: data, as: UTF8.self)
            return output.split(separator: "\n").compactMap { line -> String? in
                let parts = line.split(separator: ":", maxSplits: 1)
                guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "interface" else { return nil }
                return parts[1].trimmingCharacters(in: .whitespaces)
            }.first
        } catch { return nil }
    }
    private func tunnelRouteReady(force: Bool = false) -> Bool {
        guard tunnel else { return true }
        let now = ProcessInfo.processInfo.systemUptime
        if !force && now - lastRouteCheck < 5 { return routeReady }
        lastRouteCheck = now
        let iface = queryDefaultRouteInterface()
        routeReady = iface.map { tunnels().subtracting(originalInterfaces).contains($0) } ?? false
        return routeReady
    }
    private func syncGeoData() -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: helperGeoIP), fm.fileExists(atPath: helperGeoSite) else { return false }
        let items = [(helperGeoIP, work.appendingPathComponent("geoip.dat")),
                     (helperGeoSite, work.appendingPathComponent("geosite.dat"))]
        do {
            for (src, dst) in items {
                if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
                try fm.copyItem(atPath: src, toPath: dst.path)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dst.path)
            }
            return true
        } catch { return false }
    }
    private func sanitizedLogs(maxLines: Int = 40) -> String {
        let lines = logs.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let tail = lines.suffix(maxLines).map { line -> String in
            var s = line
            if let secret = controllerConfig?.secret, !secret.isEmpty {
                s = s.replacingOccurrences(of: secret, with: "[redacted]")
            }
            return s
        }
        return tail.joined(separator: "\n")
    }
    private var logs = ""
    private var lastOwner: Int32?
    private var lastFailure = "Core stopped"
    private var listening = false
    private func failureSummary(_ text: String, exit: Int32) -> String {
        let lower = text.lowercased()
        let reason: String
        if lower.contains("start tun listening error") || lower.contains("operation not permitted") {
            reason = "TUN startup error"
        } else if lower.contains("address already in use") {
            reason = "Port in use"
        } else if lower.contains("network is unreachable") {
            reason = "Network unreachable"
        } else if lower.contains("yaml") || lower.contains("configuration") && lower.contains("error") {
            reason = "Configuration error"
        } else {
            reason = "Core exited"
        }
        return reason + " (exit " + String(exit) + ")"
    }
    private var proxyID: String?
    private var proxySaved: [String:Any]?
    private let work = URL(fileURLWithPath: "/var/run/local.xiaofu.core")
    private let recovery = URL(fileURLWithPath: "/var/db/local.xiaofu.proxy.plist")
    private func saveRecovery() throws {
        guard let id = proxyID, let saved = proxySaved else { return }
        let bytes = try PropertyListSerialization.data(fromPropertyList: ["id":id,"settings":saved], format: .binary, options: 0)
        try bytes.write(to: recovery, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600], ofItemAtPath: recovery.path)
    }
    func recover() {
        if let data = try? Data(contentsOf: recovery),
           let record = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String:Any],
           let id = record["id"] as? String, let settings = record["settings"] as? [String:Any] {
            proxyID = id
            proxySaved = settings
            try? proxy(enable: false)
        }
    }
    private var signalSource: DispatchSourceSignal?
    func watchTermination() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
        source.setEventHandler {
            self.stopLocked()
            exit(0)
        }
        source.resume()
        signalSource = source
    }

    private func proxy(enable: Bool) throws {
        let error = NSError(domain: "XiaoFu", code: 1)
        guard let prefs = SCPreferencesCreate(nil, "XiaoFu" as CFString, nil),
              SCPreferencesLock(prefs, false) else { throw error }
        defer { SCPreferencesUnlock(prefs) }
        SCPreferencesSynchronize(prefs)
        var id = proxyID
        if enable && id == nil {
            guard let store = SCDynamicStoreCreate(nil, "XiaoFu" as CFString, nil, nil),
                  let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String:Any] else { throw error }
            id = global["PrimaryService"] as? String
        }
        guard let id, let service = SCNetworkServiceCopy(prefs, id as CFString),
              let proto = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else { throw error }
        let old = SCNetworkProtocolGetConfiguration(proto) as? [String:Any] ?? [:]
        var next = old
        if enable {
            // Retrying a partial commit must not replace the pre-VPN snapshot.
            if proxySaved == nil { proxySaved = old }
            proxyID = id
            try saveRecovery()
            for prefix in ["HTTP","HTTPS","SOCKS"] {
                next[prefix+"Enable"] = 1
                next[prefix+"Proxy"] = "127.0.0.1"
                next[prefix+"Port"] = 17893
            }
            next["ProxyAutoConfigEnable"] = 0
            next["ProxyAutoDiscoveryEnable"] = 0
        } else if let saved = proxySaved {
            var restoredAny = false
            for prefix in ["HTTP","HTTPS","SOCKS"] {
                if old[prefix+"Proxy"] as? String == "127.0.0.1",
                   (old[prefix+"Port"] as? NSNumber)?.intValue == 17893 {
                    for suffix in ["Enable","Proxy","Port"] {
                        let key = prefix + suffix
                        next[key] = saved[key]
                    }
                    restoredAny = true
                }
            }
            if restoredAny {
                for key in ["ProxyAutoConfigEnable","ProxyAutoDiscoveryEnable"]
                    where (old[key] as? NSNumber)?.intValue == 0 {
                    next[key] = saved[key]
                }
            }
        } else { return }
        guard SCNetworkProtocolSetConfiguration(proto, next as CFDictionary),
              SCPreferencesCommitChanges(prefs), SCPreferencesApplyChanges(prefs) else { throw error }
        if !enable {
            proxyID = nil
            proxySaved = nil
            try? FileManager.default.removeItem(at: recovery)
        }
    }
    private func scheduleProxyRecovery() {
        queue.asyncAfter(deadline: .now() + 10) {
            guard self.proxySaved != nil, self.core == nil else { return }
            do { try self.proxy(enable: false) }
            catch { self.scheduleProxyRecovery() }
        }
    }
    private func stopLocked() {
        if proxySaved != nil {
            do { try proxy(enable: false) }
            catch { scheduleProxyRecovery() }
        }
        if let core, core.isRunning {
            core.terminate()
            let pid = core.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                if core.isRunning { kill(pid, SIGKILL) }
            }
            core.waitUntilExit()
        }
        core = nil
        switching = false
        startupConfirmed = false
        owner = nil
        ownerConnection = nil
        controllerConfig = nil
        logs = ""
        listening = false
        lastRouteCheck = 0
        routeReady = false
        routingModeActive = "rule"
        geoDataActive = false
        startedAt = nil
    }
    func disconnected(_ pid: Int32, connection: UUID) {
        queue.async { self.checkDisconnected(pid, connection: connection) }
    }
    private func checkDisconnected(_ pid: Int32, connection: UUID) {
        queue.asyncAfter(deadline: .now() + 10) {
            guard self.owner == pid, self.ownerConnection == connection else { return }
            if kill(pid, 0) == 0 || errno == EPERM {
                // A live client may reconnect. Do not tear down its tunnel on an IPC interruption.
                self.checkDisconnected(pid, connection: connection)
            } else {
                self.stopLocked()
            }
        }
    }
    func start(_ data: Data, tun: Bool, pid: Int32, connection: UUID, reply: @escaping (Bool,String)->Void) {
        queue.async {
            guard self.core == nil, self.proxySaved == nil, data.count <= 2_000_000,
                  let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any],
                  let nodes = payload["nodes"] as? [[String:Any]], !nodes.isEmpty, nodes.count <= 100,
                  let selected = payload["selected"] as? Int, nodes.indices.contains(selected) else {
                reply(false, "Invalid profile or service busy"); return
            }
            let chosen: [[String:Any]]
            do {
                chosen = try validatedProxies(nodes)
            } catch { reply(false, "Unsupported profile"); return }
            let requestedMode: String
            if let raw = payload["routingMode"] as? String, ["rule", "global", "direct"].contains(raw) {
                requestedMode = raw
            } else {
                requestedMode = (payload["split"] as? Bool == true) ? "rule" : "global"
            }
            let orderedLines = ["line" + String(selected)] + chosen.indices.filter { $0 != selected }.map { "line" + String($0) }
            var config: [String:Any] = ["mixed-port":17893,"allow-lan":false,"mode":requestedMode,
                "find-process-mode":"off", "proxies":chosen,
                "proxy-groups":[
                    ["name":"selected","type":"select","proxies":orderedLines],
                    ["name":"GLOBAL","type":"select","proxies":["selected"] + orderedLines]
                ],
                "rules":["MATCH,selected"]]
            guard let controller = try? MihomoControllerConfig.local() else { reply(false, "Controller unavailable"); return }
            self.controllerConfig = controller
            config.merge(controller.coreOptions) { _, new in new }
            var geoReady = false
            do {
                try FileManager.default.createDirectory(at: self.work, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions:0o700])
                geoReady = self.syncGeoData()
            } catch {
                self.stopLocked()
                reply(false, "Workspace setup failed")
                return
            }
            self.routingModeActive = requestedMode
            self.geoDataActive = geoReady
            var rules = [
                "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
                "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
                "IP-CIDR,172.16.0.0/12,DIRECT,no-resolve",
                "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve",
                "IP-CIDR6,::1/128,DIRECT,no-resolve",
                "IP-CIDR6,fc00::/7,DIRECT,no-resolve",
                "IP-CIDR6,fe80::/10,DIRECT,no-resolve",
                "DOMAIN-SUFFIX,cn,DIRECT"
            ]
            if geoReady {
                rules += ["GEOSITE,cn,DIRECT", "GEOIP,CN,DIRECT,no-resolve"]
                config["geodata-mode"] = true
                config["geodata-loader"] = "memconservative"
                config["geo-auto-update"] = false
            }
            rules.append("MATCH,selected")
            config["rules"] = rules
            // Prepare DNS and routing once. Hot switches only patch tun.enable.
            do {
                config["tun"] = ["enable":tun,"stack":"mixed","auto-route":true,"auto-detect-interface":true,
                                 "dns-hijack":["any:53","tcp://any:53"]] as [String:Any]
                let dns = nodes[selected]["dns"] as? [String] ?? []
                var dnsConfig: [String:Any] = ["enable":true,"ipv6":false,"enhanced-mode":"fake-ip",
                                 "default-nameserver":["223.5.5.5","119.29.29.29","1.1.1.1"],
                                 "proxy-server-nameserver":["223.5.5.5","119.29.29.29","1.1.1.1"],
                                 "nameserver":dns.isEmpty ? ["1.1.1.1","8.8.8.8"] : dns]
                let cnKey = geoReady ? "geosite:cn" : "+.cn"
                dnsConfig["nameserver-policy"] = [cnKey: ["223.5.5.5", "119.29.29.29"]]
                config["dns"] = dnsConfig
            }
            do {
                let p = Process(), input = Pipe(), output = Pipe()
                p.executableURL = URL(fileURLWithPath: helperCore)
                p.arguments = ["-d",self.work.path,"-f","/dev/stdin"]
                p.standardInput = input
                p.standardOutput = output
                p.standardError = output
                output.fileHandleForReading.readabilityHandler = { handle in
                    let bytes = handle.availableData
                    if bytes.isEmpty { handle.readabilityHandler = nil; return }
                    let text = String(decoding: bytes, as: UTF8.self)
                    self.queue.async {
                        self.logs = String((self.logs + text).suffix(16384))
                        if self.logs.contains("proxy listening at: 127.0.0.1:17893") { self.listening = true }
                    }
                }
                p.terminationHandler = { child in
                    self.queue.async {
                        if self.core === child {
                            self.lastOwner = self.owner
                            self.lastFailure = self.failureSummary(self.logs, exit: child.terminationStatus)
                            self.stopLocked()
                        }
                    }
                }
                let bytes = try JSONSerialization.data(withJSONObject: config, options: [.withoutEscapingSlashes])
                guard bytes.count < 2_100_000 else { reply(false, "Profile too large"); return }
                self.tunnel = tun
                self.originalInterfaces = tun ? self.tunnels() : []
                try p.run()
                self.core = p
                self.owner = pid
                self.ownerConnection = connection
                self.startedAt = Date()
                self.logs = ""
                self.listening = false
                self.lastOwner = nil
                self.lastFailure = "Core stopped"
                DispatchQueue.global(qos: .userInitiated).async {
                    try? input.fileHandleForWriting.write(contentsOf: bytes)
                    try? input.fileHandleForWriting.close()
                }
                if !tun { try self.proxy(enable: true) }
                reply(true, "Starting")
            } catch {
                self.stopLocked()
                reply(false, "Core or network setup failed")
            }
        }
    }
    private func systemProxyActive() -> Bool {
        guard let settings = SCDynamicStoreCopyProxies(nil) as? [String:Any] else { return false }
        return ["HTTP","HTTPS","SOCKS"].allSatisfy { key in
            (settings[key+"Enable"] as? NSNumber)?.boolValue == true &&
            settings[key+"Proxy"] as? String == "127.0.0.1" &&
            (settings[key+"Port"] as? NSNumber)?.intValue == 17893
        }
    }

    // All state changes run on queue. A stop or a new core invalidates pending completions.
    private func waitFor(_ process: Process, attempts: Int = 20, condition: @escaping () -> Bool,
                         done: @escaping (Bool) -> Void) {
        guard core === process, process.isRunning else { done(false); return }
        if condition() { done(true); return }
        guard attempts > 0 else { done(false); return }
        queue.asyncAfter(deadline: .now() + 0.15) {
            self.waitFor(process, attempts: attempts - 1, condition: condition, done: done)
        }
    }

    private func applyMode(_ tun: Bool, process: Process, controller: MihomoControllerClient,
                           done: @escaping (Bool) -> Void) {
        // Keep the old path in place until the replacement can take traffic.
        if !tun && (proxySaved == nil || !systemProxyActive()) {
            do { try proxy(enable: true) } catch { done(false); return }
        }
        waitFor(process, condition: { tun || self.systemProxyActive() }) { ready in
            guard ready else { done(false); return }
            Task {
                let changed: Bool
                do { try await controller.setTunnel(tun); changed = true }
                catch { changed = false }
                self.queue.async {
                    guard changed else { done(false); return }
                    self.waitFor(process, condition: {
                        guard let iface = self.queryDefaultRouteInterface(), self.localPortOpen() else { return false }
                        let routed = self.tunnels().subtracting(self.originalInterfaces).contains(iface)
                        return tun ? routed : !routed && self.systemProxyActive()
                    }) { confirmed in
                        guard confirmed else { done(false); return }
                        if tun && self.proxySaved != nil {
                            do { try self.proxy(enable: false) } catch { done(false); return }
                        }
                        self.tunnel = tun
                        self.lastRouteCheck = 0
                        self.routeReady = false
                        done(true)
                    }
                }
            }
        }
    }

    func switchTunnel(_ enabled: Bool, pid: Int32, connection: UUID, reply: @escaping (Bool,String)->Void) {
        queue.async {
            guard self.owner == pid, let process = self.core, process.isRunning,
                  let config = self.controllerConfig, self.startupConfirmed, !self.switching else {
                reply(false, "Not ready"); return
            }
            self.ownerConnection = connection
            guard enabled != self.tunnel else { reply(true, "Unchanged"); return }
            self.switching = true
            if enabled { self.originalInterfaces = self.tunnels() }
            let controller = MihomoControllerClient(config: config, timeout: 3)
            self.applyMode(enabled, process: process, controller: controller) { ok in
                guard self.core === process else { reply(false, "Core stopped"); return }
                if ok {
                    self.switching = false
                    reply(true, "Switched")
                    return
                }
                self.applyMode(!enabled, process: process, controller: controller) { restored in
                    guard self.core === process else { reply(false, "Core stopped"); return }
                    self.switching = false
                    if !restored { self.stopLocked() }
                    reply(false, restored ? "Restored" : "Restore failed")
                }
            }
        }
    }

    func status(_ pid: Int32, connection: UUID, reply: @escaping (Bool,String)->Void) {
        queue.async {
            guard self.owner == pid, self.core?.isRunning == true else {
                reply(false, self.lastOwner == pid ? self.lastFailure : "Core stopped")
                return
            }
            self.ownerConnection = connection
            if self.switching { reply(false, "Switching"); return }
            if self.tunnel && !self.startupConfirmed && self.logs.contains("Start TUN listening error") {
                reply(false, "TUN startup error")
                return
            }
            guard self.listening, self.localPortOpen() else { reply(false, "Starting"); return }
            guard self.tunnelRouteReady() else { reply(false, "Route pending"); return }
            self.startupConfirmed = true
            reply(true, self.tunnel ? "TUN" : "System proxy")
        }
    }
    func diagnostics(_ pid: Int32, reply: @escaping (String)->Void) {
        queue.async {
            let running = self.owner == pid && self.core?.isRunning == true
            let portOpen = self.localPortOpen()
            let routeOK = running ? self.tunnelRouteReady(force: true) : false
            let activeTuns = running && self.tunnel ? Array(self.tunnels().subtracting(self.originalInterfaces)).sorted() : []
            let iface = self.queryDefaultRouteInterface() ?? "unknown"
            let geoInstalled = FileManager.default.fileExists(atPath: helperGeoIP) && FileManager.default.fileExists(atPath: helperGeoSite)
            var report: [String] = []
            report.append("Core running: \(running)" + (running ? " (pid \(self.core?.processIdentifier ?? 0))" : ""))
            if let startedAt = self.startedAt, running {
                let secs = Int(Date().timeIntervalSince(startedAt))
                report.append("Uptime: \(secs)s")
            }
            report.append("Mode: \(self.tunnel ? "TUN" : "System Proxy")")
            report.append("Initial routing mode: \(self.routingModeActive) (GeoIP+GeoSite active: \(self.geoDataActive), installed: \(geoInstalled))")
            report.append("Local proxy 127.0.0.1:17893: \(portOpen)")
            report.append("System proxy active: \(self.proxySaved != nil)")
            if self.tunnel {
                report.append("New utun interfaces: \(activeTuns.isEmpty ? "none" : activeTuns.joined(separator: ", "))")
                report.append("Default route (8.8.4.4): \(iface) (TUN ready: \(routeOK))")
            } else {
                report.append("Default route (8.8.4.4): \(iface)")
            }
            if !running && self.lastOwner == pid {
                report.append("Last failure: \(self.lastFailure)")
            }
            let recent = self.sanitizedLogs(maxLines: 40)
            if !recent.isEmpty {
                report.append("")
                report.append("--- Core Logs (recent) ---")
                report.append(recent)
            }
            reply(report.joined(separator: "\n"))
        }
    }
    func stop(_ pid: Int32, reply: @escaping (Bool)->Void) {
        queue.async {
            guard self.owner == nil || self.owner == pid else { reply(false); return }
            self.stopLocked()
            reply(self.proxySaved == nil)
        }
    }
}

final class ClientEndpoint: NSObject, HelperProtocol {
    let pid: Int32
    let connection = UUID()
    init(_ pid: Int32) { self.pid = pid }
    func ping(_ reply: @escaping (Bool)->Void) { reply(true) }
    func start(_ node: Data, tun: Bool, reply: @escaping (Bool,String)->Void) {
        TunnelService.shared.start(node, tun: tun, pid: pid, connection: connection, reply: reply)
    }
    func switchTunnel(_ enabled: Bool, reply: @escaping (Bool,String)->Void) {
        TunnelService.shared.switchTunnel(enabled, pid: pid, connection: connection, reply: reply)
    }
    func controller(_ reply: @escaping (Int,String)->Void) { TunnelService.shared.controller(pid, reply: reply) }
    func status(_ reply: @escaping (Bool,String)->Void) { TunnelService.shared.status(pid, connection: connection, reply: reply) }
    func diagnostics(_ reply: @escaping (String)->Void) { TunnelService.shared.diagnostics(pid, reply: reply) }
    func stop(_ reply: @escaping (Bool)->Void) { TunnelService.shared.stop(pid, reply: reply) }
}

final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let pid = connection.processIdentifier
        var code: SecCode?
        let attrs = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess, let code,
              let hash = signingHash(code),
              let expected = try? String(contentsOfFile: helperHashFile, encoding: .utf8),
              hash == expected.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        connection.setCodeSigningRequirement("cdhash H\"" + hash + "\"")
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        let endpoint = ClientEndpoint(pid)
        connection.exportedObject = endpoint
        connection.invalidationHandler = { TunnelService.shared.disconnected(pid, connection: endpoint.connection) }
        connection.resume()
        return true
    }
}

@main struct HelperMain {
    static func main() {
        TunnelService.shared.recover()
        TunnelService.shared.watchTermination()
        let delegate = Listener()
        let listener = NSXPCListener(machServiceName: helperLabel)
        listener.delegate = delegate
        listener.resume()
        withExtendedLifetime(delegate) { RunLoop.current.run() }
    }
}
