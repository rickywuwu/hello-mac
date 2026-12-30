#!/usr/bin/env bash
# 构建 Hello.app 并打包为 DMG。
# 默认使用本机 Developer ID Application 证书签名，启用 Hardened Runtime 并提交 Apple 公证与 stapler。
# 仅内部分发时可显式使用 HELLO_ADHOC=1 回到 ad-hoc 签名（不公证）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="Hello"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Packaging/Info.plist")"
APP_DIR="$ROOT/build/$APP_NAME.app"
APP_ZIP="$ROOT/build/$APP_NAME-app.zip"
DMG_STAGING="$ROOT/build/dmg-staging"
DMG_OUT="$ROOT/build/Hello-${VERSION}.dmg"
ENTITLEMENTS="$ROOT/Packaging/Hello.entitlements"

echo "==> Swift release build"
swift build -c release

echo "==> 组装 $APP_NAME.app"
rm -rf "$APP_DIR" "$APP_ZIP" "$DMG_STAGING" "$DMG_OUT"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp ".build/release/HelloMac" "$APP_DIR/Contents/MacOS/HelloMac"
chmod +x "$APP_DIR/Contents/MacOS/HelloMac"
cp "$ROOT/Packaging/Info.plist" "$APP_DIR/Contents/Info.plist"
cp -R "$ROOT/Sources/HelloMac/Resources/editor" "$APP_DIR/Contents/Resources/editor"
cp "$ROOT/Sources/HelloMac/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

SIGN_IDENTITY="${HELLO_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" && "${HELLO_ADHOC:-0}" != "1" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -n 1)"
fi

if [[ "${HELLO_ADHOC:-0}" == "1" ]]; then
  echo "==> ad-hoc 签名（内部使用，不公证）"
  codesign --force --deep --sign - --identifier "com.rickywuwu.hello.native" "$APP_DIR"
  codesign --verify --deep --strict --verbose=2 "$APP_DIR"
else
  if [[ -z "$SIGN_IDENTITY" ]]; then
    cat >&2 <<'EOF'
未找到 Developer ID Application 签名证书。

请先完成以下准备：
1. 在 Apple Developer 账号创建 Developer ID Application 证书并安装到登录钥匙串：
   security find-identity -v -p codesigning
2. 配置 notarytool 公证凭据（推荐保存为 keychain profile）：
   xcrun notarytool store-credentials hello-mac-notary \
     --apple-id "你的 Apple ID" --team-id "你的 Team ID" --password "App 专用密码"
3. 重新执行：
   ./Scripts/build-dmg.sh

也可以显式环境变量覆盖：
  HELLO_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)"
  HELLO_NOTARY_PROFILE="hello-mac-notary"

仅内部分发可使用：HELLO_ADHOC=1 ./Scripts/build-dmg.sh
EOF
    exit 1
  fi

  echo "==> Developer ID 签名：$SIGN_IDENTITY"
  codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$APP_DIR"
  codesign --verify --deep --strict --verbose=2 "$APP_DIR"
  codesign -dv --verbose=4 "$APP_DIR" 2>&1 | grep -E "Identifier=|TeamIdentifier=|Authority=|Runtime Version" || true
fi

notarize() {
  local target="$1"
  local auth_args=()
  if [[ -n "${HELLO_NOTARY_KEY_PATH:-}" ]]; then
    auth_args=(--key "$HELLO_NOTARY_KEY_PATH" --key-id "${HELLO_NOTARY_KEY_ID:?缺少 HELLO_NOTARY_KEY_ID}" --issuer "${HELLO_NOTARY_ISSUER:?缺少 HELLO_NOTARY_ISSUER}")
  elif [[ -n "${HELLO_NOTARY_APPLE_ID:-}" || -n "${HELLO_NOTARY_TEAM_ID:-}" || -n "${HELLO_NOTARY_PASSWORD:-}" ]]; then
    auth_args=(--apple-id "${HELLO_NOTARY_APPLE_ID:?缺少 HELLO_NOTARY_APPLE_ID}" --team-id "${HELLO_NOTARY_TEAM_ID:?缺少 HELLO_NOTARY_TEAM_ID}" --password "${HELLO_NOTARY_PASSWORD:?缺少 HELLO_NOTARY_PASSWORD}")
  else
    auth_args=(--keychain-profile "${HELLO_NOTARY_PROFILE:-hello-mac-notary}")
  fi
  echo "==> 提交 Apple 公证：$target"
  local output
  if ! output="$(xcrun notarytool submit "$target" "${auth_args[@]}" --wait --output-format json)"; then
    echo "$output" >&2
    echo "公证提交失败，请检查证书、凭据或网络。" >&2
    exit 1
  fi
  echo "$output"
  if ! printf '%s' "$output" | grep -Eq '"status"[[:space:]]*:[[:space:]]*"Accepted"'; then
    echo "公证未通过（状态不是 Accepted），请查看上方 notarytool 输出。" >&2
    exit 1
  fi
}

if [[ "${HELLO_ADHOC:-0}" != "1" ]]; then
  echo "==> 公证并 staple App"
  ditto -c -k --keepParent "$APP_DIR" "$APP_ZIP"
  notarize "$APP_ZIP"
  xcrun stapler staple "$APP_DIR"
  xcrun stapler validate "$APP_DIR"
fi

echo "==> 制作 DMG"
mkdir -p "$DMG_STAGING"
cp -R "$APP_DIR" "$DMG_STAGING/$APP_NAME.app"
ln -s /Applications "$DMG_STAGING/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGING" -ov -format UDZO "$DMG_OUT" >/dev/null

if [[ "${HELLO_ADHOC:-0}" != "1" ]]; then
  echo "==> 签名、公证并 staple DMG"
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_OUT"
  notarize "$DMG_OUT"
  xcrun stapler staple "$DMG_OUT"
  xcrun stapler validate "$DMG_OUT"
  echo "==> Gatekeeper 评估"
  spctl -a -vv --type open --context context:primary-signature "$DMG_OUT" || true
fi

echo "DMG 已生成: $DMG_OUT"
echo "App 已生成: $APP_DIR"
