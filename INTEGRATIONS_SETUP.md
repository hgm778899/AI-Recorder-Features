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

### 飞书开放平台（文档 / 妙记）—— 已内置

在 **设置 › 同步与集成 › 飞书应用** 里填自建应用的 `App ID` / `App Secret`，
点「测试连接」即可校验（App Secret 只存本机 Keychain）。

**需要开通的权限**

| 权限 | 用途 |
|---|---|
| `docx:document` | 创建并写入新版文档 |
| `drive:drive.metadata:readonly` | 取创建后的文档链接 |
| `drive:permission.public:write` | （可选）把文档设成组织内可阅读 |
| `minutes:minutes.basic:read` | 读妙记标题 / 时长 |
| `minutes:minutes.media:export` | 下载妙记音视频 |
| `minutes:minutes.transcript:export` | 导出妙记文字记录 |

**用法一：录音 → 飞书文档**
播放页 → 分享菜单 → **保存到飞书文档**。会新建一篇 docx，按
`摘要 / 要点 / 决议 / 待办 / 标记 / 转写全文` 分块写入（每段带时间轴与说话人），
完成后链接自动复制到剪贴板。

> 文档由应用身份创建，默认只有应用可见；代码会尽力把它设为「组织内可阅读」。
> 若组织禁止应用改公开权限，请在飞书云文档里手动把文档共享给自己。

**用法二：妙记 → 录音**
录音列表右上角 `···` → **从飞书妙记导入** → 粘贴妙记链接或 24 位 Token。
App 会自动：拉取标题/时长 → 下载音视频 → 入库 → 导出文字记录并拆成带时间的段落。

**接口说明（均为 tenant_access_token）**

```
POST /open-apis/auth/v3/tenant_access_token/internal
POST /open-apis/docx/v1/documents
POST /open-apis/docx/v1/documents/{id}/blocks/{id}/children   （单次 ≤ 50 块）
POST /open-apis/drive/v1/metas/batch_query                    （with_url=true）
GET  /open-apis/minutes/v1/minutes/{token}
GET  /open-apis/minutes/v1/minutes/{token}/media
GET  /open-apis/minutes/v1/minutes/{token}/transcript?need_speaker=true&need_timestamp=true&file_format=txt
```

实现：`Sources/RecordingApp/FeishuAPI.swift`（客户端 + docx 块构造 + 妙记导入解析）、
`Sources/RecordingApp/MinuteImportSheet.swift`（导入面板）。

### 常见错误

| 错误码 | 含义 | 处理 |
|---|---|---|
| `99991663` / `99991661` | access token 失效 | 代码会自动刷新；仍失败就检查 App ID / Secret |
| `99991400` | 触发频率限制（3 次/秒） | 代码已按 350ms 间隔分块写入 |
| `2091005` | 没有这篇妙记的阅读权限 | 妙记默认属于个人，需在飞书里把妙记分享给该应用 / 机器人，或改用用户身份（user_access_token） |
| `2091003` | 妙记还在转写中 | 等飞书转写完成再导入 |
| `970003` | 没有文档元数据权限 | 补 `drive:drive.metadata:readonly` |

> 妙记的「导入云盘文件生成妙记」只能使用**用户身份**（user_access_token），
> 需要 OAuth 授权流程，本 App 未内置；当前只做「妙记 → 本 App」方向。
