<img src="cat.png" width="96" alt="小付 VPN 小猫图标">

# 小付 VPN v1.0.1

Windows x64 桌面客户端，使用 Mihomo 内核。

## 启动

下载 [v1.0.1 客户端 ZIP](../../releases/tag/v1.0.1) 并完整解压，准备 Node.js 22、Microsoft Edge、Windows PowerShell 和系统 curl.exe，双击 **小付VPN.exe**。在「订阅」页导入自己的订阅，选择线路后连接。

## 功能

- 支持 HTTPS 订阅、Clash YAML / JSON、Base64 和 VLESS、Trojan、VMess、Shadowsocks 节点。支持 Reality、Vision 及多份订阅。
- 每条线路采样三次，显示延迟中位数、抖动和失败率。自动选择综合稳定性、延迟及已有下载结果。故障转移按订阅顺序选择可用线路。
- 支持并发延迟及下载测试。默认下载样本为每条 64 KiB。省流选线默认开启，正常使用时暂停定时探测。首页可查看应用代理用量，也可在按规则分流时为指定应用配置直连。
- 日常上网使用 Windows 系统代理。开启 TUN 时由 Windows 弹出管理员授权。
- 可选用 Windows DPAPI 加密保存订阅。托盘退出会关闭客户端窗口并停止内核。

详见 [使用说明](使用说明.txt)。请自行保管订阅链接和节点凭据。

## 更新提醒

在「订阅 → 客户端更新」设置发布者提供的 HTTPS 公告地址。客户端默认每日检查版本，在界面显示说明和下载入口。发布时可使用随 Release 提供的发布助手，将生成的 ZIP 和 latest.json 上传到同一个 HTTPS 目录。

## 构建

Windows PowerShell 中可用 .NET Framework C# 编译器重建启动器和辅助程序。订阅辅助程序使用 Go。

```powershell
$compiler = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $compiler /nologo /target:winexe /win32icon:cat.ico /out:小付VPN.exe Launcher.cs
& $compiler /nologo /target:winexe /win32icon:cat.ico /out:TunBridge.exe TunBridge.cs
& $compiler /nologo /target:winexe /reference:System.Management.dll /out:CloseWindow.exe CloseWindow.cs
go build -trimpath -ldflags "-s -w" -o subscription.exe subscription.go
```

TUN 辅助程序会校验随包提供的 Mihomo 内核哈希。更换内核时需同步更新校验值。

## 许可与数据

内核来自 [Mihomo v1.19.35](https://github.com/MetaCubeX/mihomo/tree/v1.19.35)，遵循 GPL-3.0 许可。Go 和 JS 依赖许可见随附文件。分流数据来自 [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat)。
