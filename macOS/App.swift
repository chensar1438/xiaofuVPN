import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Carbon

func L(_ zh: String, _ en: String) -> String {
    let lang = Locale.preferredLanguages.first ?? "en"
    return lang.hasPrefix("zh") ? zh : en
}

@MainActor final class FileFormatFilter: NSObject {
    let panel: NSOpenPanel
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    let view = NSStackView()
    init(panel: NSOpenPanel) {
        self.panel = panel
        super.init()
        popup.addItems(withTitles: [L("WireGuard 配置（.conf）", "WireGuard configuration (.conf)"),
                                    L("所有文件", "All files")])
        popup.target = self
        popup.action = #selector(changeFormat)
        let label = NSTextField(labelWithString: L("文件格式", "File format"))
        view.orientation = .horizontal
        view.spacing = 10
        view.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        view.addArrangedSubview(label)
        view.addArrangedSubview(popup)
        view.frame = NSRect(x: 0, y: 0, width: 340, height: 44)
    }
    @objc func changeFormat() { apply() }
    func apply() {
        if popup.indexOfSelectedItem == 0, let conf = UTType(filenameExtension: "conf") {
            panel.allowedContentTypes = [conf]
        } else {
            panel.allowedContentTypes = []
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var reopenMainWindow: (() -> Void)?
    var onWillTerminate: (() -> Void)?

    private var loginLaunch = false

    private var isLoginEvent: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication &&
            event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        loginLaunch = isLoginEvent
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        loginLaunch = loginLaunch || isLoginEvent
        hideLoginWindowIfNeeded()
    }

    func hideLoginWindowIfNeeded() {
        guard loginLaunch else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.loginLaunch,
                  let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.title == "小付 VPN" }) else { return }
            self.loginLaunch = false
            window.orderOut(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        loginLaunch = false
        if !flag {
            reopenMainWindow?()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }
}

struct Home: View {
    @ObservedObject var client: Client
    var body: some View {
        DashboardView(state: client.dashboard, client: client)
            .task { await client.initialize() }
    }
}

struct MenuBarContent: View {
    @ObservedObject var client: Client
    @Environment(\.openWindow) private var openWindow

    private func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "main")
    }

    var body: some View {
        let state = client.dashboard
        let lines = state.lines
        let currentLineName = lines.first { $0.id == client.selectedID }?.name ?? L("未选择线路", "No line selected")
        Text(client.switchingMode ? client.status : client.ready
             ? L("已连接 · ", "Connected · ") + (client.tunMode ? "TUN" : L("系统代理", "System Proxy"))
             : (client.active ? L("连接中…", "Connecting…") : L("未连接", "Disconnected")))
        Text(L("线路：", "Line: ") + currentLineName)
        if client.ready, client.reading != nil {
            Text("↑ \(state.upload)  ↓ \(state.download)")
        }
        Divider()
        if client.active {
            Button(L("断开连接", "Disconnect")) { client.stop() }
        } else {
            Button(L("连接", "Connect")) { client.start() }
                .disabled(client.busy || client.selectedID == nil)
        }
        Menu(L("连接模式", "Connection Mode")) {
            ForEach(DashboardMode.allCases) { mode in
                Button((client.tunMode == (mode == .tun) ? "✓ " : "") + mode.title) {
                    client.setTunnel(mode == .tun)
                }
            }
        }.disabled(client.busy || (client.active && !client.ready))
        Menu(L("流量分流", "Traffic Routing")) {
            ForEach(RoutingMode.allCases) { mode in
                let title = mode == .rule ? L("规则分流（国内直连）", "Rule (China Direct)") : routingTitle(mode)
                Button((client.library.effectiveRoutingMode == mode ? "✓ " : "") + title) { client.setRoutingMode(mode) }
            }
        }.disabled(client.busy || (client.active && !client.ready))
        if !lines.isEmpty {
            let favorites = lines.lazy.filter(\.favorite).prefix(25)
            let menuLines = Array(favorites) + lines.lazy.filter { !$0.favorite }.prefix(25 - favorites.count)
            Menu(L("切换线路", "Switch Line")) {
                ForEach(menuLines) { node in
                    Button {
                        client.selectLine(node.id)
                    } label: {
                        let mark = node.id == client.selectedID ? "✓ " : ""
                        let ms = client.library.health[node.id]?.latency.map { " (\(Int($0)) ms)" } ?? ""
                        Text(mark + node.name + ms)
                    }
                    .disabled(client.busy)
                }
            }
        }
        Divider()
        Button(L("打开小付 VPN", "Open XiaoFu VPN")) { showMainWindow() }
        Divider()
        Button(L("退出小付 VPN", "Quit XiaoFu VPN")) { client.quitApp() }
    }
}

@main struct XiaoFu: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var client = Client()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("小付 VPN", id: "main") {
            Home(client: client)
                .onAppear {
                    delegate.hideLoginWindowIfNeeded()
                    delegate.reopenMainWindow = {
                        NSApp.activate(ignoringOtherApps: true)
                        openWindow(id: "main")
                    }
                    delegate.onWillTerminate = { [weak client] in
                        client?.stop()
                    }
                }
        }
        .defaultSize(width: 880, height: 660)

        MenuBarExtra {
            MenuBarContent(client: client)
                .task { await client.initialize() }
        } label: {
            Image(systemName: client.ready
                  ? "shield.lefthalf.filled"
                  : (client.active ? "shield" : "shield.slash"))
                .help("小付 VPN")
        }
        .menuBarExtraStyle(.menu)
    }
}
