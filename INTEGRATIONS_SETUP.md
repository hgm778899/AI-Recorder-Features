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

## 飞书录音豆对接（导入 / 导出）

### 导入：录音豆 → AI录音（已支持，无需配置）

1. 在飞书「录音豆」里选中录音 → **导出 / 分享** → 分享面板里选「AI录音」
   （或「用其他应用打开」→「AI录音」）。
2. App 自动把音频复制进资料库，切到录音列表并提示「已导入 N 个音频」。
3. 打开该录音即可转写（默认讯飞方言引擎，可在「设置 › 转写」切到端侧）。

iOS 端已在 `Info.plist` 声明：

| Key | 作用 |
|---|---|
| `CFBundleDocumentTypes`（`public.audio` / `public.mp3` / `public.mpeg-4-audio` …） | 让本 App 出现在「用其他应用打开」列表 |
| `UIFileSharingEnabled` | 「文件」App 可访问本 App 文档目录 |
| `LSSupportsOpeningDocumentsInPlace` | 支持原地打开外部音频 |
| `CFBundleURLTypes`（`recordingapp://`） | 分享回跳 / 自动化 |

支持格式：`m4a / mp3 / caf / wav / aiff / aac / flac / m4b / amr`，视频会自动抽取音轨。
也可以把音频先拷到「文件 › 我的 iPhone › AI录音」，或在 App 内点「导入外部音频」。
从「分享到本 App」产生的 `Documents/Inbox` 临时副本会在导入后自动清理。

### 导出：AI录音 → 飞书（已支持两种）

- **机器人 Webhook**：设置 › 集成 › 飞书机器人 Webhook，填自定义机器人地址；
  播放页「发送到飞书」推送摘要卡片（标题 / 时长 / 摘要 / 待办 / 时间轴）。
- **飞书 Markdown**：播放页「导出飞书格式」生成 `*-feishu.md`，
  可直接粘贴进飞书文档（时间轴 + 说话人 + 待办）。

### 妙记 API（自动转写，未内置）

录音豆录完自动同步到本 App 需要走飞书开放平台自建应用（`minutes` / `drive` 权限 +
`App ID / App Secret`）。当前未内置，如需深度对接请提供自建应用凭据。
