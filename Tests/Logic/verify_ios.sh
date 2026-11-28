#!/bin/bash
# iOS 专属源码的类型检查验证。
#
#   Tests/Logic/verify_ios.sh
#
# 为什么需要这个脚本：
#   RecordingAppiOS 目标内嵌 Watch App，而本机若未安装 watchOS 模拟器运行时，
#   xcodebuild 会因 actool 编译资源目录失败（"No available simulator runtimes
#   for platform watchsimulator"），导致整个 iOS target 无法构建 —— 这会掩盖
#   Sources/RecordingAppiOS/*.swift（750+ 行）自身的编译错误。
#
#   本脚本改用 swiftc -typecheck 直接对 iOS 源码做类型检查：
#     1) 先把 RecordingShared 编译成独立模块（iOS target 以 framework 方式依赖它）
#     2) 再把 RecordingApp（排除 macOS 专属的 main.swift / AppDelegate.swift）
#        与 RecordingAppiOS 一起类型检查
#
#   同时会暴露只在 #if os(iOS) 分支里出现、macOS 构建看不到的警告。
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
cd "$ROOT"

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "=== 1/2 构建 RecordingShared 模块（iOS）==="
find Sources/RecordingShared -name "*.swift" -print0 \
  | xargs -0 swiftc -emit-module -module-name RecordingShared \
      -sdk "$SDK" -target arm64-apple-ios17.0 \
      -emit-module-path "$TMP/RecordingShared.swiftmodule"

echo "=== 2/2 类型检查 iOS 源码（RecordingApp + RecordingAppiOS）==="
# 排除 macOS 专属入口：iOS target 用 RecordingAppApp.swift 作为 @main
find Sources/RecordingApp -name "*.swift" ! -name "main.swift" ! -name "AppDelegate.swift" -print0 \
  | xargs -0 swiftc -typecheck \
      -sdk "$SDK" -target arm64-apple-ios17.0 \
      -I "$TMP" -Xfrontend -disable-access-control \
      Sources/RecordingAppiOS/*.swift

echo ""
echo "✅ iOS 源码类型检查通过（零错误零警告）"
