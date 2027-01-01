import Foundation

enum ConnectivityCheck {
    private static func request(url: String, proxy: Bool) -> String {
        let p = Process(), output = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        var args = ["-q", "--silent", "--head", "--output", "/dev/null",
                    "--write-out", "%{http_code} (%{time_total}s)", "--connect-timeout", "6", "--max-time", "12"]
        args += proxy ? ["--proxy", "http://127.0.0.1:17893", "--noproxy", ""] : ["--noproxy", "*"]
        args.append(url)
        p.arguments = args
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let code = String(decoding: data, as: UTF8.self)
            return "curl=\(p.terminationStatus), HTTP=\(code)"
        } catch { return "curl unavailable" }
    }
    static func run() -> String {
        let directGPT = request(url: "https://chatgpt.com/", proxy: false)
        let proxyGPT = request(url: "https://chatgpt.com/", proxy: true)
        let proxy204 = request(url: "https://www.gstatic.com/generate_204", proxy: true)
        return [
            "ChatGPT HTTPS / 系统路由: \(directGPT)",
            "ChatGPT HTTPS / 本地代理: \(proxyGPT)",
            "Google 204 / 本地代理: \(proxy204)"
        ].joined(separator: "\n")
    }
}
