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

## CFPilot 订阅

从本人面板复制自适应或 Clash 订阅，在「订阅」中导入。配置存储为可选项。Windows DPAPI 将保存的内容绑定到当前用户，更新前经 Mihomo 校验。可选 6、12 或 24 小时自动更新，运行中且断开时生效。

- 支持当前部署的 VLESS / Trojan WS 或 TCP 线路。支持 GeoSite、GeoIP、域名及常见 CIDR 规则，代理目标统一交给当前策略选择。
- 「线路」支持搜索、收藏、延迟排序和单条下载测速，每次下载最多 4 MiB。速度为包含建连的平均值。
- 已连接时可以切换线路和分流模式。更换系统代理或 TUN 接管方式前需断开。
- 关闭窗口后仍可从小猫托盘图标打开、断开或退出。启动时会检查上次异常退出留下的代理记录。

分流数据来自 [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat) 的 geosite.dat 和 geoip-lite.dat。文件只包含应用和公开数据库，订阅和后台密码需自行保管。
