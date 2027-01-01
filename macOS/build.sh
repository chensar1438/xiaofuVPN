#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash core.sh
app="${XIAOFU_OUT:-build}/小付 VPN.app/Contents"
mkdir -p "$app"/{MacOS,Resources}
cp build/mihomo "$app/MacOS/"
mkdir -p build/cat.iconset
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" cat.png --out build/cat.iconset/icon_${size}x${size}.png >/dev/null
  sips -z "$((2*size))" "$((2*size))" cat.png --out build/cat.iconset/icon_${size}x${size}@2x.png >/dev/null
done
iconutil -c icns build/cat.iconset -o "$app/Resources/cat.icns"
mkdir -p "$app/Resources/en.lproj" "$app/Resources/zh-Hans.lproj"
sips -z 192 192 cat.png --out "$app/Resources/cat.png" >/dev/null
if [ -s build/geoip.dat ]; then cp build/geoip.dat "$app/Resources/geoip.dat"; fi
if [ -s build/geosite.dat ]; then cp build/geosite.dat "$app/Resources/geosite.dat"; fi
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>XiaoFu</string>
<key>CFBundleIdentifier</key><string>local.xiaofu.mac</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
<key>CFBundleName</key><string>小付 VPN</string>
<key>CFBundleIconFile</key><string>cat</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1.0</string>
<key>CFBundleVersion</key><string>20</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
mkdir -p "$app/Library/Helpers"
cp local.xiaofu.helper.plist "$app/Resources/"
flags=(-target arm64-apple-macosx14.0 -Osize -whole-module-optimization -Xlinker -dead_strip -Xlinker -x)
swiftc "${flags[@]}" -parse-as-library HelperProtocol.swift HelperDaemon.swift TrafficMonitor.swift Nodes.swift WireGuard.swift -o "$app/Library/Helpers/XiaoFuHelper"
swiftc "${flags[@]}" App.swift Client.swift DashboardViews.swift SubscriptionStore.swift TrafficMonitor.swift Nodes.swift WireGuard.swift HelperProtocol.swift HelperClient.swift ConnectivityCheck.swift UpdateChecker.swift LatencyProbe.swift -o "$app/MacOS/XiaoFu"

SIGN_IDENTITY="${SIGN_IDENTITY:--}"
if [ "$SIGN_IDENTITY" = "-" ]; then
  codesign --force --deep --sign - "$app/.."
else
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app/.."
fi
codesign --verify --deep --strict "$app/.."
