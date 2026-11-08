# 小组件（WidgetKit）激活指南

小组件的**代码已全部写好**（`Sources/RecordingWidget/`），只差「接线 + 付费签名」。
免费个人账户无法使用 App Groups，所以激活前需要先**升级 Apple Developer Program（付费）**。

## 已准备好的文件

| 文件 | 作用 |
|---|---|
| `Sources/RecordingWidget/RecordingWidget.swift` | 小组件（显示录音数/最近一条 + 一键开始录音） |
| `Sources/RecordingWidget/Info.plist` | 小组件扩展配置（WidgetKit 扩展点） |
| `Sources/RecordingWidget/RecordingWidget.entitlements` | App Groups 授权 |
| `Sources/RecordingApp/RecordingApp.entitlements` | 主 App 的 App Groups + CloudKit 授权 |
| `Sources/RecordingApp/WidgetStatePublisher.swift` | 主 App 向小组件发布状态（已接线） |
| 主 App `Info.plist` | 已注册 `recordingapp://` URL Scheme（已接线） |
| `Sources/RecordingApp/AppDelegate.swift` | 已处理 URL Scheme + 发布状态（已接线） |

> 注：`WidgetStatePublisher`、URL Scheme、AppDelegate 处理这些「已接线」的部分现在就能跑，
> 只是没有 App Groups 授权时 `UserDefaults(suiteName:)` 返回 nil，发布静默无效，不影响使用。

## 激活步骤

### 1. 升级付费并拿到 Team ID
- 在 [developer.apple.com](https://developer.apple.com) 开通付费会员，记录 **10 位 Team ID**。

### 2. 注册 App Group 与 iCloud 容器
- developer.apple.com → **Identifiers → App Groups**，注册 `group.com.nick.recordingapp`。
- **Identifiers → iCloud Containers**，注册 `iCloud.com.nick.recordingapp`（CloudKit 用，可选）。

### 3. 修改 `project.yml`
把下面的 `DEVELOPMENT_TEAM` 替换成你的 Team ID，然后按注释把两处改动加进 `project.yml`。

**a) 主 App target（`RecordingApp`）** —— 加上 entitlements + 嵌入小组件 + 团队签名：

```yaml
  RecordingApp:
    type: application
    platform: macOS
    sources: [ ... ]        # 保持不变
    resources: [ ... ]      # 保持不变
    dependencies:
      - target: RecordingWidget
        embed: true
    settings:
      base:
        # 原有设置保持不变，额外加：
        CODE_SIGN_ENTITLEMENTS: Sources/RecordingApp/RecordingApp.entitlements
        DEVELOPMENT_TEAM: "你的TeamID"
        CODE_SIGN_STYLE: Automatic
        CODE_SIGN_IDENTITY: "Apple Development"
```

**b) 新增小组件 target**（追加到 `targets:` 下面）：

```yaml
  RecordingWidget:
    type: app-extension
    platform: macOS
    sources:
      - path: Sources/RecordingWidget
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.nick.recordingapp.widget
        PRODUCT_NAME: RecordingWidget
        INFOPLIST_FILE: Sources/RecordingWidget/Info.plist
        GENERATE_INFOPLIST_FILE: NO
        CODE_SIGN_ENTITLEMENTS: Sources/RecordingWidget/RecordingWidget.entitlements
        DEVELOPMENT_TEAM: "你的TeamID"
        CODE_SIGN_STYLE: Automatic
        CODE_SIGN_IDENTITY: "Apple Development"
        MACOSX_DEPLOYMENT_TARGET: "14.0"
        SWIFT_VERSION: "5.0"
        SKIP_INSTALL: YES
```

### 4. 重新生成并构建
```bash
cd ~/Downloads/录音app && ./run.command
```

### 5. 把 App 放进「应用程序」并安装小组件
- 把构建出的 `RecordingApp.app` 拷到 `/Applications`（小组件需要在标准位置才能被系统发现）。
- 右键桌面 → 编辑小组件 → 找到「录音」小组件添加。
- 点小组件的「开始录音」会唤起 App 并自动开始录音。

## 验证
- 录一条后，小组件应显示「1 条」+ 最近一条标题。
- 点「开始录音」按钮，App 启动并开始录音。

---

**如果你还没升级付费**：以上都先不激活，App 仍可正常本地使用（视频导出、Siri 快捷指令、iCloud Drive 同步等都已可用）。
