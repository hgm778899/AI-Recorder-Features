#if os(watchOS)
import AVFoundation
import Foundation
import SwiftUI

struct WatchMarker: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    let time: TimeInterval
    let name: String
}

struct WatchRecording: Identifiable, Codable, Hashable {
    let id: UUID
    var fileName: String
    var title: String
    var createdAt: Date
    var duration: TimeInterval
    var synced: Bool
    /// 录音中的标记；旧索引没有该字段时为 nil
    var markers: [WatchMarker]?

    var markerList: [WatchMarker] { markers ?? [] }

    var dateText: String {
        createdAt.formatted(.dateTime.month(.abbreviated).day())
    }

    var timeText: String {
        createdAt.formatted(.dateTime.hour().minute())
    }

    var dateTimeText: String {
        createdAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    var durationText: String { WatchFormat.duration(duration) }
}

@MainActor
final class WatchRecordingStore: ObservableObject {
    static let shared = WatchRecordingStore()

    @Published private(set) var recordings: [WatchRecording] = []

    let folder: URL
    private let indexURL: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        folder = docs.appendingPathComponent("Recordings", isDirectory: true)
        indexURL = docs.appendingPathComponent("watch-recordings.json")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        load()
    }

    var pendingCount: Int {
        recordings.filter { !$0.synced }.count
    }

    func url(for recording: WatchRecording) -> URL {
        folder.appendingPathComponent(recording.fileName)
    }

    func add(url: URL, duration: TimeInterval, markers: [WatchMarker] = []) {
        let date = Date()
        let rec = WatchRecording(
            id: UUID(),
            fileName: url.lastPathComponent,
            title: Self.title(for: date),
            createdAt: date,
            duration: max(0, duration),
            synced: false,
            markers: markers.isEmpty ? nil : markers
        )
        recordings.insert(rec, at: 0)
        save()
        WatchSession.shared.sync(rec)
    }

    func delete(_ recording: WatchRecording) {
        try? FileManager.default.removeItem(at: url(for: recording))
        recordings.removeAll { $0.id == recording.id }
        save()
    }

    func markSynced(_ id: UUID) {
        guard let index = recordings.firstIndex(where: { $0.id == id }) else { return }
        recordings[index].synced = true
        save()
    }

    // MARK: - 持久化

    private func load() {
        var loaded: [WatchRecording] = []
        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode([WatchRecording].self, from: data) {
            loaded = decoded.filter {
                FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.fileName).path)
            }
        }

        // 上次被系统杀掉时没来得及入索引的文件，按创建时间补回来
        let known = Set(loaded.map(\.fileName))
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.creationDateKey]
        )) ?? []
        for file in files where file.pathExtension.lowercased() == "m4a" && !known.contains(file.lastPathComponent) {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size > 1024 else { continue }
            let date = (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            loaded.append(WatchRecording(
                id: UUID(),
                fileName: file.lastPathComponent,
                title: Self.title(for: date),
                createdAt: date,
                duration: Self.duration(of: file),
                synced: false,
                markers: nil
            ))
        }

        recordings = loaded.sorted { $0.createdAt > $1.createdAt }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(recordings) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private static func title(for date: Date) -> String {
        String(localized: "手表录音") + " " + date.formatted(.dateTime.hour().minute())
    }

    private static func duration(of url: URL) -> TimeInterval {
        guard let file = try? AVAudioFile(forReading: url) else { return 0 }
        let rate = file.processingFormat.sampleRate
        return rate > 0 ? Double(file.length) / rate : 0
    }
}
#endif
