import Foundation

/// Short-lived, unprivileged core. Only the authenticated loopback controller listens.
@MainActor final class LatencyProbe {
    private let core = Process()
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("xiaofu-probe-" + UUID().uuidString, isDirectory: true)

    func start(_ nodes: [StoredNode], executable: URL? = Bundle.main.url(forAuxiliaryExecutable: "mihomo")) async throws -> MihomoControllerClient {
        guard let executable, (1...100).contains(nodes.count) else { throw TrafficError.invalidConfiguration }
        let config = try MihomoControllerConfig.local()
        var options = config.coreOptions
        options["proxies"] = try validatedProxies(nodes.map { $0.dictionary ?? [:] })
        options["rules"] = ["MATCH,REJECT"]
        options["log-level"] = "silent"
        let input = Pipe()
        let data = try JSONSerialization.data(withJSONObject: options)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        core.executableURL = executable
        core.arguments = ["-d", directory.path, "-f", "/dev/stdin"]
        core.standardInput = input
        core.standardOutput = FileHandle.nullDevice
        core.standardError = FileHandle.nullDevice
        try core.run()
        try await Task.detached {
            let writer = input.fileHandleForWriting
            defer { try? writer.close() }
            try writer.write(contentsOf: data)
        }.value
        let client = MihomoControllerClient(config: config)
        for _ in 0..<50 where core.isRunning {
            try Task.checkCancellation()
            if (try? await client.currentMode()) != nil { return client }
            try await Task.sleep(for: .milliseconds(60))
        }
        throw TrafficError.invalidResponse
    }

    func stop() {
        if core.isRunning {
            core.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [core] in
                if core.isRunning { kill(core.processIdentifier, SIGKILL) }
            }
        }
        try? FileManager.default.removeItem(at: directory)
    }
}
