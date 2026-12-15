# AI Recorder

[简体中文](README.md) | English

A native Apple-platform recording app covering macOS / iOS / watchOS / widgets / Live Activities.
Local-first, privacy-first.

[![Build & Test](https://github.com/hgm778899/AI-Recorder-Features/actions/workflows/build-test.yml/badge.svg)](https://github.com/hgm778899/AI-Recorder-Features/actions/workflows/build-test.yml)
[![Release](https://img.shields.io/github/v/release/hgm778899/AI-Recorder-Features)](https://github.com/hgm778899/AI-Recorder-Features/releases/latest)
[![License](https://img.shields.io/github/license/hgm778899/AI-Recorder-Features)](LICENSE)
[![Website](https://img.shields.io/badge/Website-hgm778899.github.io-ff5799)](https://hgm778899.github.io/AI-Recorder-Features/)
![Platform](https://img.shields.io/badge/platform-macOS%20%7C%20iOS%20%7C%20watchOS-informational)
![Swift](https://img.shields.io/badge/Swift-5.0-orange)

![Main window](docs/screenshots/main.png)

## Download

Download the latest `RecordingApp-<version>.dmg` from [Releases](https://github.com/hgm778899/AI-Recorder-Features/releases/latest), open it and drag the app into Applications.

- Requires macOS 14.0 or later
- The macOS build is ad-hoc signed and not notarized by Apple; if Gatekeeper blocks it on first launch, right-click → Open
- iOS / watchOS can be built from source with Xcode

## Screenshots

### Demo

![Demo](docs/screenshots/demo.gif)

### macOS

| Library & transcript preview | Playback & speaker timeline |
| --- | --- |
| ![Library](docs/screenshots/library.png) | ![Player](docs/screenshots/player.png) |

| Statistics | Live transcription |
| --- | --- |
| ![Statistics](docs/screenshots/stats.png) | ![Live transcription](docs/screenshots/live.png) |

> macOS screenshots use built-in demo data (`--snapshot-window`), no real recordings.

### iOS

| Recorder | Transcript | Speakers |
| --- | --- | --- |
| ![Recorder](docs/screenshots/ios-recorder.png) | ![Transcript](docs/screenshots/ios-transcript.png) | ![Speakers](docs/screenshots/ios-speakers.png) |

| Search | Statistics | Scene presets |
| --- | --- | --- |
| ![Search](docs/screenshots/ios-search.png) | ![Statistics](docs/screenshots/ios-stats.png) | ![Presets](docs/screenshots/ios-presets.png) |

## Features

### Recording
- Microphone / system audio / Bluetooth headset / voice recorder input switching
- Pause & resume, crash recovery, automatic segmentation, silence envelope, auto-stop
- Disk-write failure alerts — never fakes success

### Transcription & speakers
- Live transcription (local / cloud ASR routing)
- Speaker diarization / clustering / voiceprint naming, cross-recording speaker aggregation
- Per-speaker meeting timeline and export

### AI & knowledge
- Meeting summaries, chapter naming, topic clustering
- Knowledge-base Q&A / semantic search / global search
- Voice commands, hotwords, correction history

### Organization & statistics
- Folders, smart collections, tags, 30-day trash
- Multi-dimensional statistics, trend charts, weekly report push, HTML report export
- Recording map, calendar integration, reminders

### Export & integrations
- Multi-format export (Markdown / CSV / HTML / documents)
- Feishu / WebDAV / iCloud sync
- Desktop widgets, Live Activities, Apple Watch remote control

## Tech stack
- SwiftUI + Swift Concurrency (macOS 14+ / iOS 17+ / watchOS 10+)
- 164 source files, pure logic separated from UI
- 62 logic-regression groups / 835+ assertions, each verified by fault injection
- XcodeGen managed project

## Build & Run

```bash
# Generate the Xcode project (needed after adding source files)
xcodegen

# Build and launch on macOS
bash run.command
```

## Packaging

```bash
bash scripts/package_dmg.sh
# outputs dist/RecordingApp-<version>.dmg and .zip
```

Pushing a `v*` tag (or manually running the Release workflow) builds and uploads the DMG / ZIP to GitHub Releases automatically.

## Testing

```bash
# Full verification (macOS / SPM / Widget builds + logic regression + iOS type check)
bash Tests/Logic/verify_all.sh

# Logic regression only
bash Tests/Logic/run.sh
```

## Project structure

```
Sources/
├── RecordingApp/        # macOS app (core logic & UI)
├── RecordingAppiOS/     # iOS app entry
├── RecordingShared/     # types shared between iOS app and widget
├── RecordingWatch/      # watchOS companion app
└── RecordingWidget/     # home screen widgets / Live Activities
Tests/Logic/             # logic regression (real sources + minimal stubs)
scripts/                 # packaging & deployment scripts
docs/screenshots/        # screenshots
```

## Privacy
- Recordings and transcripts are stored locally in `Application Support` by default
- API keys stay on the user's device; no secrets are bundled

## Changelog
See [CHANGELOG.md](CHANGELOG.md).

## License
[MIT](LICENSE)
