# AI 录音（AI Recorder）

[简体中文](README.md) | [English](README_EN.md)

原生 Apple 平台录音 App：macOS / iOS / watchOS / 小组件 / 灵动岛全覆盖。
本地优先，隐私优先。

[![Build & Test](https://github.com/hgm778899/AI-Recorder-Features/actions/workflows/build-test.yml/badge.svg)](https://github.com/hgm778899/AI-Recorder-Features/actions/workflows/build-test.yml)
[![Release](https://img.shields.io/github/v/release/hgm778899/AI-Recorder-Features)](https://github.com/hgm778899/AI-Recorder-Features/releases/latest)
[![License](https://img.shields.io/github/license/hgm778899/AI-Recorder-Features)](LICENSE)
[![Website](https://img.shields.io/badge/Website-hgm778899.github.io-ff5799)](https://hgm778899.github.io/AI-Recorder-Features/)
![Platform](https://img.shields.io/badge/platform-macOS%20%7C%20iOS%20%7C%20watchOS-informational)
![Swift](https://img.shields.io/badge/Swift-5.0-orange)

![主界面](docs/screenshots/main.png)

## 下载

从 [Releases](https://github.com/hgm778899/AI-Recorder-Features/releases/latest) 下载最新的 `RecordingApp-<版本>.dmg`，打开后把 App 拖入「应用程序」即可。

- 系统要求：macOS 14.0 及以上
- 当前 macOS 构建为 ad-hoc 签名、未做 Apple 公证；首次打开如被 Gatekeeper 拦截，请右键 → 打开
- iOS / watchOS 可从源码构建（用 Xcode 打开工程运行）

## 界面截图

### 演示

![界面演示](docs/screenshots/demo.gif)

### macOS

| 录音库与转写预览 | 播放与说话人时间轴 |
| --- | --- |
| ![录音库](docs/screenshots/library.png) | ![播放与转写](docs/screenshots/player.png) |

| 统计报表 | 实时转写 |
| --- | --- |
| ![统计](docs/screenshots/stats.png) | ![实时转写](docs/screenshots/live.png) |

> macOS 截图使用内置演示数据（`--snapshot-window` 生成），不含任何真实录音。

### iOS

| 录音 | 转写 | 说话人 |
| --- | --- | --- |
| ![录音](docs/screenshots/ios-recorder.png) | ![转写](docs/screenshots/ios-transcript.png) | ![说话人](docs/screenshots/ios-speakers.png) |

| 搜索 | 统计 | 场景预设 |
| --- | --- | --- |
| ![搜索](docs/screenshots/ios-search.png) | ![统计](docs/screenshots/ios-stats.png) | ![场景预设](docs/screenshots/ios-presets.png) |

## 功能

### 录音
- 麦克风 / 系统内录 / 蓝牙耳机 / 录音笔输入切换
- 暂停继续、崩溃恢复、自动分段、静音电平包络、自动停止
- 写盘失败报警，绝不假装成功

### 转写与说话人
- 实时转写（本地 / 云端 ASR 路由）
- 说话人分离 / 聚类 / 声纹命名，跨录音说话人聚合
- 逐人会议时间轴、逐人导出

### AI 与知识
- 会议摘要、章节命名、话题聚类
- 知识库问答 / 语义检索 / 全局搜索
- 语音指令、热词、纠错历史

### 组织与统计
- 文件夹、智能收藏夹、标签、回收站（30 天自动清理）
- 多维统计聚合、趋势图、周报推送、HTML 报告导出
- 录音地图、日历集成、提醒

### 导出与集成
- 多格式导出（Markdown / CSV / HTML / 文档）
- 飞书 / WebDAV / iCloud 同步
- 桌面小组件、灵动岛、Apple Watch 远程控制

## 技术栈
- SwiftUI + Swift Concurrency（macOS 14+ / iOS 17+ / watchOS 10+）
- 164 个源码文件，纯逻辑与 UI 分离
- 62 组 / 835+ 断言逻辑回归，每组经反证验证
- XcodeGen 管理工程

## 构建与运行

```bash
# 生成 Xcode 工程（新增源文件后需重跑）
xcodegen

# macOS 构建并启动
bash run.command
```

## 发布打包

```bash
bash scripts/package_dmg.sh
# 产出 dist/RecordingApp-<版本>.dmg 与 .zip
```

推送 `v*` tag 或在 Actions 页面手动触发 Release 工作流，会自动构建并上传 DMG / ZIP。

## 测试

```bash
# 全量验证（macOS / SPM / Widget 构建 + 逻辑回归 + iOS 类型检查）
bash Tests/Logic/verify_all.sh

# 仅逻辑回归
bash Tests/Logic/run.sh
```

## 目录结构

```
Sources/
├── RecordingApp/        # macOS 主 App（核心逻辑与 UI）
├── RecordingAppiOS/     # iOS App 入口
├── RecordingShared/     # iOS 主 App 与小组件共享类型
├── RecordingWatch/      # watchOS 伴侣 App
└── RecordingWidget/     # 主屏小组件 / 灵动岛
Tests/Logic/             # 纯逻辑回归（真实源码 + 最小 stub）
scripts/                 # 打包与部署脚本
docs/screenshots/        # 界面截图
```

## 隐私
- 录音与转写默认保存在本地 `Application Support`
- API Key 只存用户本机，不内置任何密钥

## 更新日志
见 [CHANGELOG.md](CHANGELOG.md)。

## 协议
本项目基于 [MIT License](LICENSE) 开源。
