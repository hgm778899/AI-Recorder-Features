#!/bin/bash
# 构建 macOS Release 并产出 DMG / ZIP 安装包。
#
#   scripts/package_dmg.sh
#
# 产物输出到 dist/：
#   dist/RecordingApp-<版本>.dmg   （推荐，内含 App + 应用程序快捷方式）
#   dist/RecordingApp-<版本>.zip   （解压后得到 App）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi
command -v xcodegen >/dev/null 2>&1 && xcodegen >/dev/null

DERIVED="${DERIVED_DATA:-/tmp/rec-dd}"
echo "=== 构建 Release ==="
xcodebuild -scheme RecordingApp -configuration Release -derivedDataPath "$DERIVED" build 2>&1 \
  | grep -E "error:|warning:|BUILD" | tail -5

APP="$DERIVED/Build/Products/Release/RecordingApp.app"
[ -d "$APP" ] || { echo "找不到构建产物：$APP"; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DIST="$ROOT/dist"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/dmg-stage.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$DIST"

echo "=== 打包 DMG（v${VERSION}）==="
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="$DIST/RecordingApp-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "AI 录音" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

echo "=== 打包 ZIP ==="
ZIP="$DIST/RecordingApp-$VERSION.zip"
rm -f "$ZIP"
(cd "$(dirname "$APP")" && ditto -c -k --sequesterRsrc --keepParent RecordingApp.app "$ZIP")

ls -lh "$DMG" "$ZIP"
echo "✅ 已产出：$DMG"
