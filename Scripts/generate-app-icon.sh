#!/usr/bin/env bash
# 从五色圆环原图重建 macOS 图标。日常打包直接使用已生成的 AppIcon.icns。
set -euo pipefail
cd "$(dirname "$0")/.."

tmp="$(mktemp -d -t hello-app-icon)"
trap 'rm -rf "$tmp"' EXIT
iconset="$tmp/AppIcon.iconset"
mkdir "$iconset"

# 保留原图透明边缘，白色底板在 128 像素的图标中约占 107 像素。
master="$iconset/icon_512x512@2x.png"
sips -z 930 930 -p 1024 1024 Packaging/AppIcon.png --out "$master" >/dev/null
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$master" --out "$iconset/icon_${size}x${size}.png" >/dev/null
  if [[ "$size" != 512 ]]; then
    pixels=$((size * 2))
    sips -z "$pixels" "$pixels" "$master" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
  fi
done
iconutil -c icns "$iconset" -o "$tmp/AppIcon.icns"
mv "$tmp/AppIcon.icns" Sources/HelloMac/Resources/AppIcon.icns
