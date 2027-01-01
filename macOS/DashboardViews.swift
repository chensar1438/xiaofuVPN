import SwiftUI
import AppKit
import ServiceManagement

private func dashText(_ zh: String, _ en: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? zh : en
}

func routingTitle(_ mode: RoutingMode) -> String {
    switch mode {
    case .rule: return dashText("规则分流", "Rule")
    case .global: return dashText("全局代理", "Global")
    case .direct: return dashText("全部直连", "Direct")
    }
}

private func routingShortDetail(_ mode: RoutingMode, geoBundled: Bool) -> String {
    switch mode {
    case .rule: return geoBundled ? dashText("国内直连", "China direct") : dashText("局域网与 .cn 直连", "LAN & .cn direct")
    case .global: return dashText("全部走代理", "All proxied")
    case .direct: return dashText("不走代理", "No proxy")
    }
}

private func routingIcon(_ mode: RoutingMode) -> String {
    switch mode {
    case .rule: return "arrow.triangle.branch"
    case .global: return "globe.asia.australia"
    case .direct: return "arrow.right.circle"
    }
}

enum DashboardPage: String, CaseIterable, Identifiable {
    case home, lines, subscriptions, settings
    var id: Self { self }
    var title: String {
        switch self {
        case .home: return dashText("首页", "Home")
        case .lines: return dashText("线路", "Lines")
        case .subscriptions: return dashText("订阅", "Subscriptions")
        case .settings: return dashText("设置", "Settings")
        }
    }
    var icon: String {
        switch self {
        case .home: return "house"
        case .lines: return "server.rack"
        case .subscriptions: return "tray.and.arrow.down"
        case .settings: return "gearshape"
        }
    }
}

enum DashboardMode: String, CaseIterable, Identifiable {
    case system, tun
    var id: Self { self }
    var title: String { self == .system ? dashText("系统代理", "System proxy") : "TUN" }
    var detail: String {
        self == .system
            ? dashText("浏览器等应用使用系统代理", "Use the system proxy for compatible apps")
            : dashText("虚拟网卡自动路由", "Route traffic through a virtual interface")
    }
}

struct DashboardLine: Identifiable {
    let id: String
    var name: String
    var type: String
    var latency: Int? = nil
    var favorite = false
    var failed = false
}

struct DashboardSubscription: Identifiable {
    let id: String
    var name: String
    var count: Int
    var updated: String = ""
    var candidate = true
}

struct DashboardState {
    var lines: [DashboardLine] = []
    var selectedLineID: String? = nil
    var subscriptions: [DashboardSubscription] = []
    var selectedSubscriptionID: String? = nil
    var mode: DashboardMode = .system
    var active = false
    var ready = false
    var busy = false
    var checking = false
    var testing = false
    var status = ""
    var diagnostic = ""
    var detailedDiagnostics = ""
    var connectivity = ""
    var endpoint = "127.0.0.1:17893"
    var version = ""
    var upload = ""
    var download = ""
    var policy: RoutePolicy = .manual
    var refreshHours = 0
    var canRefresh = false
    var modeError = ""
    var routingMode: RoutingMode = .rule
    var geoDataBundled = false
    var autoCheckUpdates = true
    var checkingUpdate = false
    var downloadingUpdate = false
    var updateStatus = ""
    var availableUpdate: UpdateInfo? = nil
}

private let dashAccent = Color(red: 0, green: 0.48, blue: 0.44)

/// build.sh copies the original cat.png into the app bundle's Resources directory.
private struct DashboardCatIcon: View {
    private static let image: NSImage? = Bundle.main.url(forResource: "cat", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        Group {
            if let image = Self.image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "pawprint.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(dashAccent)
            }
        }
        .accessibilityHidden(true)
    }
}

