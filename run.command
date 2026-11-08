#!/bin/bash
# 录音App 构建并启动脚本
cd "$(dirname "$0")"

# 指向完整 Xcode：若 xcode-select 停在 CommandLineTools，xcodebuild 会失败
if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

echo "=== 生成工程 ==="
xcodegen 2>&1 | tail -1

echo "=== 构建录音App (macOS) ==="
xcodebuild -scheme RecordingApp -configuration Release -derivedDataPath /tmp/rec-dd 2>&1 | grep -E "(error:|BUILD)" | head -10

echo ""
echo "=== 启动应用 ==="
killall RecordingApp 2>/dev/null
rm -rf ./RecordingApp.app
cp -R /tmp/rec-dd/Build/Products/Release/RecordingApp.app ./
open ./RecordingApp.app

echo ""
echo "✅ App 已启动"
echo ""
echo "功能："
echo "  · 点麦克风按钮开始录音，再点一下暂停/继续"
echo "  · 「完成并保存」结束并存入本地"
echo "  · 右上角可切换输入设备（支持蓝牙耳机 / 录音笔）"
echo "  · 顶部「录音列表」可回放、删除"
echo ""
echo "录音保存位置："
echo "  ~/Library/Application Support/RecordingApp/Recordings/"
echo ""
echo "首次运行会弹系统麦克风授权，请选择「允许」。"
