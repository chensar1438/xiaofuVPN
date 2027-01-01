# 小付 VPN macOS

公开的 v1.1.0（build 20）源码，适用于 Apple Silicon（M 系列）和 macOS 14 及以上。

## 构建

在 macOS 上安装 Xcode Command Line Tools，并确认 `swiftc` 可用。从仓库根目录运行以下命令。

```bash
cd macOS
bash build.sh
```

产物位于 `build/小付 VPN.app`。脚本会下载 Mihomo v1.19.36 并核对内核压缩包 SHA-256，同时下载 GeoIP / GeoSite 数据。默认使用本地临时签名。

## 打包

```bash
XIAOFU_OUT=build/v1.1.0 bash package-dmg.sh
```

具备 Apple Developer ID 证书时可设置 `SIGN_IDENTITY`，已配置公证凭据时可设置 `NOTARY_PROFILE`。证书和凭据保存在本机，不能提交到仓库。

## 验证

构建完成后运行以下命令。

```bash
bash smoke.sh
python3 verify-integration.py
```

测试使用虚构节点和本地回环服务，涵盖节点解析、WireGuard 配置转换、订阅模型、控制接口和断开状态延迟检测。测试不替代真实线路、TUN 路由和长期稳定性验证。

## v1.1.0 源码对应关系

本目录的程序文件、图标、构建脚本和测试文件来自本地提交 `4ad45270efb02c6f1ce47095614f84ec3823391a`，逐文件保持一致。公开仓库的 `mac-v1.1.0` 标签记录此次导入。

[下载已发布的安装包](https://github.com/chensar1438/xiaofuVPN/releases/tag/v1.1.0)

DMG SHA-256 为 `55e6aa38f568477517db426abb1b53dfbe8c9dfc498c3c237422f508608ccf0f`。已发布包未使用 Apple Developer ID 签名，也未经过 Apple 公证。

GeoIP / GeoSite 构建脚本使用上游 latest 数据，构建工具、数据版本和签名也会影响产物。因此从源码重新构建的 DMG 不保证与已发布 DMG 逐字节相同。

## 数据与目录

`build/` 为本地生成目录。个人订阅、WireGuard 配置、密钥、日志和缓存不属于公开源码。订阅由用户提供，应用通过 macOS 钥匙串保存。

Windows 客户端保留在仓库的 `XiaoFu/` 目录。

## 第三方组件

Mihomo v1.19.36 的源码与许可见 [上游版本](https://github.com/MetaCubeX/mihomo/tree/v1.19.36)。分流数据来自 [MetaCubeX/meta-rules-dat](https://github.com/MetaCubeX/meta-rules-dat)。
