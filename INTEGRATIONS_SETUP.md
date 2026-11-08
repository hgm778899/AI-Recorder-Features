# 扩展集成说明（灵动岛 / Apple Watch / 小组件）

✅ **扩展 target 已全部接进 `project.yml` 并构建通过**（模拟器免签名可直接运行）：

| Target | 类型 | 内容 |
|---|---|---|
| `RecordingShared` | iOS framework | `RecordingActivityAttributes`（主 App 与 Widget 共享，ActivityKit 匹配必需） |
| `RecordingWidget` | iOS app-extension | 主屏小组件 `RecordingWidget` + 灵动岛 `RecordingLiveActivity`，已内嵌进 iOS App（`PlugIns/RecordingWidget.appex`） |
| `RecordingWatch` | watchOS application | Watch 伴侣 App（`WKCompanionAppBundleIdentifier` 指向 iOS App） |

主 App 侧逻辑（无需配置，开箱即用）：
- `LiveActivityManager`：录音时自动 start/update/end Live Activity。
- `WatchBridge`：接收手表「开始/停止」指令驱动录音。
- 隐私锁 / WebDAV / 文档导出 / AI长文 / 实时翻译 / A-B复读。

## 构建 & 运行
```bash
xcodegen generate
# iOS（含灵动岛/小组件扩展）
xcodebuild -scheme RecordingAppiOS -destination 'platform=iOS Simulator,name=iPhone 17' build
# Watch
xcodebuild -scheme RecordingWatch -destination 'generic/platform=watchOS Simulator' build
```

## 真机分发（需付费团队）
模拟器已可完整调试。真机安装灵动岛/小组件/Watch 需：
1. 付费 Apple Developer 团队，`DEVELOPMENT_TEAM` 填 Team ID；
2. 各 target `CODE_SIGN_STYLE: Automatic` 并信任设备；
3. Watch 需在 Xcode 选 watchOS 设备配对安装。

> 主 App Info.plist 已加 `NSSupportsLiveActivities = YES`。
