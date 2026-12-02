#!/bin/bash
# 逻辑回归测试：把真实实现与最小 stub 一起编译成独立程序跑断言。
#
#   Tests/Logic/run.sh
#
# 覆盖：转写搜索 / 搜索聚合 / 多格式导出 / 说话人匹配 / 合并影响 /
#       多维表格 CSV / 模板序列化 / 分享链接 / HTML 主题 / 联系人导出 /
#       纠错历史快照 / 增量文本算法
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
SRC="$ROOT/Sources/RecordingApp"
OUT="${TMPDIR:-/tmp}/logictest-$$"

SOURCES=(
  "$DIR/stubs.swift"
  "$DIR/LogicTests.swift"
  "$SRC/TranscriptSearch.swift"
  "$SRC/SearchAggregation.swift"
  "$SRC/SearchResultExporter.swift"
  "$SRC/SpeakerNameMatcher.swift"
  "$SRC/SpeakerClustering.swift"
  "$SRC/ClusterState.swift"
  "$SRC/SharedStorage.swift"
  "$SRC/SpeakerFeatures.swift"
  "$SRC/SVGCharts.swift"
  "$SRC/TableCSVExporter.swift"
  "$SRC/SummaryTemplate.swift"
  "$SRC/TemplateShareLink.swift"
  "$SRC/ContactExporter.swift"
  "$SRC/ClusterEditHistory.swift"
  "$SRC/IncrementalText.swift"
  "$SRC/ScenePreset.swift"
  "$SRC/SelfIntroDetector.swift"
  "$SRC/FillerRemover.swift"
  "$SRC/DocumentExporter.swift"
  "$SRC/SummaryEngine.swift"
  "$SRC/TopicClusterer.swift"
  "$SRC/AudioEditor.swift"
  "$SRC/LevelEnvelope.swift"
  "$SRC/RecordingClock.swift"
  "$SRC/HighpassFilter.swift"
  "$SRC/AutoStopPolicy.swift"
  "$SRC/AudioResample.swift"
  "$SRC/VoiceCommandParser.swift"
  "$SRC/ASRAudio.swift"
  "$SRC/KnowledgeRetrieval.swift"
  "$SRC/ExportHelper.swift"
  "$SRC/FeishuAPI.swift"
  "$SRC/CryptoBox.swift"
  "$SRC/IntegrationsExporter.swift"
  "$SRC/VideoExporter.swift"
  "$SRC/FunFeatures.swift"
  "$SRC/TranscriptTools.swift"
  "$SRC/HotwordStore.swift"
  "$SRC/LibraryOrganization.swift"
  "$SRC/StatsAggregation.swift"
  "$SRC/StatsFilter.swift"
  "$SRC/TimeFormatting.swift"
  "$SRC/ChapterNamer.swift"
  "$SRC/StatsReportExporter.swift"
  "$SRC/TrashPolicy.swift"
  "$SRC/PreviewPlayer.swift"
  "$SRC/MeetingStats.swift"
  "$SRC/SpeakerCountEstimator.swift"
  "$SRC/SpeakerDiarizer.swift"
  "$SRC/MeetingExport.swift"
  "$SRC/DigestNotifier.swift"
  "$SRC/WriteFailureTracker.swift"
)

echo "编译中…"
swiftc -O -parse-as-library -o "$OUT" "${SOURCES[@]}"
trap 'rm -f "$OUT"' EXIT
"$OUT"
