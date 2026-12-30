#!/usr/bin/env bash
# 构建 Hello.app 并打包为 DMG（当前机器架构，默认 ad-hoc 签名，适合内部分发）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="0.1.0"
APP_NAME="Hello"
APP_DIR="$ROOT/build/$APP_NAME.app"
DMG_STAGING="$ROOT/build/dmg-staging"
DMG_OUT="$ROOT/build/Hello-${VERSION}.dmg"

echo "==> Swift release build"
swift build -c release

echo "==> 组装 $APP_NAME.app"
rm -rf "$APP_DIR" "$DMG_STAGING" "$DMG_OUT"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp ".build/release/HelloMac" "$APP_DIR/Contents/MacOS/HelloMac"
chmod +x "$APP_DIR/Contents/MacOS/HelloMac"
cp "$ROOT/Packaging/Info.plist" "$APP_DIR/Contents/Info.plist"
cp -R "$ROOT/Sources/HelloMac/Resources/editor" "$APP_DIR/Contents/Resources/editor"
cp "$ROOT/Sources/HelloMac/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

echo "==> ad-hoc 签名"
codesign --force --deep --sign - --identifier "com.rickywuwu.hello.native" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR" || true

echo "==> 制作 DMG"
mkdir -p "$DMG_STAGING"
cp -R "$APP_DIR" "$DMG_STAGING/$APP_NAME.app"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG_OUT" >/dev/null

echo "DMG 已生成: $DMG_OUT"
echo "App 已生成: $APP_DIR"
