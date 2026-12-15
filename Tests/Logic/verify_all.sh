#!/bin/bash
# 全量验证：本地与 CI 共用同一份逻辑，避免两处维护漂移。
#
#   Tests/Logic/verify_all.sh            # 全量（含 xcodegen）
#   Tests/Logic/verify_all.sh --no-gen   # 跳过工程生成（工程已最新时更快）
#
# 5 项验证：
#   1) macOS App 构建（零警告零错误）
#   2) SPM 包构建（零警告）
#   3) Widget 扩展构建（零警告零错误）
#   4) 逻辑回归测试（纯逻辑断言）
#   5) iOS 源码类型检查（Watch 模拟器运行时缺失时的替代验证）
#
# 任何一项失败 → 非零退出码，并打印失败项汇总。
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
cd "$ROOT"

RUN_GEN=1
for arg in "$@"; do
    case "$arg" in
        --no-gen) RUN_GEN=0 ;;
        -h|--help)
            sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
    esac
done

TMP="${TMPDIR:-/tmp}/verify-all-$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

FAILED=()
PASSED=()

# 判定构建日志：零警告零错误。参数：日志文件
check_build_log() {
    local log="$1"
    # Apple 工具链的 appintentsmetadataprocessor 在无 AppIntents 依赖时会打印
    # 「Metadata extraction skipped」提示（非代码警告），干净构建必出，过滤掉这一条。
    local hits
    hits=$(grep -E "warning:|error:" "$log" \
        | grep -v "appintentsmetadataprocessor.*Metadata extraction skipped" || true)
    if [ -n "$hits" ]; then
        echo "  存在警告或错误："
        echo "$hits" | sort -u | head -15
        return 1
    fi
    return 0
}

step() {
    echo ""
    echo "━━━ $1 ━━━"
}

# ---------- 0) 工程生成 ----------
if [ "$RUN_GEN" -eq 1 ]; then
    step "0/5 生成 Xcode 工程"
    if command -v xcodegen >/dev/null 2>&1; then
        if xcodegen >"$TMP/gen.log" 2>&1; then
            echo "  ✅ 工程已生成"
        else
            echo "  ❌ xcodegen 失败"
            tail -10 "$TMP/gen.log"
            FAILED+=("工程生成")
        fi
    else
        echo "  ⚠️  未安装 xcodegen，跳过（使用现有 .xcodeproj）"
    fi
fi

# ---------- 1) macOS 构建 ----------
step "1/5 macOS App 构建"
if xcodebuild -project RecordingApp.xcodeproj -scheme RecordingApp \
    -configuration Debug -destination 'platform=macOS' \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    >"$TMP/macos.log" 2>&1 \
   && check_build_log "$TMP/macos.log" \
   && grep -q "BUILD SUCCEEDED" "$TMP/macos.log"; then
    echo "  ✅ 零警告，构建成功"
    PASSED+=("macOS 构建")
else
    echo "  ❌ 失败"
    FAILED+=("macOS 构建")
fi

# ---------- 2) SPM 构建 ----------
step "2/5 SPM 包构建"
if swift build >"$TMP/spm.log" 2>&1 \
   && check_build_log "$TMP/spm.log" \
   && grep -q "Build complete" "$TMP/spm.log"; then
    echo "  ✅ 零警告"
    PASSED+=("SPM 构建")
else
    echo "  ❌ 失败"
    FAILED+=("SPM 构建")
fi

# ---------- 3) Widget 构建 ----------
step "3/5 Widget 扩展构建"
if xcodebuild -project RecordingApp.xcodeproj -target RecordingWidget \
    -sdk iphoneos -configuration Debug \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    >"$TMP/widget.log" 2>&1 \
   && check_build_log "$TMP/widget.log" \
   && grep -q "BUILD SUCCEEDED" "$TMP/widget.log"; then
    echo "  ✅ 零警告，构建成功"
    PASSED+=("Widget 构建")
else
    echo "  ❌ 失败"
    FAILED+=("Widget 构建")
fi

# ---------- 4) 逻辑回归 ----------
step "4/5 逻辑回归"
if bash "$DIR/run.sh" >"$TMP/logic.log" 2>&1; then
    tail -1 "$TMP/logic.log" | sed 's/^/  /'
    PASSED+=("逻辑回归")
else
    echo "  ❌ 失败"
    grep -E "✗|❌|error:" "$TMP/logic.log" | head -15
    FAILED+=("逻辑回归")
fi

# ---------- 5) iOS 类型检查 ----------
step "5/5 iOS 源码类型检查"
if bash "$DIR/verify_ios.sh" >"$TMP/ios.log" 2>&1; then
    tail -1 "$TMP/ios.log" | sed 's/^/  /'
    PASSED+=("iOS 类型检查")
else
    echo "  ❌ 失败"
    grep -E "error:" "$TMP/ios.log" | head -15
    FAILED+=("iOS 类型检查")
fi

# ---------- 汇总 ----------
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "通过 ${#PASSED[@]} 项：${PASSED[*]}"
if [ ${#FAILED[@]} -gt 0 ]; then
    echo "❌ 失败 ${#FAILED[@]} 项：${FAILED[*]}"
    exit 1
fi
echo "✅ 全量验证通过（5/5）"