import SwiftUI
import AppKit

@MainActor final class Client: ObservableObject {
    // The two-second traffic refresh must not reparse subscriptions.
    private var catalog: DashboardState?
    @Published var library = SubscriptionState() { didSet { catalog = nil } }
    @Published var profileID: UUID? { didSet { catalog = nil } }
    @Published var selectedID: String?
    @Published private(set) var tunMode = UserDefaults.standard.bool(forKey: "lastReadyTunMode")
    @Published private(set) var switchingMode = false
    @Published private var modeError = ""
    @Published var active = false { didSet { if !active { sessionNodes.removeAll() } } }
    @Published var ready = false
    @Published private var working = false
    var busy: Bool { working || switchingMode || (!active && checkingLines) }
    @Published var checking = false
    @Published var status = L("未连接", "Disconnected")
    @Published var diagnostic = ""
    @Published var detailedDiagnostics = ""
    @Published var connectivity = ""
    @Published var reading: TrafficReading?
    @Published var checkingUpdate = false
    @Published var downloadingUpdate = false
    @Published var updateStatus = ""
    @Published var availableUpdate: UpdateInfo?
    private var store: SubscriptionStore?
    private let helper = HelperClient()
    private var controller: MihomoControllerClient?
    private var monitor: TrafficMonitor?
    private var session = UUID()
    private var requested = false
    private var initialized = false
    private var sessionNodes = [StoredNode]()
    @Published private var lineTest: Task<Void, Never>?
    private var checkingLines: Bool { lineTest != nil }
    private var probe: LatencyProbe?
    @Published private var autoProbeSession: UUID?
    private var controllerPending = false
    private var wakeObserver: NSObjectProtocol?

