import Foundation
import Security

@MainActor final class HelperClient {
    private var connection: NSXPCConnection?
    private func remote(_ failure: @escaping () -> Void) -> HelperProtocol? {
        if connection == nil {
            let c = NSXPCConnection(machServiceName: helperLabel, options: .privileged)
            c.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
            c.invalidationHandler = { [weak self, weak c] in
                DispatchQueue.main.async { if self?.connection === c { self?.connection = nil } }
            }
            c.interruptionHandler = { [weak c] in
                DispatchQueue.main.async { c?.invalidate() }
            }
            c.resume()
            connection = c
        }
        let current = connection
        return current?.remoteObjectProxyWithErrorHandler { [weak self, weak current] _ in
            DispatchQueue.main.async {
                current?.invalidate()
                if self?.connection === current { self?.connection = nil }
                failure()
            }
        } as? HelperProtocol
    }
    func ensureInstalled(_ completion: @escaping (Bool) -> Void) {
        var finished = false
        func finish(_ ok: Bool) {
            guard !finished else { return }
            finished = true
            DispatchQueue.main.async { completion(ok) }
        }
        guard let proxy = remote({ finish(false) }) else { finish(false); return }
        proxy.ping { ok in DispatchQueue.main.async { finish(ok) } }
    }
    private func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    func install() -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, let hash = signingHash(code),
              let resources = Bundle.main.resourceURL else { return false }
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/Helpers/XiaoFuHelper").path
        let core = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/mihomo").path
        let plist = resources.appendingPathComponent(helperLabel + ".plist").path
        let geoip = resources.appendingPathComponent("geoip.dat").path
        let geosite = resources.appendingPathComponent("geosite.dat").path
        let dest = "/Library/LaunchDaemons/" + helperLabel + ".plist"
        var steps = [
            "set -e",
            "/usr/bin/install -d -o root -g wheel -m 755 " + quote(helperDirectory),
            "/bin/launchctl bootout system/" + helperLabel + " 2>/dev/null || true",
            "/usr/bin/install -o root -g wheel -m 755 " + quote(helper) + " " + quote(helperExecutable),
            "/usr/bin/install -o root -g wheel -m 755 " + quote(core) + " " + quote(helperCore)
        ]
        if FileManager.default.fileExists(atPath: geoip) {
            steps.append("/usr/bin/install -o root -g wheel -m 644 " + quote(geoip) + " " + quote(helperGeoIP))
        }
        if FileManager.default.fileExists(atPath: geosite) {
            steps.append("/usr/bin/install -o root -g wheel -m 644 " + quote(geosite) + " " + quote(helperGeoSite))
        }
        steps += [
            "printf %s " + quote(hash) + " > " + quote(helperHashFile),
            "/bin/chmod 644 " + quote(helperHashFile),
            "/usr/bin/install -o root -g wheel -m 644 " + quote(plist) + " " + quote(dest),
            "/bin/launchctl bootstrap system " + quote(dest)
        ]
        return authorize(steps.joined(separator: "; "))
    }
    func uninstall() -> Bool {
        let plist = "/Library/LaunchDaemons/" + helperLabel + ".plist"
        let command = [
            "set -e",
            "/bin/launchctl bootout system/" + helperLabel + " 2>/dev/null || true",
            "/bin/rm -f " + quote(plist) + " " + quote(helperExecutable) + " " + quote(helperCore) + " " + quote(helperHashFile) + " " + quote(helperGeoIP) + " " + quote(helperGeoSite)
        ].joined(separator: "; ")
        return authorize(command)
    }
    private func authorize(_ command: String) -> Bool {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "do shell script \"" + escaped + "\" with administrator privileges"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            connection?.invalidate()
            connection = nil
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch { return false }
    }
    func start(node: Data, tun: Bool, completion: @escaping (Bool,String)->Void) {
        guard let proxy = remote({ completion(false, "Service unavailable") }) else {
            completion(false, "Service unavailable"); return
        }
        proxy.start(node, tun: tun) { ok, message in DispatchQueue.main.async { completion(ok, message) } }
    }
    func switchTunnel(_ enabled: Bool, completion: @escaping (Bool,String)->Void) {
        guard let proxy = remote({ completion(false, "Service unavailable") }) else {
            completion(false, "Service unavailable"); return
        }
        proxy.switchTunnel(enabled) { ok, message in DispatchQueue.main.async { completion(ok, message) } }
    }
    func controller(_ completion: @escaping (MihomoControllerConfig?) -> Void) {
        guard let proxy = remote({ completion(nil) }) else { completion(nil); return }
        proxy.controller { port, secret in
            DispatchQueue.main.async {
                guard (1...65535).contains(port) else { completion(nil); return }
                completion(try? MihomoControllerConfig(port: UInt16(port), secret: secret))
            }
        }
    }
    func status(_ completion: @escaping (Bool,String)->Void) {
        guard let proxy = remote({ completion(false, "Service unavailable") }) else {
            completion(false, "Service unavailable"); return
        }
        proxy.status { ok, message in DispatchQueue.main.async { completion(ok, message) } }
    }
    func diagnostics(_ completion: @escaping (String)->Void) {
        guard let proxy = remote({ completion("") }) else { completion(""); return }
        proxy.diagnostics { report in DispatchQueue.main.async { completion(report) } }
    }
    func stop(_ completion: @escaping (Bool)->Void) {
        guard let proxy = remote({ completion(false) }) else { completion(false); return }
        proxy.stop { ok in DispatchQueue.main.async { completion(ok) } }
    }
}
