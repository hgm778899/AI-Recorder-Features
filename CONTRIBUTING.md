# 参与贡献

感谢愿意改进 AI 录音！提交 Issue 或 PR 前请先看下面几点。

## 环境要求

- macOS 14+，Xcode 16+（当前开发环境为 Xcode 26.2）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)：`brew install xcodegen`
- 可选：`ffmpeg`（仅生成演示 GIF 时需要）

## 本地开发

```bash
# 新增/删除源文件后必须重新生成工程
xcodegen

# 构建并启动 macOS App
bash run.command

# 全量验证（macOS / SPM / Widget 构建 + 62 组逻辑回归 + iOS 类型检查）
bash Tests/Logic/verify_all.sh
```

## 代码约定

- 纯逻辑与 UI 分离：可测逻辑放到独立文件，避免依赖 SwiftUI 视图
- 新增逻辑请同步在 `Tests/Logic/LogicTests.swift` 补断言，并在 `Tests/Logic/README.md` 的表格里登记
- 每个新测试组需要做反证验证：临时注入缺陷确认测试能捕获，再恢复
- 保持零警告零错误（CI 会拦截 `warning:` / `error:`）
- 提交信息使用简洁中文，描述做了什么

## 提交 PR

1. Fork 并基于 `main` 开分支
2. 确保 `bash Tests/Logic/verify_all.sh` 通过
3. 说明改动内容与验证方式
