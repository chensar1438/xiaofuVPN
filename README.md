<img src="cat.png" width="96" alt="小付 VPN 小猫图标">

# 小付 VPN

Windows x64 桌面客户端，使用 Mihomo 和 Microsoft Edge 应用窗口。

## 启动

下载并解压完整仓库，安装 Node.js 22（加入 PATH），保留 Microsoft Edge、Windows PowerShell 和系统 curl。双击 **小付VPN.exe**。首次使用在「订阅」页粘贴自己的订阅，选择线路后连接。请勿提交订阅、密码或运行日志。

详见 [使用说明](使用说明.txt)。程序未签名，TUN 为实验功能。

## 重建启动器

在客户端目录运行 PowerShell。应用图标包含 16 至 256 像素的多种尺寸。

```powershell
& "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /win32icon:cat.ico /out:小付VPN.exe Launcher.cs
go build -trimpath -ldflags "-s -w" -o subscription.exe subscription.go
```

内核来自 [Mihomo v1.19.35](https://github.com/MetaCubeX/mihomo/tree/v1.19.35)，遵循其 GPL-3.0 许可。Go 和 JS 依赖许可见随附文件。