struct DashboardView: View {
    var state: DashboardState
    let client: Client
    @State private var page: DashboardPage = .home

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Text(page.title).font(.title2.bold())
                    Spacer()
                    DashboardStatus(state: state)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
                GeometryReader { area in
                    ScrollView {
                        Group {
                            switch page {
                            case .home:
                                DashboardHome(state: state, client: client, compact: area.size.height < 480,
                                              showLines: { page = .lines }, showSettings: { page = .settings })
                            case .lines:
                                DashboardLines(state: state, client: client) { page = .subscriptions }
                            case .subscriptions:
                                DashboardSubscriptions(state: state, client: client)
                            case .settings:
                                DashboardSettings(state: state, client: client)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 20)
                    }
                }
                Divider()
                footer
            }
        }
        .tint(dashAccent)
        .frame(minWidth: 680, minHeight: 500)
    }

    private var sidebar: some View {
        VStack(spacing: 12) {
            DashboardCatIcon()
                .frame(width: 52, height: 52)
            Text("小付 VPN").font(.caption.bold())
            VStack(spacing: 0) {
                ForEach(DashboardPage.allCases) { item in
                    Button {
                        page = item
                    } label: {
                        VStack(spacing: 5) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: item.icon).font(.system(size: 19))
                                if item == .settings && state.availableUpdate != nil {
                                    Circle().fill(Color.orange).frame(width: 7, height: 7).offset(x: 4, y: -2)
                                }
                            }
                            Text(item.title).font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(page == item ? dashAccent.opacity(0.13) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(page == item ? dashAccent : Color.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
            Spacer()
        }
        .padding(.vertical, 12)
        .frame(width: 100)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(state.status.isEmpty ? (state.active ? dashText("运行中", "Running") : dashText("未连接", "Disconnected")) : state.status)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                if state.ready {
                    Text(dashText("关机或退出小付 VPN 前，请先断开连接。", "Disconnect before shutting down or quitting XiaoFu VPN."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !state.active && state.lines.isEmpty {
                Button(dashText("导入订阅", "Import subscription")) { page = .subscriptions }
                    .buttonStyle(.borderedProminent)
            } else {
                Button(state.active ? dashText("断开连接", "Disconnect") : dashText("连接", "Connect")) {
                    if state.active { client.stop() } else { client.start() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!state.active && (state.busy || state.selectedLineID == nil))
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }
}

struct DashboardStatus: View {
    var state: DashboardState
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(state.ready ? dashAccent : (state.active ? Color.orange : Color.gray))
                .frame(width: 8, height: 8)
            Text(state.ready ? dashText("已连接", "Connected") : (state.active ? dashText("连接中", "Connecting") : dashText("未连接", "Disconnected")))
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background((state.ready ? dashAccent : Color.gray).opacity(0.12), in: Capsule())
    }
}

private struct DashboardCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.secondary.opacity(0.15)))
    }
}

struct DashboardHome: View {
    var state: DashboardState
    let client: Client
    var compact: Bool
    var showLines: () -> Void
    var showSettings: () -> Void
    private var line: DashboardLine? { state.lines.first { $0.id == state.selectedLineID } }
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            if let update = state.availableUpdate {
                DashboardCard {
                    HStack {
                        Label(dashText("发现新版本 v", "New version v") + update.version, systemImage: "arrow.down.circle.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(dashAccent)
                        Spacer()
                        Button(dashText("立即更新", "Update now")) { client.downloadAndOpenUpdate() }
                            .buttonStyle(.borderedProminent)
                            .disabled(state.downloadingUpdate)
                        Button(dashText("详情", "Details")) { showSettings() }
                        Button(dashText("跳过", "Skip")) { client.skipAvailableUpdate() }
                            .buttonStyle(.borderless)
                    }
                }
            }
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Color(red: 0.04, green: 0.19, blue: 0.27), dashAccent],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                GeometryReader { geo in
                    ZStack(alignment: .bottomTrailing) {
                        Circle().fill(Color.mint.opacity(0.24))
                            .frame(width: 90, height: 90)
                            .position(x: geo.size.width * 0.82, y: geo.size.height * 0.36)
                        DashboardMountain().fill(Color.mint.opacity(0.24))
                        DashboardMountain().fill(Color(red: 0.04, green: 0.29, blue: 0.32))
                            .frame(height: geo.size.height * 0.52)
                    }
                }
                HStack {
                    Spacer(minLength: 0)
                    DashboardCatIcon()
                        .frame(width: compact ? 72 : 92, height: compact ? 72 : 92)
                }
                .padding(.trailing, 20)
                .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: compact ? 5 : 8) {
                    Text(line?.name ?? dashText("添加你的第一条线路", "Add your first line"))
                        .font(.title2.bold()).lineLimit(compact ? 1 : 2)
                    HStack(spacing: 12) {
                        Text(state.ready ? state.mode.title : dashText("准备连接", "Ready to connect"))
                            .font(.callout).foregroundStyle(.white.opacity(0.85))
                        if !state.lines.isEmpty {
                            Button(action: showLines) {
                                Label(dashText("换线路", "Change line"), systemImage: "arrow.left.arrow.right")
                                    .font(.callout.weight(.medium))
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(.white.opacity(0.16), in: Capsule())
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .foregroundStyle(.white)
                .padding(.trailing, compact ? 90 : 116)
                .padding(compact ? 14 : 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: compact ? 90 : 134)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            if state.ready {
                DashboardCard {
                    HStack {
                        Text(dashText("实时流量", "Live traffic")).font(.headline)
                        Spacer()
                        Label(state.upload.isEmpty ? "—" : state.upload, systemImage: "arrow.up")
                        Spacer()
                        Label(state.download.isEmpty ? "—" : state.download, systemImage: "arrow.down")
                    }.font(.callout.monospacedDigit())
                }
            }
            DashboardCard {
                HStack(spacing: 12) {
                    Text(dashText("连接模式", "Connection mode")).font(.headline)
                    ForEach(DashboardMode.allCases) { mode in
                        let selected = state.mode == mode
                        Button {
                            client.setTunnel(mode == .tun)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: mode == .system ? "globe" : "network")
                                Text(mode.title).font(.callout.weight(.medium))
                                if selected { Image(systemName: "checkmark.circle.fill") }
                            }
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                            .frame(maxWidth: .infinity, minHeight: compact ? 32 : 38)
                            .background(selected ? dashAccent.opacity(0.2) : Color.secondary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(mode.detail)
                        .disabled(state.busy || (state.active && !state.ready))
                    }
                }
                if !state.modeError.isEmpty {
                    Text(state.modeError).font(.caption).foregroundStyle(.orange)
                }
            }
            DashboardCard {
                Text(dashText("流量分流", "Traffic routing")).font(.headline)
                HStack(spacing: 10) {
                    ForEach(RoutingMode.allCases) { mode in
                        let selected = state.routingMode == mode
                        Button {
                            client.setRoutingMode(mode)
                        } label: {
                            VStack(spacing: 4) {
                                Label(routingTitle(mode), systemImage: routingIcon(mode))
                                    .font(.callout.weight(.medium))
                                Text(routingShortDetail(mode, geoBundled: state.geoDataBundled))
                                    .font(.caption2)
                                    .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, compact ? 6 : 10)
                            .padding(.horizontal, 6)
                            .contentShape(Rectangle())
                            .background(selected ? dashAccent : Color.secondary.opacity(0.1),
                                        in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .disabled(state.busy || (state.active && !state.ready))
                    }
                }
            }
        }
    }
}

private struct DashboardMountain: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(0,0.92),(0.19,0.68),(0.28,0.75),(0.48,0.33),(0.68,0.69),(0.84,0.46),(1,0.6),(1,1),(0,1)]
        var path = Path()
        for (i, point) in points.enumerated() {
            let p = CGPoint(x: rect.width * point.0, y: rect.height * point.1)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}

struct DashboardLines: View {
    var state: DashboardState
    let client: Client
    var showSubscriptions: () -> Void
    @State private var search = ""
    @State private var favoritesOnly = false
    @State private var sortLatency = false
    private var filtered: [DashboardLine] {
        guard state.lines.count > 1 else { return state.lines }
        if !favoritesOnly && search.isEmpty && !sortLatency { return state.lines }
        let result = state.lines.filter {
            (!favoritesOnly || $0.favorite) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
        return sortLatency ? result.sorted { ($0.latency ?? Int.max) < ($1.latency ?? Int.max) } : result
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let visible = filtered
            HStack {
                Text("\(visible.count) " + dashText("条线路", "lines")).font(.headline)
                Spacer()
                if state.testing { ProgressView().controlSize(.small) }
                Button(state.testing ? dashText("取消测试", "Cancel test") : dashText("测延迟", "Measure latency")) {
                    client.testLines()
                }
                .disabled(!state.testing && (state.busy || state.checking || state.lines.isEmpty || (state.active && !state.ready)))
            }
            Picker(dashText("选线策略", "Route policy"), selection: Binding(
                get: { state.policy }, set: { client.setPolicy($0) })) {
                    Text(dashText("手动", "Manual")).tag(RoutePolicy.manual)
                    Text(dashText("自动最快", "Fastest")).tag(RoutePolicy.fastest)
                    Text(dashText("故障转移", "Failover")).tag(RoutePolicy.failover)
                }.disabled(state.active || state.busy)
            if state.lines.count > 1 {
                TextField(dashText("搜索线路名称", "Search lines"), text: $search)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Toggle(dashText("仅收藏", "Favorites only"), isOn: $favoritesOnly).toggleStyle(.checkbox)
                    Spacer()
                    Picker(dashText("排序", "Sort"), selection: $sortLatency) {
                        Text(dashText("默认顺序", "Default order")).tag(false)
                        Text(dashText("延迟优先", "Lowest latency")).tag(true)
                    }.labelsHidden().frame(maxWidth: 170)
                }
            }
            if visible.isEmpty {
                DashboardCard {
                    Text(state.lines.isEmpty ? dashText("尚未导入线路", "No lines imported") : dashText("没有匹配的线路", "No matching lines"))
                    if state.lines.isEmpty {
                        Button(dashText("前往订阅", "Open subscriptions")) { showSubscriptions() }
                    }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                ForEach(visible) { line in
                    DashboardCard {
                        HStack(alignment: .top) {
                            Button {
                                client.selectLine(line.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(line.name).font(.headline).lineLimit(2)
                                    Text(line.type.uppercased()).font(.caption).foregroundStyle(.secondary)
                                    if let ms = line.latency {
                                        Text("\(ms) ms").font(.caption.monospacedDigit()).foregroundStyle(ms < 200 ? dashAccent : Color.orange)
                                    } else {
                                        Text(line.failed ? dashText("未通过", "Failed") : dashText("未测", "Untested"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(state.busy)
                            Button {
                                client.favorite(line.id)
                            } label: {
                                Image(systemName: line.favorite ? "star.fill" : "star")
                                    .foregroundStyle(line.favorite ? Color.orange : Color.secondary)
                            }.buttonStyle(.plain)
                        }
                        if line.id == state.selectedLineID {
                            Label(dashText("已选择", "Selected"), systemImage: "checkmark.circle.fill")
                                .font(.caption).foregroundStyle(dashAccent)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(line.id == state.selectedLineID ? dashAccent : .clear, lineWidth: 2))
                }
            }
        }
    }
}

struct DashboardSubscriptions: View {
    var state: DashboardState
    let client: Client
    private var showCandidates: Bool { state.policy != .manual && state.subscriptions.count > 1 }
    @State private var source = ""
    @State private var customName = ""
    @State private var renamingID: String? = nil
    @State private var renameDraft = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DashboardCard {
                HStack {
                    Text(dashText("我的订阅", "My subscriptions")).font(.headline)
                    Spacer()
                    Button(dashText("更新", "Refresh")) { client.refresh() }
                        .disabled(state.active || state.busy || !state.canRefresh)
                }
                if state.canRefresh {
                    Picker(dashText("断开时自动更新", "Refresh while disconnected"), selection: Binding(
                        get: { state.refreshHours }, set: { client.setRefresh($0) })) {
                        Text(dashText("手动", "Manual")).tag(0)
                        Text(dashText("每 6 小时", "Every 6 hours")).tag(6)
                        Text(dashText("每 12 小时", "Every 12 hours")).tag(12)
                        Text(dashText("每天", "Daily")).tag(24)
                    }.disabled(state.active || state.busy)
                }
                if state.subscriptions.isEmpty {
                    Text(dashText("暂无订阅", "No subscriptions")).foregroundStyle(.secondary)
                }
                if showCandidates {
                    Text(dashText("当前订阅始终参与选线，勾选其他订阅作为备用。", "The current subscription is always included. Check others for backup routes."))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(dashText("全部参与自动选线", "Use all subscriptions for automatic selection")) {
                        client.allCandidates()
                    }.disabled(state.active || state.busy)
                }
                ForEach(state.subscriptions) { sub in
                    HStack {
                        if showCandidates {
                            let current = sub.id == state.selectedSubscriptionID
                            Toggle(dashText("参与自动选线", "Include in automatic selection"), isOn: Binding(
                                get: { current || sub.candidate }, set: { client.setCandidate(sub.id, enabled: $0) }))
                                .labelsHidden().toggleStyle(.checkbox)
                                .disabled(current)
                                .accessibilityLabel(dashText("参与自动选线", "Include in automatic selection"))
                        }
                        if renamingID == sub.id {
                            TextField(dashText("订阅名称", "Subscription name"), text: $renameDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit {
                                    client.renameProfile(sub.id, name: renameDraft)
                                    renamingID = nil
                                }
                            Button(dashText("保存", "Save")) {
                                client.renameProfile(sub.id, name: renameDraft)
                                renamingID = nil
                            }
                            Button(dashText("取消", "Cancel")) { renamingID = nil }
                                .buttonStyle(.borderless)
                        } else {
                            Button {
                                client.selectProfile(sub.id)
                            } label: {
                                Label(sub.name, systemImage: sub.id == state.selectedSubscriptionID ? "checkmark.circle.fill" : "circle")
                            }.buttonStyle(.plain)
                            Spacer()
                            Text("\(sub.count) " + dashText("条", "lines")).font(.caption).foregroundStyle(.secondary)
                            Button {
                                renameDraft = sub.name
                                renamingID = sub.id
                            } label: {
                                Image(systemName: "pencil")
                            }.buttonStyle(.borderless).accessibilityLabel(dashText("重命名订阅", "Rename subscription"))
                            Button(role: .destructive) { client.removeProfile(sub.id) } label: {
                                Image(systemName: "trash")
                            }.buttonStyle(.borderless).accessibilityLabel(dashText("删除订阅", "Remove subscription"))
                        }
                    }.disabled(state.active || state.busy)
                    if !sub.updated.isEmpty { Text(sub.updated).font(.caption).foregroundStyle(.secondary) }
                }
            }
            DashboardCard {
                HStack {
                    Text(dashText("添加订阅或节点", "Add subscription or nodes")).font(.headline)
                    Spacer()
                    Button(dashText("选择文件", "Choose file")) { client.pickFile() }
                }
                TextField(dashText("自定义名称（可选）", "Custom name (optional)"), text: $customName)
                    .textFieldStyle(.roundedBorder)
                Text(dashText("粘贴订阅地址、分享链接或 Clash YAML / WireGuard 配置内容。", "Paste a subscription URL, share links, Clash YAML, or WireGuard config."))
                    .font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $source)
                    .font(.body.monospaced()).frame(height: 115)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)))
                    .privacySensitive()
                HStack {
                    Spacer()
                    Button(dashText("导入", "Import")) {
                        client.importText(source, customName: customName.isEmpty ? nil : customName)
                        customName = ""
                    }
                        .buttonStyle(.borderedProminent)
                        .disabled(source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.active || state.busy)
                }
            }
        }
        .onChange(of: state.active) { _, active in if active { source = "" } }
    }
}

struct DashboardSettings: View {
    var state: DashboardState
    let client: Client

    @State private var copyResult: Bool?
    @State private var copyReset: Task<Void, Never>?

    private struct LoginStartupSettings: View {
        @State private var status = SMAppService.mainApp.status
        @State private var errorMessage = ""

        var body: some View {
            DashboardCard {
                Text(dashText("登录启动", "Launch at login")).font(.headline)
                Toggle(dashText("登录 Mac 时自动启动", "Start automatically when I log in"), isOn: Binding(
                    get: { status == .enabled || status == .requiresApproval },
                    set: { setEnabled($0) }
                ))
                Text(dashText("登录后在菜单栏运行，不自动连接 VPN。", "Runs in the menu bar at login without connecting to the VPN."))
                    .font(.caption).foregroundStyle(.secondary)
                if status == .requiresApproval {
                    Text(dashText("需要在系统设置中批准登录项。", "Approval is required in System Settings."))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(dashText("打开登录项设置", "Open Login Items Settings")) {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                } else if status == .notFound {
                    Text(dashText("无法找到应用的登录项。", "The app login item could not be found."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !errorMessage.isEmpty {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }
            }
            .onAppear { refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refresh()
            }
        }

        private func refresh() {
            status = SMAppService.mainApp.status
        }

        private func setEnabled(_ enabled: Bool) {
            errorMessage = ""
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            refresh()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LoginStartupSettings()
            DashboardCard {
                HStack {
                    Text(dashText("客户端更新", "Client updates")).font(.headline)
                    Spacer()
                    if !state.version.isEmpty {
                        Text(state.version).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Button(dashText("检查更新", "Check for updates")) { client.checkForUpdates(manual: true) }
                        .disabled(state.checkingUpdate || state.downloadingUpdate)
                }
                Toggle(dashText("每天自动检查一次", "Check automatically daily"), isOn: Binding(
                    get: { state.autoCheckUpdates },
                    set: client.setUpdateSettings))
                if !state.updateStatus.isEmpty {
                    Text(state.updateStatus).font(.callout).foregroundStyle(.secondary)
                }
                if let update = state.availableUpdate {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(update.title) (v\(update.version))").font(.callout.bold())
                        if !update.notes.isEmpty {
                            ScrollView {
                                Text(update.notes)
                                    .font(.caption)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 90)
                        }
                        HStack {
                            Button(dashText("下载并打开安装包", "Download & open installer")) { client.downloadAndOpenUpdate() }
                                .buttonStyle(.borderedProminent)
                                .disabled(state.downloadingUpdate)
                            Button(dashText("打开发布页", "Open release page")) { client.openReleasePage() }
                            Button(dashText("跳过此版本", "Skip version")) { client.skipAvailableUpdate() }
                        }
                    }
                    .padding(10)
                    .background(dashAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                }
            }

            DashboardCard {
                HStack {
                    Text(dashText("连接诊断", "Diagnostics")).font(.headline)
                    Spacer()
                    Button(dashText("检查 GPT 与谷歌联网", "Check GPT & Google connectivity")) { client.checkConnectivity() }
                        .disabled(!state.ready || state.checking)
                }
                if !state.connectivity.isEmpty {
                    Text(state.connectivity)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
                DisclosureGroup(dashText("运行日志", "Runtime logs")) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Button(dashText("刷新日志", "Refresh logs")) { client.refreshDiagnostics() }
                            Button(dashText("复制全部", "Copy all")) {
                                copyReset?.cancel()
                                copyResult = client.copyDiagnostics()
                                copyReset = Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(2))
                                    if !Task.isCancelled { copyResult = nil }
                                }
                            }
                            .disabled(state.diagnostic.isEmpty && state.detailedDiagnostics.isEmpty && state.connectivity.isEmpty)
                            if let copyResult {
                                Text(copyResult ? dashText("已复制", "Copied") : dashText("复制失败", "Copy failed"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        let logs = state.detailedDiagnostics.isEmpty ? state.diagnostic : state.detailedDiagnostics
                        if !logs.isEmpty {
                            ScrollView {
                                Text(logs)
                                    .font(.caption.monospaced())
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 160)
                            .padding(8)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(.top, 6)
                }
            }

            DashboardCard {
                DisclosureGroup(dashText("高级设置", "Advanced settings")) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("HTTP / SOCKS5  ·  \(state.endpoint)")
                            .font(.callout.monospaced()).textSelection(.enabled)
                        Button(dashText("卸载后台服务", "Remove background service"), role: .destructive) { client.removeService() }
                            .disabled(state.active || state.busy)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
                }
            }
        }
    }
}
