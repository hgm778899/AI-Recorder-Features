#!/bin/bash
# 集成验证：元数据落盘失败可见。
# 用真实 RecordingStore 验证 saveMeta 失败路径：
#   1. 可写根目录 + 放置 dummy 音频 → loadAll 加载进 recordings
#   2. 把根目录设为只读 → 后续 saveMeta 写 meta.json 失败
#   3. 连续编辑 3 次 → 达到阈值后 saveErrorMessage 必须可见
#
#   Tests/Logic/verify_meta_save_failure.sh
#
# 与逻辑回归分开的原因：逻辑回归用 stub 跑纯逻辑断言，
# 而这里必须用**真实实现**验证文件 I/O 失败路径（stub 里没有真实写入）。
set -euo pipefail

ROOT=/Users/nick/Downloads/项目/录音app
SRC=$ROOT/Sources/RecordingApp
TMP=/private/var/folders/95/pqgds7154lb81f2zkmkf5vnc0000gn/T
OUT=$TMP/meta_integration
RO_ROOT=$TMP/ro-meta-root

cleanup() {
  chmod -R u+rwX "$RO_ROOT" 2>/dev/null || true
  rm -rf "$RO_ROOT" 2>/dev/null || true
  rm -f "$TMP/meta_it.swift" "$OUT" 2>/dev/null || true
}
trap cleanup EXIT

# 1. 可写根 + dummy 音频
rm -rf "$RO_ROOT"; mkdir -p "$RO_ROOT/Recordings"
printf '\000\000\000\022ftypM4A ' > "$RO_ROOT/Recordings/dummy.m4a"

# 2. 编译：全量 App 源码（排除入口文件避免 @main 冲突），用数组承载
FILES=()
while IFS= read -r f; do
  FILES+=("$f")
done < <(find "$SRC" -maxdepth 1 -name '*.swift' \
  | grep -vE '/main\.swift$|/AppDelegate\.swift$')

cat > "$TMP/meta_it.swift" <<'EOF'
import Foundation
@main
@MainActor
struct IT {
    static func main() {
        // 根目录指向可写路径，先让 loadAll 把 dummy 音频加载进列表
        UserDefaults.standard.set(
            "/private/var/folders/95/pqgds7154lb81f2zkmkf5vnc0000gn/T/ro-meta-root",
            forKey: "storageFolder.path")
        let store = RecordingStore()
        guard let rec = store.recordings.first else {
            print("❌ 集成验证失败：dummy 音频未被加载")
            UserDefaults.standard.removeObject(forKey: "storageFolder.path")
            exit(1)
        }
        print("已加载录音：\(rec.title)（共 \(store.recordings.count) 条）")

        // 3. 触发编辑操作，saveMeta 写 meta.json 应失败（根已被设为只读）
        store.setTags(["甲"], for: rec)
        let m1 = store.saveErrorMessage ?? "nil"
        print("第 1 次写：saveErrorMessage = \(m1)")
        store.setTags(["乙"], for: rec)
        let m2 = store.saveErrorMessage ?? "nil"
        print("第 2 次写：saveErrorMessage = \(m2)")
        store.setTags(["丙"], for: rec)
        let m3 = store.saveErrorMessage ?? "nil"
        print("第 3 次写：saveErrorMessage = \(m3)")

        let ok = store.saveErrorMessage?.contains("元数据保存失败") == true
        UserDefaults.standard.removeObject(forKey: "storageFolder.path")
        if !ok {
            print("❌ 集成验证失败：连续落盘失败未上报")
            exit(1)
        }
        print("✅ 集成验证通过：连续 3 次落盘失败后错误可见")
    }
}
EOF

swiftc -O -parse-as-library -o "$OUT" "$TMP/meta_it.swift" \
  "${FILES[@]}" \
  2>&1 | grep -E "error:" | head -10 || true

# 先 chmod 只读，再运行（init 的 loadAll 只读不写，安全）
chmod 500 "$RO_ROOT"
set +e
"$OUT" 2>&1
status=$?
set -e
exit $status
