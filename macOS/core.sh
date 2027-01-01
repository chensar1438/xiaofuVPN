#!/bin/bash
set -eu
mkdir -p build
cd build
if ! echo '49ef7ee8877093f645c1c3b233af7846411591fca2c02c95e9626ae558536acb  core.gz' | shasum -a 256 -c - 2>/dev/null; then
  curl -fsSL --retry 2 https://github.com/MetaCubeX/mihomo/releases/download/v1.19.36/mihomo-darwin-arm64-v1.19.36.gz -o core.gz
  echo '49ef7ee8877093f645c1c3b233af7846411591fca2c02c95e9626ae558536acb  core.gz' | shasum -a 256 -c -
fi
gzip -dc core.gz > mihomo
chmod +x mihomo
./mihomo -v

download_geodata() {
  local name="$1"
  local url="https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/${name}"
  if [ -s "$name" ]; then
    return 0
  fi
  echo "Downloading ${name}..."
  if curl -fsSL --retry 2 --connect-timeout 15 --max-time 120 "$url" -o "${name}.tmp"; then
    if [ -s "${name}.tmp" ]; then
      mv "${name}.tmp" "$name"
      return 0
    fi
  fi
  rm -f "${name}.tmp"
  echo "Warning: could not download ${name}; split routing will fall back to LAN + .cn." >&2
  return 0
}

download_geodata geoip.dat
download_geodata geosite.dat