    var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.1.0"
    }

    var geoDataBundled: Bool {
        Bundle.main.url(forResource: "geoip", withExtension: "dat") != nil &&
        Bundle.main.url(forResource: "geosite", withExtension: "dat") != nil
    }

    var lines: [StoredNode] {
        let primary = library.profiles.first(where: { $0.id == profileID })?.nodes ?? []
        guard library.policy != .manual else { return primary }
        let enabled = library.enabledCandidateProfileIDs
        let backups = library.profiles.filter {
            $0.id != profileID && enabled.contains($0.id)
        }.flatMap(\.nodes)
        var seen = Set<String>()
        return (primary + backups).filter { seen.insert($0.id).inserted }
    }

    private func makeCatalog() -> DashboardState {
        var state = DashboardState()
        let favorites = Set(library.profiles.flatMap(\.favorites))
        let enabled = library.enabledCandidateProfileIDs
        let profile = library.profiles.first { $0.id == profileID }
        state.lines = lines.map { node in
            DashboardLine(id: node.id, name: node.name, type: node.dictionary?["type"] as? String ?? "",
                          latency: (library.health[node.id]?.failures ?? 0) > 0 ? nil : library.health[node.id]?.latency.map { Int($0) },
                          favorite: favorites.contains(node.id),
                          failed: (library.health[node.id]?.failures ?? 0) > 0)
        }
        state.subscriptions = library.profiles.map {
            DashboardSubscription(id: $0.id.uuidString, name: $0.name, count: $0.nodes.count,
                                  updated: $0.updated.formatted(date: .abbreviated, time: .shortened),
                                  candidate: enabled.contains($0.id))
        }
        state.selectedSubscriptionID = profileID?.uuidString
        state.version = "v" + appVersion
        state.policy = library.policy
        state.refreshHours = profile?.refreshHours ?? 0
        state.canRefresh = profile?.source != nil
        state.routingMode = library.effectiveRoutingMode
        state.autoCheckUpdates = library.autoCheckUpdates ?? true
        state.geoDataBundled = geoDataBundled
        catalog = state
        return state
    }

    var dashboard: DashboardState {
        var state = catalog ?? makeCatalog()
        state.selectedLineID = selectedID
        state.mode = tunMode ? .tun : .system
        state.modeError = modeError
        state.testing = checkingLines
        state.active = active
        state.ready = ready
        state.busy = busy
        state.checking = checking || checkingLines || autoProbeSession == session || (active && controller == nil)
        state.status = status
        state.diagnostic = diagnostic
        state.detailedDiagnostics = detailedDiagnostics
        state.connectivity = connectivity
        state.checkingUpdate = checkingUpdate
        state.downloadingUpdate = downloadingUpdate
        state.updateStatus = updateStatus
        state.availableUpdate = availableUpdate
        if let r = reading {
            func rate(_ n: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(max(0,n)), countStyle: .binary) + "/s" }
            state.upload = rate(r.uploadPerSecond)
            state.download = rate(r.downloadPerSecond)
        }
        return state
    }

    func initialize() async {
        guard !initialized else { return }
        initialized = true
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleSystemWake() }
        }
        do {
            let store = try SubscriptionStore()
            self.store = store
            library = await store.snapshot()
            profileID = library.profiles.first { p in p.nodes.contains { $0.id == library.selectedNodeID } }?.id
                ?? library.profiles.first?.id
            selectedID = lines.first { $0.id == library.selectedNodeID }?.id ?? lines.first?.id
            scheduleRefresh()
            maybeAutoCheckUpdates()
        } catch { status = L("钥匙串读取失败", "Could not read Keychain") }
    }

    private func handleSystemWake() {
        guard active, !switchingMode else { return }
        let token = session
        helper.status { [weak self] ok, message in
            guard let self, self.session == token, !self.switchingMode else { return }
            if ok {
                self.ready = true
                self.status = self.tunMode ? L("TUN 已启动", "TUN started") : L("系统代理已启用", "System proxy enabled")
                if self.library.policy != .manual {
                    Task { await self.checkHealth(token) }
                }
            } else if message == "Route pending" || message == "Starting" || message == "Service unavailable" {
                self.ready = false
                self.status = L("系统唤醒后正在恢复连接…", "Recovering connection after wake…")
            }
            self.refreshDiagnostics()
        }
    }

    private func reload(prefer id: UUID? = nil) async {
        guard let store else { return }
        library = await store.snapshot()
        if let id { profileID = id }
        if !library.profiles.contains(where: { $0.id == profileID }) { profileID = library.profiles.first?.id }
        if !lines.contains(where: { $0.id == selectedID }) {
            selectedID = lines.first { $0.id == library.selectedNodeID }?.id ?? lines.first?.id
        }
    }

    private func operation(_ work: @escaping (SubscriptionStore) async throws -> UUID?) {
        guard !active, !busy, let store else { return }
        working = true
        Task {
            defer { working = false }
            do { let id = try await work(store); await reload(prefer: id) }
            catch { status = L("订阅操作失败，请检查配置或钥匙串", "Subscription operation failed. Check the profile or Keychain.") }
        }
    }

    func importText(_ text: String, customName: String? = nil) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let label = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        operation { store in
            let profile: SubscriptionProfile
            if clean.lowercased().hasPrefix("https://") && !clean.contains(where: { $0.isWhitespace }) {
                let fallback = URL(string: clean)?.host ?? L("网络订阅", "Online subscription")
                profile = try await store.addSubscription(clean, name: (label?.isEmpty == false ? label! : fallback))
            } else {
                profile = try await store.importText(clean, name: (label?.isEmpty == false ? label! : L("导入线路", "Imported lines")))
            }
            return profile.id
        }
    }

    func pickFile() {
        guard !active else { return }
        let panel = NSOpenPanel()
        panel.title = L("导入订阅或 WireGuard", "Import subscription or WireGuard")
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.canChooseDirectories = false
        let filter = FileFormatFilter(panel: panel)
        filter.popup.selectItem(at: 1)
        filter.apply()
        let response = withExtendedLifetime(filter) { panel.runModal() }
        guard response == .OK, let url = panel.url else { return }
        operation { store in try await store.importFile(url, name: url.deletingPathExtension().lastPathComponent).id }
    }

    func selectProfile(_ value: String) {
        guard !active, let id = UUID(uuidString: value), let profile = library.profiles.first(where: { $0.id == id }) else { return }
        profileID = id
        selectedID = profile.nodes.first?.id
        persistSelection()
    }

    private func save(_ failure: String, _ edit: @escaping (SubscriptionStore) async throws -> Void) {
        guard let store else { return }
        Task {
            do { try await edit(store); await reload() }
            catch { status = failure }
        }
    }

    func renameProfile(_ value: String, name: String) {
        guard let id = UUID(uuidString: value) else { return }
        save(L("重命名失败", "Rename failed")) { try await $0.rename(id, name: name) }
    }

    func removeProfile(_ value: String) {
        guard let id = UUID(uuidString: value) else { return }
        operation { store in try await store.remove(id); return nil }
    }

    func refresh() {
        guard let id = profileID else { return }
        operation { store in try await store.update(id); return id }
    }

    func favorite(_ id: String) {
        guard let profile = library.profiles.first(where: { $0.nodes.contains(where: { $0.id == id }) }) else { return }
        let profileID = profile.id, enabled = !profile.favorites.contains(id)
        save(L("收藏保存失败", "Could not save favorite")) { try await $0.favorite(id, in: profileID, enabled: enabled) }
    }

    private func persistSelection() {
        let id = selectedID, policy = library.policy
        save(L("线路选择保存失败", "Could not save selection")) { try await $0.select(id, policy: policy) }
    }

    func setCandidate(_ value: String, enabled: Bool) {
        guard !active, let id = UUID(uuidString: value) else { return }
        save(L("备用订阅设置失败", "Could not save candidate subscription")) { try await $0.setCandidateProfile(id, enabled: enabled) }
    }

    func allCandidates() {
        guard !active else { return }
        save(L("备用订阅设置失败", "Could not save candidate subscriptions")) { try await $0.useAllCandidateProfiles() }
    }

    func setTunnel(_ enabled: Bool) {
        guard !busy, enabled != tunMode else { return }
        modeError = ""
        guard active else { tunMode = enabled; return }
        guard ready, requested else { return }
        let token = session
        switchingMode = true
        status = enabled ? L("正在切换到 TUN…", "Switching to TUN…")
                         : L("正在切换到系统代理…", "Switching to system proxy…")
        helper.switchTunnel(enabled) { [weak self] ok, message in
            guard let self, self.session == token else { return }
            self.switchingMode = false
            self.connectivity = ""
            if ok {
                self.tunMode = enabled
                UserDefaults.standard.set(enabled, forKey: "lastReadyTunMode")
                self.status = enabled ? L("TUN 已启动", "TUN started") : L("系统代理已启用", "System proxy enabled")
            } else {
                if message == "Restored" {
                    self.modeError = L("切换失败，已恢复原模式。", "Switch failed. Previous mode restored.")
                } else {
                    self.ready = false
                    self.modeError = message == "Restore failed"
                        ? L("无法恢复原模式，请重新连接。", "Could not restore the previous mode. Reconnect.")
                        : L("正在确认后台连接状态…", "Checking service status…")
                }
                self.status = self.modeError
            }
            self.refreshDiagnostics()
        }
    }

    func setRoutingMode(_ mode: RoutingMode) {
        guard !busy, let store else { return }
        let token = session
        let live = active
        guard !live || (ready && controller != nil) else {
            status = L("等待内核就绪后再切换", "Wait for the core before switching")
            return
        }
        working = true
        Task {
            defer { working = false }
            if live {
                guard session == token, let controller else { return }
                do {
                    try await controller.setMode(mode.rawValue)
                    guard try await controller.currentMode() == mode.rawValue else { throw TrafficError.invalidResponse }
                } catch {
                    guard session == token else { return }
                    status = L("切换未确认，请查看实际连接", "Mode change unconfirmed. Check active connections.")
                    diagnostic = status
                    return
                }
            }
            guard session == token else { return }
            library.routingMode = mode
            library.splitRouting = mode == .rule
            do {
                try await store.setRoutingMode(mode)
                status = modeLabel(mode)
            } catch { status = L("分流模式保存失败", "Could not save routing mode") }
        }
    }

    private func modeLabel(_ mode: RoutingMode) -> String {
        switch mode {
        case .rule: return L("已切换为规则分流", "Switched to Rule routing")
        case .global: return L("已切换为全局代理", "Switched to Global proxy")
        case .direct: return L("已切换为全部直连", "Switched to Direct")
        }
    }

    func setRefresh(_ hours: Int) {
        guard !active, let id = profileID else { return }
        save(L("更新设置保存失败", "Could not save refresh settings")) { try await $0.setRefresh(hours, for: id) }
    }

    private func scheduleRefresh() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self else { return }
            if !self.active, !self.busy, let id = self.profileID,
               let profile = self.library.profiles.first(where: { $0.id == id }),
               profile.source != nil, let hours = profile.refreshHours, hours > 0,
               Date().timeIntervalSince(profile.updated) >= Double(hours) * 3600 {
                self.refresh()
            }
            self.scheduleRefresh()
        }
    }

    private func maybeAutoCheckUpdates() {
        guard library.autoCheckUpdates ?? true else { return }
        if let last = library.lastUpdateCheck, Date().timeIntervalSince(last) < 86400 { return }
        checkForUpdates(manual: false)
    }

    func checkForUpdates(manual: Bool) {
        guard !checkingUpdate else { return }
        checkingUpdate = true
        if manual { updateStatus = L("正在检查更新…", "Checking for updates…") }
        let version = appVersion
        let skipped = library.skippedUpdateVersion
        Task {
            defer { checkingUpdate = false }
            do {
                let info = try await UpdateChecker.check(currentVersion: version)
                if let store {
                    try? await store.updatePreferences(lastCheck: Date())
                    await reload()
                }
                if let info {
                    if !manual && info.version == skipped {
                        return
                    }
                    availableUpdate = info
                    updateStatus = L("发现新版本 v", "Update available: v") + info.version
                } else {
                    availableUpdate = nil
                    if manual {
                        updateStatus = L("当前已是最新版本（v", "Up to date (v") + version + L("）", ")")
                    }
                }
            } catch {
                if manual {
                    updateStatus = L("检查更新失败，请检查网络连接", "Update check failed. Check your connection.")
                }
            }
        }
    }

    func downloadAndOpenUpdate() {
        guard let info = availableUpdate, !downloadingUpdate else { return }
        if info.assetURL == nil {
            openReleasePage()
            return
        }
        downloadingUpdate = true
        updateStatus = L("正在下载安装包…", "Downloading installer…")
        Task {
            defer { downloadingUpdate = false }
            do {
                let fileURL = try await UpdateChecker.downloadInstaller(for: info)
                updateStatus = L("已下载至「下载」目录：", "Downloaded to Downloads: ") + fileURL.lastPathComponent
                NSWorkspace.shared.open(fileURL)
            } catch {
                updateStatus = L("下载失败，可前往 GitHub 发布页手动下载", "Download failed. You can download from the release page.")
            }
        }
    }

    func openReleasePage() {
        let target = availableUpdate?.releaseURL ?? URL(string: UpdateChecker.defaultReleasesPage)
        if let target { NSWorkspace.shared.open(target) }
    }

    func skipAvailableUpdate() {
        guard let info = availableUpdate, let store else { return }
        let version = info.version
        availableUpdate = nil
        updateStatus = L("已跳过版本 v", "Skipped version v") + version
        Task {
            try? await store.updatePreferences(skippedVersion: .some(version))
            await reload()
        }
    }

    func setUpdateSettings(autoCheck: Bool) {
        guard let store else { return }
        Task {
            do {
                try await store.updatePreferences(autoCheck: autoCheck)
                await reload()
                updateStatus = L("更新设置已保存", "Update settings saved")
            } catch {
                updateStatus = L("更新设置保存失败", "Could not save update settings")
            }
        }
    }

    func setPolicy(_ policy: RoutePolicy) {
        guard !active else { return }
        library.policy = policy
        if policy == .manual, let selectedID,
           let owner = library.profiles.first(where: { $0.nodes.contains(where: { $0.id == selectedID }) }) {
            profileID = owner.id
        }
        persistSelection()
    }

    func selectLine(_ id: String) {
        guard lines.contains(where: { $0.id == id }) else { return }
        if active {
            guard ready, let controller else { return }
            guard let index = sessionNodes.firstIndex(where: { $0.id == id }) else {
                status = L("此线路未载入，请断开后选择", "This line is not loaded. Disconnect to select it.")
                return
            }
            Task {
                do {
                    guard self.controller === controller else { return }
                    try await controller.selectLine("line" + String(index))
                    guard self.controller === controller, ready else { return }
                    selectedID = id
                    persistSelection()
                } catch { status = L("切换线路失败", "Could not switch line") }
            }
        } else { selectedID = id; persistSelection() }
    }

    func refreshDiagnostics() {
        helper.diagnostics { [weak self] report in
            guard let self else { return }
            if !report.isEmpty {
                self.detailedDiagnostics = report
            } else if !self.diagnostic.isEmpty {
                self.detailedDiagnostics = self.diagnostic
            }
        }
    }

    func copyDiagnostics() -> Bool {
        let base = detailedDiagnostics.isEmpty ? diagnostic : detailedDiagnostics
        let report = [base, connectivity].filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard !report.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(report, forType: .string)
    }

    func removeService() {
        guard !active else { return }
        let alert = NSAlert()
        alert.messageText = L("卸载后台服务？", "Remove background service?")
        alert.addButton(withTitle: L("卸载", "Remove")); alert.addButton(withTitle: L("取消", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        status = helper.uninstall() ? L("后台服务已卸载", "Service removed") : L("卸载失败", "Removal failed")
    }

    func checkConnectivity() {
        guard !checking else { return }
        checking = true
        Task {
            let result = await Task.detached { ConnectivityCheck.run() }.value
            connectivity = result
            checking = false
            refreshDiagnostics()
        }
    }

    func quitApp() {
        guard active && requested else {
            NSApp.terminate(nil)
            return
        }
        session = UUID()
        status = L("正在停止并退出…", "Stopping before quit…")
        var terminated = false
        func finishQuit() {
            guard !terminated else { return }
            terminated = true
            NSApp.terminate(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { finishQuit() }
        helper.stop { [weak self] _ in
            self?.requested = false
            self?.active = false
            self?.ready = false
            finishQuit()
        }
    }

    func stop() {
        lineTest?.cancel()
        probe?.stop()
        guard active else { return }
        session = UUID()
        switchingMode = false
        modeError = ""
        ready = false
        if !requested { active = false; ready = false; return }
        status = L("正在停止…", "Stopping…")
        helper.stop { [weak self] ok in
            guard let self else { return }
            if ok {
                self.requested = false; self.active = false; self.ready = false
                self.controller = nil; self.monitor = nil; self.reading = nil
                self.status = L("已停止", "Stopped")
                self.refreshDiagnostics()
            } else { self.status = L("停止未确认，请重试", "Stop not confirmed. Please retry.") }
        }
    }

    private func poll(_ token: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.active, self.session == token else { return }
            self.helper.status { [weak self] ok, message in
                guard let self, self.session == token else { return }
                if self.switchingMode || message == "Switching" {
                    self.poll(token)
                    return
                }
                if ok {
                    if !self.ready {
                        self.modeError = ""
                        self.tunMode = message == "TUN"
                        self.status = self.tunMode ? L("TUN 已启动", "TUN started") : L("系统代理已启用", "System proxy enabled")
                        self.ready = true
                        self.diagnostic = self.status
                        UserDefaults.standard.set(self.tunMode, forKey: "lastReadyTunMode")
                        self.refreshDiagnostics()
                    }
                    if self.controller == nil && !self.controllerPending {
                        self.controllerPending = true
                        self.helper.controller { [weak self] config in
                            guard let self else { return }
                            self.controllerPending = false
                            guard self.session == token, let config else { return }
                            let c = MihomoControllerClient(config: config)
                            self.controller = c
                            self.monitor = TrafficMonitor(client: c)
                            self.sample(token, tick: 0)
                            if self.library.policy != .manual {
                                Task { await self.checkHealth(token) }
                            }
                        }
                    }
                    self.poll(token)
                } else if message == "Starting" || message == "Service unavailable" || message == "Route pending" {
                    self.ready = false
                    self.reading = nil
                    self.status = message == "Route pending"
                        ? L("等待 TUN 路由恢复，内核仍在运行", "Waiting for TUN route; core is still running")
                        : L("正在等待后台状态", "Waiting for service status")
                    self.diagnostic = self.status
                    self.poll(token)
                } else if message == "TUN startup error" {
                    self.diagnostic = message
                    self.refreshDiagnostics()
                    self.stop()
                } else {
                    self.requested = false; self.active = false; self.ready = false
                    self.controller = nil; self.monitor = nil; self.reading = nil
                    self.diagnostic = message; self.status = L("内核已退出：", "Core exited: ") + message
                    self.refreshDiagnostics()
                }
            }
        }
    }

    private func sample(_ token: UUID, tick: Int) {
        guard session == token, let monitor else { return }
        Task {
            if ready {
                let value = try? await monitor.sample()
                guard session == token else { return }
                reading = value
                // About ten minutes at the two-second sampling interval.
                if tick > 0 && tick % 300 == 0 && library.policy != .manual {
                    Task { await checkHealth(token) }
                }
            }
            guard session == token else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.sample(token, tick: tick + 1) }
        }
    }

    private func measure(_ controller: MihomoControllerClient, nodes: [StoredNode],
                         attempts: Int, token: UUID) async -> [String:ProxyHealth] {
        var results: [String:ProxyHealth] = [:]
        await withTaskGroup(of: (String, ProxyHealth?).self) { group in
            var next = 0
            func enqueue(_ i: Int) {
                let id = nodes[i].id
                group.addTask {
                    let health = try? await controller.health(proxy: "line" + String(i), attempts: attempts)
                    return (id, health)
                }
            }
            while next < min(4, nodes.count) { enqueue(next); next += 1 }
            while let (id, health) = await group.next() {
                if let health { results[id] = health }
                if Task.isCancelled || session != token || (active && !ready) || (attempts > 1 && library.effectiveRoutingMode == .direct) {
                    group.cancelAll()
                    break
                }
                if next < nodes.count { enqueue(next); next += 1 }
            }
        }
        return results
    }

    func testLines() {
        if let lineTest { lineTest.cancel(); probe?.stop(); return }
        guard !busy, !checking, autoProbeSession != session, let store,
              !active || (ready && controller != nil) else { return }
        let token = session, nodes = active ? sessionNodes : lines
        guard !nodes.isEmpty else { return }
        lineTest = Task {
            defer { lineTest = nil }
            do {
                var results = [String:Double]()
                for offset in stride(from: 0, to: nodes.count, by: 100) {
                    try Task.checkCancellation()
                    guard token == session else { return }
                    let batch = Array(nodes[offset..<min(offset + 100, nodes.count)])
                    let engine: MihomoControllerClient
                    defer { probe?.stop(); probe = nil }
                    if let controller, active { engine = controller }
                    else {
                        let temporary = LatencyProbe()
                        probe = temporary
                        engine = try await temporary.start(batch)
                    }
                    let samples = await measure(engine, nodes: batch, attempts: 1, token: token)
                    for (id, health) in samples { results[id] = health.latencyMS.map(Double.init) ?? -1 }
                }
                try Task.checkCancellation()
                guard token == session else { return }
                try await store.recordMany(results)
                await reload()
                if !active { status = L("延迟测试完成", "Latency test complete") }
            } catch {
                if session == token && !Task.isCancelled {
                    status = L("测延迟失败，请检查线路配置", "Latency test failed. Check your lines.")
                }
            }
        }
    }

    private func checkHealth(_ token: UUID) async {
        guard session == token, ready, !switchingMode, !checkingLines, autoProbeSession != token,
              library.effectiveRoutingMode != .direct, let controller, let selectedID,
              let current = sessionNodes.firstIndex(where: { $0.id == selectedID }) else { return }
        autoProbeSession = token
        defer { if autoProbeSession == token { autoProbeSession = nil } }
        func stillCurrent() -> Bool {
            session == token && ready && !switchingMode && self.selectedID == selectedID && library.effectiveRoutingMode != .direct
        }
        if library.policy == .failover {
            let initial = try? await controller.health(proxy: "line" + String(current), attempts: 1)
            guard stillCurrent(), initial?.latencyMS == nil else { return }
            var results: [String:Double] = [selectedID:-1]
            for (i, node) in sessionNodes.enumerated() where i != current {
                guard stillCurrent() else { return }
                let ms = try? await controller.health(proxy: "line" + String(i), attempts: 1).latencyMS
                guard stillCurrent() else { return }
                results[node.id] = ms.map(Double.init) ?? -1
                if ms != nil { selectLine(node.id); break }
            }
            if let store { try? await store.recordMany(results); await reload() }
        } else if library.policy == .fastest {
            let results = await measure(controller, nodes: sessionNodes, attempts: 3, token: token)
            guard stillCurrent() else { return }
            if let best = ProxyHealth.replacement(in: results, current: selectedID) {
                selectLine(best)
            }
            if let store {
                try? await store.recordMany(results.mapValues { $0.latencyMS.map(Double.init) ?? -1 })
                await reload()
            }
        }
    }

    private func connectionPool(selected: String) -> [StoredNode] {
        guard let first = lines.first(where: { $0.id == selected }) else { return [] }
        var result = [first]
        var seen: Set<String> = [first.id]
        var buckets = [library.profiles.first(where: { $0.id == profileID })?.nodes ?? []]
        if library.policy != .manual {
            let enabled = library.enabledCandidateProfileIDs
            buckets += library.profiles.filter {
                $0.id != profileID && enabled.contains($0.id)
            }.map(\.nodes)
        }
        var offset = 0
        while result.count < 100 && buckets.contains(where: { $0.count > offset }) {
            for bucket in buckets where bucket.count > offset {
                let node = bucket[offset]
                if seen.insert(node.id).inserted { result.append(node) }
                if result.count == 100 { break }
            }
            offset += 1
        }
        return result
    }

    func start() {
        guard !active, !busy, let selectedID else { return }
        modeError = ""
        sessionNodes = connectionPool(selected: selectedID)
        guard !sessionNodes.isEmpty else { return }
        let index = 0
        let dictionaries = sessionNodes.compactMap(\.dictionary)
        let routingMode = library.effectiveRoutingMode
        guard dictionaries.count == sessionNodes.count,
              let data = try? JSONSerialization.data(withJSONObject: [
                "nodes": dictionaries,
                "selected": index,
                "split": routingMode == .rule,
                "routingMode": routingMode.rawValue
              ], options: [.withoutEscapingSlashes]) else { return }
        let token = UUID()
        session = token; requested = false; active = true
        status = L("正在连接后台服务…", "Connecting to service…")
        helper.ensureInstalled { [weak self] installed in
            guard let self, self.session == token else { return }
            if !installed {
                let alert = NSAlert()
                alert.messageText = L("安装小付后台服务", "Install XiaoFu background service")
                alert.informativeText = L("首次安装或版本升级需要管理员授权。", "Installation or upgrade requires administrator authorization.")
                alert.addButton(withTitle: L("安装", "Install")); alert.addButton(withTitle: L("取消", "Cancel"))
                guard alert.runModal() == .alertFirstButtonReturn, self.helper.install() else {
                    self.active = false; self.status = L("安装已取消或失败", "Installation cancelled or failed"); return
                }
            }
            self.requested = true
            self.helper.start(node: data, tun: self.tunMode) { [weak self] ok, _ in
                guard let self, self.session == token else { return }
                if ok { self.poll(token) }
                else {
                    self.requested = false; self.active = false
                    self.status = L("后台启动失败", "Service startup failed")
                    self.refreshDiagnostics()
                }
            }
        }
    }
}
