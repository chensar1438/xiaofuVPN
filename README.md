<p align="center"><img src="./XiaoFu/cat.png" alt="小付 VPN 狐耳通讯员图标" width="100"></p>

# 小付 VPN

面向 Windows x64 的桌面代理客户端，基于 [Mihomo](https://github.com/MetaCubeX/mihomo) 构建。你可以在同一个窗口管理多份订阅和 WireGuard 配置，比较线路延迟，并查看哪些应用正在使用代理流量。

**[下载 Windows 客户端](https://github.com/chensar1438/xiaofuVPN/releases/latest)**　·　[使用说明](XiaoFu/使用说明.txt)　·　[反馈问题](https://github.com/chensar1438/xiaofuVPN/issues)

## 仓库目录

- `XiaoFu/`：客户端源码、运行组件及许可。
- `release-tools/`：安装包和发布工具。

## 快速开始

适用于 Windows x64，请保留 Microsoft Edge、Windows PowerShell 和 curl.exe。节点和订阅由用户自行提供。

1. 下载正式版中以 `-Setup.exe` 结尾的安装包并双击运行。安装版内置 Node.js，ZIP 便携版需自行安装 [Node.js 22](https://nodejs.org/en/download)。
2. 打开「订阅」，粘贴 HTTPS 订阅地址，或选择本地订阅文件、WireGuard `.conf` 文件。导入成功后自动加密保存。
3. 在线路页选择「自动选择」或指定线路。打开「日常上网」，点击「连接」。需要接管更多应用时，选择「虚拟网卡」。启动时 Windows 会为 TunBridge.exe 请求管理员授权，取消后仍可使用系统代理。

关闭窗口后，程序会留在系统托盘。点击托盘图标可返回主窗口，右键选择「退出小付 VPN」即可停止内核并退出。

## 选择连接方式

| 方式 | 适用场景 | 工作方式 |
| --- | --- | --- |
| 日常上网 | 浏览器等遵循系统代理的应用 | 配置 Windows 系统代理 |
| 虚拟网卡 | 游戏或忽略系统代理的应用 | 通过 TUN 接管流量，需要管理员授权 |
| 本地端口 | 已支持自定义代理的工具 | 两个开关都关闭时，在本机提供代理端口 |

使用「按规则分流」时，默认让局域网 IPv4、国内常用域名及已识别的国内 IP 直连，其余流量走所选线路。升级后旧版的应用直连名单不再生效。

## WireGuard

支持单个 Peer、包含 IPv4 默认路由 `0.0.0.0/0` 的标准客户端配置。请先在其他客户端停用同一隧道。需要固定出口时，直接选择该线路。需要自动选择或故障转移时，在「订阅 → 同时使用其他线路」添加备用订阅，再到「线路」选择策略。切换线路可能改变出口 IP。

## 线路与用量

- **延迟检测**　启动时自动检测当前订阅。检测完成后按延迟从低到高排列，也可手动复测。测量的是通过线路访问测试站的 HTTPS 响应时间。首站未通过时，会换用备用站并标注来源。
- **自动选择**　优先考虑探测失败次数较少的线路，再比较延迟中位数和抖动。故障转移遵循订阅原顺序。
- **省流选线**　默认开启。线路正常时暂停定时探测，连续出现连接错误时复核并尝试切换。
- **流量统计**　首页分别显示代理和直连用量估算，以及近 60 秒代理用量最高的应用。短连接可能漏计，套餐扣量以服务商为准。

| 线路标记 | 含义 |
| --- | --- |
| 🟢 良好 | 低于 200 ms |
| 🟡 一般 | 200–499 ms |
| 🔴 较慢 | 500 ms 及以上 |
| ⚫ 未通过 | 两个测试站均未返回有效响应 |
| ⚪ 未测 | 本轮尚无结果 |

## 订阅与隐私

支持 HTTPS 订阅、Clash / Mihomo YAML 和 JSON、Base64 订阅，以及 VLESS、VMess、Trojan、Shadowsocks 分享链接。每份订阅最多读取 100 条兼容线路。具体协议限制见[使用说明](XiaoFu/使用说明.txt)。

客户端通过 Windows DPAPI 在当前用户账户下加密保存订阅和 WireGuard 配置。请妥善保管原始配置文件。提交问题时，请遮盖订阅地址、节点凭据和个人信息。

## 获取更新

v1.0.2 及更早版本请从托盘退出后运行一次新版安装包。使用同一 Windows 账户即可恢复已加密保存的订阅。未保存的临时订阅请在退出前自行备份。

从 v1.1.0 开始，客户端默认每天检查 [GitHub Releases](https://github.com/chensar1438/xiaofuVPN/releases)。在弹窗中选择「立即更新」，客户端下载官方安装包并核对大小和 SHA-256，随后断开 VPN、安装并重启。可选「稍后提醒」「跳过此版本」，或在「订阅 → 客户端更新」手动检查。自定义更新源仅支持手动下载。便携版使用一键更新后会转为安装版，旧目录保留。

[发布指南](release-tools/发布指南.txt)

<details>
<summary>开发者构建说明</summary>

Windows PowerShell 中可用 .NET Framework C# 编译器重建启动器和辅助程序。订阅辅助程序使用 Go。

```powershell
Set-Location .\XiaoFu
$compiler = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $compiler /nologo /target:winexe /win32icon:cat.ico /reference:System.Management.dll /main:XiaoFu /out:小付VPN.exe Launcher.cs CloseWindow.cs
& $compiler /nologo /target:winexe /win32icon:cat.ico /out:TunBridge.exe TunBridge.cs
& $compiler /nologo /target:winexe /reference:System.Management.dll /out:CloseWindow.exe CloseWindow.cs
& $compiler /nologo /target:winexe /win32icon:cat.ico /out:Update.exe Update.cs
go build -trimpath -ldflags "-s -w" -o subscription.exe subscription.go
```

TUN 辅助程序会校验随包提供的 Mihomo 内核哈希。更换内核时需同步更新校验值。

</details>

## 第三方组件与许可

内核来自 [Mihomo v1.19.35](https://github.com/MetaCubeX/mihomo/tree/v1.19.35)，遵循 GPL-3.0 许可。安装程序使用 Inno Setup 制作。Node.js、Go 和 JS 依赖许可见随附文件。分流数据来自 [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat)。
