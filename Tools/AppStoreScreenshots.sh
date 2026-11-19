#!/bin/bash
# 生成 App Store 截图（iPhone 17 Pro Max，1206×2622）
#
#   Tools/AppStoreScreenshots.sh
#
# 流程：构建模拟器版 → 逐个 demo 入口截图 → 叠加营销文案 → 输出到 AppStore/Screenshots/
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
UDID="${SIM_UDID:-F0A290E3-F2B9-423A-A969-06C1438C1A71}"
BUNDLE="com.nick.recordingapp-ios"
APP="/tmp/ios-dd/Build/Products/Release-iphonesimulator/RecordingApp.app"
OUT="$ROOT/AppStore/Screenshots"
RAW="/tmp/appstore-raw"

mkdir -p "$OUT" "$RAW"

echo "1/4 构建模拟器版本"
xcodebuild -scheme RecordingAppiOS -configuration Release \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/ios-dd build \
  2>&1 | grep -E "error:|BUILD SUCCEEDED" | head -3

echo "2/4 启动模拟器并安装"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1 || true
xcrun simctl uninstall "$UDID" "$BUNDLE" 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"

# 名称|启动参数|主标题|副标题
SHOTS=(
  "01-转写|--demo-player|方言也听得准|讯飞方言大模型 · 202 种方言免切换"
  "02-统计|--demo-stats|看见你的记录习惯|30 天趋势 · 主题分布 · 存储占用"
  "03-说话人|--demo-transcript|自动分出谁在说话|逐句标注 · 声纹聚类 · 一键改名"
  "04-搜索|--demo-global|所有录音一句话搜到|跨录音全文 · 正则 · 模糊 · 语义排序"
  "05-录音|--demo-recorder|一句话记完所有想法|录音 · 实时字幕 · 一键转写"
  "06-预设|--demo-scenes|一个场景，一键切换|AGC · 分段 · 字幕 · 关键词 · 词库"
)

echo "3/4 逐个截图"
for row in "${SHOTS[@]}"; do
  IFS='|' read -r name args title subtitle <<< "$row"
  xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$UDID" "$BUNDLE" $args --light >/dev/null 2>&1 || true
  sleep 4
  xcrun simctl io "$UDID" screenshot "$RAW/$name.png" >/dev/null 2>&1
  echo "   · $name"
done

echo "4/4 叠加营销文案"
for row in "${SHOTS[@]}"; do
  IFS='|' read -r name args title subtitle <<< "$row"
  swift "$DIR/AppStoreShot.swift" "$RAW/$name.png" "$OUT/${name}.png" "$title" "$subtitle"
done

xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
echo "完成 → $OUT"
