import Foundation
import SwiftUI
import AVFoundation

/// 单条录音的持久化元信息（存在 meta.json 里，按文件名索引）
/// 一条带时间戳的转写片段
struct TranscriptSegment: Codable, Equatable, Identifiable {
    var id: String { "\(time)" }
    let time: Double
    var text: String
    var speaker: String? = nil
}

struct ItemMeta: Codable {
    var title: String?
    var createdAt: Date?
    /// 缓存的时长（秒）：避免每次启动都打开音频文件算一遍
    var duration: TimeInterval?
    /// 缓存的波形缩略图（32 根柱）：同上，避免全量重算
    var bars: [Float]?
    var transcript: String?
    var markers: [RecordingMarker]?
    var pinned: Bool?
    /// 手动排序位置（越小越靠前；nil = 还没手动排过）
    var manualOrder: Int?
    /// 收藏的 A-B 片段
    var clips: [RecordingClip]?
    var segments: [TranscriptSegment]?
    var mood: String?
    var tags: [String]?
    var notes: String?
    var locationLat: Double?
    var locationLon: Double?
    /// 归档文件夹 id（nil = 未归档）
    var folderID: UUID?
    /// 进入回收站的时间（自动清理策略用）
    var trashedAt: Date?
    /// 手表录音 id（watch-<UUID>.m4a 导入时记录，用于重传去重）
    var watchID: String?
    /// 连续录音天数（内部记账用，非录音标记）
    var streakCount: Int?

    init(title: String? = nil,
         createdAt: Date? = nil,
         transcript: String? = nil,
         markers: [RecordingMarker]? = nil,
         pinned: Bool? = nil,
         manualOrder: Int? = nil,
         clips: [RecordingClip]? = nil,
         segments: [TranscriptSegment]? = nil,
         mood: String? = nil,
         tags: [String]? = nil,
         notes: String? = nil,
         locationLat: Double? = nil,
         locationLon: Double? = nil,
         streakCount: Int? = nil) {
        self.title = title
        self.createdAt = createdAt
        self.transcript = transcript
        self.markers = markers
        self.pinned = pinned
        self.manualOrder = manualOrder
        self.clips = clips
        self.segments = segments
        self.mood = mood
        self.tags = tags
        self.notes = notes
        self.locationLat = locationLat
        self.locationLon = locationLon
        self.streakCount = streakCount
    }

    /// 兼容旧版 `markers: [Double]` 格式
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        transcript = try c.decodeIfPresent(String.self, forKey: .transcript)
        markers = try c.decodeIfPresent([RecordingMarker].self, forKey: .markers)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned)
        manualOrder = try c.decodeIfPresent(Int.self, forKey: .manualOrder)
        clips = try c.decodeIfPresent([RecordingClip].self, forKey: .clips)
        segments = try c.decodeIfPresent([TranscriptSegment].self, forKey: .segments)
        mood = try c.decodeIfPresent(String.self, forKey: .mood)
        tags = try c.decodeIfPresent([String].self, forKey: .tags)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        locationLat = try c.decodeIfPresent(Double.self, forKey: .locationLat)
        locationLon = try c.decodeIfPresent(Double.self, forKey: .locationLon)
        streakCount = try c.decodeIfPresent(Int.self, forKey: .streakCount)
    }
}

/// 管理已保存的录音（全部保存在本机）
@MainActor
final class RecordingStore: ObservableObject {
    @Published var recordings: [Recording] = []
    @Published var trash: [Recording] = []
    /// 最近一次保存失败的原因（UI 可据此提示；成功时清空）
    @Published var saveErrorMessage: String?
    /// 元数据落盘失败计数（磁盘满时连续失败，避免每编辑一次弹一次）
    private var metaSaveFailures = WriteFailureTracker(threshold: 3)
    /// 手动归档文件夹（meta 层概念，不移动文件）
    @Published var folders: [LibraryFolder] = []
    /// 智能收藏夹（规则匹配，实时更新）
    @Published var smartFolders: [SmartFolder] = []
    @Published var thumbnails: [UUID: [Float]] = [:]
    /// 连续录音天数（趣味成就）
    @Published var streak: Int = 0
    private var streakDay: String?

    struct Recording: Identifiable, Equatable, Hashable {
        static func == (a: Recording, b: Recording) -> Bool { a.id == b.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
        let id: UUID
        var url: URL
        var title: String
        var createdAt: Date
        var duration: TimeInterval
        var byteSize: Int64
        var transcript: String?
        var markers: [RecordingMarker]
        var pinned: Bool = false
        /// 手动排序位置（列表切到「手动排序」时使用）
        var manualOrder: Int? = nil
        /// 收藏的 A-B 片段
        var clips: [RecordingClip] = []
        var segments: [TranscriptSegment] = []
        var mood: String? = nil
        var tags: [String] = []
        var notes: String? = nil
        var locationLat: Double? = nil
        var locationLon: Double? = nil
        /// 归档文件夹 id（nil = 未归档，显示在「全部」或「未归档」视图）
        var folderID: UUID? = nil
        /// 进入回收站的时间（仅回收站内条目有值；UI 显示剩余保留天数）
        var trashedAt: Date? = nil

        var baseName: String { url.deletingPathExtension().lastPathComponent }
        var fileName: String { url.lastPathComponent }
        var sizeText: String { ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file) }
    }

    private static let customRootKey = "storageFolder.path"

    private var root: URL        // 录音库根目录（可自定义，默认 Application Support）
    private var folder: URL      // .../Recordings
    private var trashFolder: URL // .../Trash
    private var metaURL: URL

    private var meta: [String: ItemMeta] = [:]

    /// iCloud 云同步引擎（默认关闭）
    let cloud = CloudSync()

    init() {
        root = Self.resolveRoot()
        folder = root.appendingPathComponent("Recordings", isDirectory: true)
        trashFolder = root.appendingPathComponent("Trash", isDirectory: true)
        metaURL = root.appendingPathComponent("meta.json")

        for dir in [root, folder, trashFolder] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        loadMeta()
        loadAll()
        readStreak()
    }

    var storageFolder: URL { folder }

    // MARK: - 存储位置（可自定义，支持 iCloud Drive 免费同步）

    static func defaultRoot() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent("RecordingApp", isDirectory: true)
    }

    /// iCloud Drive 里的录音文件夹（未登录 iCloud 或未开启云盘时为 nil；iOS 上恒为 nil）
    static func iCloudDriveRoot() -> URL? {
        #if os(macOS)
        let home = FileManager.default.homeDirectoryForCurrentUser
        let cloudDocs = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: cloudDocs.path) else { return nil }
        return cloudDocs.appendingPathComponent("录音", isDirectory: true)
        #else
        return nil
        #endif
    }

    var isInICloudDrive: Bool {
        root.path.contains("Mobile Documents/com~apple~CloudDocs")
    }

    /// 迁移录音库到新位置，成功后重新载入
    @discardableResult
    func relocate(to newRoot: URL) -> Bool {
        let fm = FileManager.default
        let newFolder = newRoot.appendingPathComponent("Recordings", isDirectory: true)
        let newTrash = newRoot.appendingPathComponent("Trash", isDirectory: true)
        let newMeta = newRoot.appendingPathComponent("meta.json")

        do {
            try fm.createDirectory(at: newFolder, withIntermediateDirectories: true)
            try fm.createDirectory(at: newTrash, withIntermediateDirectories: true)
        } catch { return false }

        // 迁移录音 / 回收站内全部文件
        moveAll(from: folder, to: newFolder)
        moveAll(from: trashFolder, to: newTrash)

        if fm.fileExists(atPath: metaURL.path) {
            try? fm.removeItem(at: newMeta)
            try? fm.moveItem(at: metaURL, to: newMeta)
        }

        root = newRoot
        folder = newFolder
        trashFolder = newTrash
        metaURL = newMeta

        let custom: String? = (newRoot.path == Self.defaultRoot().path) ? nil : newRoot.path
        UserDefaults.standard.set(custom, forKey: Self.customRootKey)

        thumbnails.removeAll()
        loadMeta()
        loadAll()
        readStreak()
        return true
    }

    private func moveAll(from src: URL, to dst: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) else { return }
        for f in files {
            let dest = dst.appendingPathComponent(f.lastPathComponent)
            try? fm.removeItem(at: dest)
            try? fm.moveItem(at: f, to: dest)
        }
    }

    private static func resolveRoot() -> URL {
        if let custom = UserDefaults.standard.string(forKey: customRootKey), !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return defaultRoot()
    }

    // MARK: - 保存新录音
    /// 保存录音到库。返回是否成功——失败时**源文件不会丢**（仍在原路径），
    /// 调用方据此提示用户，而不是误报「已保存」。
    @discardableResult
    func save(url: URL, markers: [RecordingMarker] = [],
              transcript: String? = nil, segments: [TranscriptSegment] = []) -> Bool {
        let dest = uniqueDestination(for: url.lastPathComponent, in: folder)
        do {
            try FileManager.default.moveItem(at: url, to: dest)
        } catch {
            // 磁盘满 / 权限问题：保留源文件并告知调用方（此前静默 return，UI 仍显示已保存）
            saveErrorMessage = String(
                localized: "保存录音失败：\(error.localizedDescription)。文件仍在原位置，可稍后重试。")
            return false
        }
        // 文件落盘成功后，清掉可能残留的元数据错误（此刻 meta 已随文件一起校验）
        metaSaveFailures.recordSuccess()
        saveErrorMessage = nil

        let now = Date()
        let base = dest.deletingPathExtension().lastPathComponent
        if !markers.isEmpty || transcript != nil {
            meta[base] = ItemMeta(title: nil, createdAt: now, transcript: transcript,
                                  markers: markers, segments: segments)
            saveMeta()
        }

        let rec = Recording(
            id: UUID(), url: dest,
            title: Self.title(for: now),
            createdAt: now, duration: 0,
            byteSize: Self.fileSize(of: dest),
            transcript: transcript, markers: markers, segments: segments
        )
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            recordings.insert(rec, at: 0)
        }
        refreshMetadata(for: rec)
        compressIfNeeded(rec)
        updateStreak()
        cloudPush(rec)
        return true
    }

    /// 高光合集入库：保留合并后的字幕与片段标记，不参与连续录音天数统计
    @discardableResult
    func saveCompilation(url: URL, title: String, duration: TimeInterval,
                         transcript: String?, segments: [TranscriptSegment],
                         markers: [RecordingMarker]) -> Recording? {
        let dest = uniqueDestination(for: url.lastPathComponent, in: folder)
        do { try FileManager.default.moveItem(at: url, to: dest) } catch { return nil }

        let now = Date()
        let base = dest.deletingPathExtension().lastPathComponent
        var itemMeta = ItemMeta(title: title, createdAt: now, transcript: transcript)
        itemMeta.duration = duration
        itemMeta.markers = markers.isEmpty ? nil : markers
        itemMeta.segments = segments.isEmpty ? nil : segments
        meta[base] = itemMeta
        saveMeta()

        let rec = Recording(
            id: UUID(), url: dest,
            title: title,
            createdAt: now,
            duration: duration,
            byteSize: Self.fileSize(of: dest),
            transcript: transcript,
            markers: markers,
            pinned: false,
            segments: segments
        )
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            recordings.insert(rec, at: 0)
        }
        refreshMetadata(for: rec)
        cloudPush(rec)
        return rec
    }

    /// 手表录音入库：保留手表上的标题、录制时间和时长
    @discardableResult
    func saveWatchRecording(url: URL, title: String, createdAt: Date, duration: TimeInterval,
                            markers: [RecordingMarker] = []) -> Recording? {
        // 重传防御：watch 文件名含录音 id（watch-<UUID>.m4a）。
        // ack 丢失时手表会重传同一 id 的文件——已导入过的直接跳过，避免同一段录音入库两次。
        let watchID = WatchInbox.watchID(ofFileName: url.lastPathComponent)
        if let watchID,
           meta.values.contains(where: { $0.watchID == watchID }) {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        let dest = uniqueDestination(for: url.lastPathComponent, in: folder)
        do { try FileManager.default.moveItem(at: url, to: dest) } catch { return nil }

        let base = dest.deletingPathExtension().lastPathComponent
        var itemMeta = ItemMeta(title: title, createdAt: createdAt)
        itemMeta.duration = duration
        itemMeta.markers = markers.isEmpty ? nil : markers
        itemMeta.watchID = watchID
        meta[base] = itemMeta
        saveMeta()

        let rec = Recording(
            id: UUID(), url: dest,
            title: title,
            createdAt: createdAt,
            duration: duration,
            byteSize: Self.fileSize(of: dest),
            transcript: nil, markers: markers, pinned: false, segments: [], mood: nil
        )
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            recordings.insert(rec, at: 0)
        }
        refreshMetadata(for: rec)
        compressIfNeeded(rec)
        updateStreak()
        cloudPush(rec)
        return rec
    }

    // MARK: - 导入外部音频（录音笔等）
    @discardableResult
    func importFiles(urls: [URL]) -> Int {
        var count = 0
        for src in urls {
            let ext = src.pathExtension.lowercased()
            let allowed = ["m4a", "mp3", "caf", "wav", "aiff", "aif", "aac", "flac", "m4b", "amr"]
            guard allowed.contains(ext) else { continue }
            let dest = uniqueDestination(for: src.lastPathComponent, in: folder)
            do {
                try FileManager.default.copyItem(at: src, to: dest)
                count += 1
                // 「分享到本 App」产生的 Documents/Inbox 临时副本：导入后清掉，避免重复占空间
                if src.path.contains("/Documents/Inbox/") {
                    try? FileManager.default.removeItem(at: src)
                }
            } catch { continue }

            let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
            let date = (attrs?[.creationDate] as? Date) ?? Date()
            let base = dest.deletingPathExtension().lastPathComponent
            if meta[base]?.title == nil {
                meta[base] = ItemMeta(title: src.deletingPathExtension().lastPathComponent,
                                      createdAt: date, transcript: nil, markers: nil)
            }

            let rec = Recording(
                id: UUID(), url: dest,
                title: meta[base]?.title ?? src.deletingPathExtension().lastPathComponent,
                createdAt: date, duration: 0,
                byteSize: Self.fileSize(of: dest),
                transcript: nil, markers: [], pinned: false, segments: [], mood: nil
            )
            recordings.insert(rec, at: 0)
            refreshMetadata(for: rec)
            compressIfNeeded(rec)
            cloudPush(rec)
        }
        if count > 0 { saveMeta() }
        recordings.sort { $0.createdAt > $1.createdAt }
        return count
    }

    /// 导入后按「录完自动转写」开关自动转写（外部音频 / 妙记导入共用）。
    ///
    /// 引擎跟随「设置 › 转写与 AI › 转写引擎」，默认讯飞方言。
    func autoTranscribeAfterImport(_ items: [Recording]) {
        guard UserDefaults.standard.bool(forKey: "settings.autoTranscribe") else { return }
        for rec in items where rec.transcript == nil {
            Task { @MainActor in
                if let out = try? await ASRRouter.transcribe(recording: rec) {
                    setTranscript(out.text, segments: out.segments, for: rec)
                }
            }
        }
    }

    /// 导入音频或视频（视频先提取音轨再转写入库）。
    @discardableResult
    func importMedia(urls: [URL]) async -> Int {
        var audioURLs: [URL] = []
        var temps: [URL] = []
        for u in urls {
            if VideoAudioExtractor.isVideo(u) {
                if let extracted = try? await VideoAudioExtractor.extract(url: u) {
                    let named = FileManager.default.temporaryDirectory
                        .appendingPathComponent(u.deletingPathExtension().lastPathComponent + ".m4a")
                    try? FileManager.default.removeItem(at: named)
                    try? FileManager.default.moveItem(at: extracted, to: named)
                    audioURLs.append(named)
                    temps.append(named)
                }
            } else {
                audioURLs.append(u)
            }
        }
        let n = importFiles(urls: audioURLs)
        for t in temps { try? FileManager.default.removeItem(at: t) }
        return n
    }

    // MARK: - 合并多段录音
    /// 把外部生成的合并文件落库，并将原录音移入回收站（可恢复）
    @discardableResult
    func merge(_ items: [Recording], mergedURL: URL, title: String) -> Recording? {
        guard items.count >= 2 else { return nil }
        let dest = uniqueDestination(for: mergedURL.lastPathComponent, in: folder)
        do { try FileManager.default.moveItem(at: mergedURL, to: dest) } catch { return nil }

        let rec = Recording(
            id: UUID(), url: dest,
            title: title,
            createdAt: Date(), duration: 0,
            byteSize: Self.fileSize(of: dest),
            transcript: nil, markers: [], pinned: false, segments: [], mood: nil
        )
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            recordings.insert(rec, at: 0)
        }
        refreshMetadata(for: rec)
        compressIfNeeded(rec)

        // 原录音移入回收站（可恢复）
        for item in items { delete(item) }
        cloudPush(rec)
        return rec
    }

    // MARK: - 删除 / 回收站

    /// 回收站保留天数（超过后启动时自动清理；0 = 永久保留）
    static var trashRetentionDays: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: "trash.retentionDays")
            return UserDefaults.standard.object(forKey: "trash.retentionDays") == nil ? 30 : max(0, v)
        }
        set { UserDefaults.standard.set(max(0, newValue), forKey: "trash.retentionDays") }
    }

    @discardableResult
    func delete(_ recording: Recording) -> Bool {
        saveErrorMessage = nil
        let dest = uniqueDestination(for: recording.url.lastPathComponent, in: trashFolder)
        do {
            try FileManager.default.moveItem(at: recording.url, to: dest)
        } catch {
            // 移动失败（磁盘满 / 权限）时绝不能「假装删了」：
            // 列表里消失但文件还在原处，下次启动 loadAll 会把它重新扫回来（录音复活）
            saveErrorMessage = String(
                localized: "删除失败：\(error.localizedDescription)。录音仍保留在列表中。")
            return false
        }
        thumbnails[recording.id] = nil
        withAnimation(.easeOut(duration: 0.25)) {
            recordings.removeAll { $0.id == recording.id }
        }
        var trashed = recording
        trashed.url = dest
        trash.insert(trashed, at: 0)

        // 同名冲突时 uniqueDestination 会改名（A.m4a → A-2.m4a）：
        // 元数据必须迁到新 base，否则两条回收站条目会共用同一个 meta key，
        // 时长 / 缩略图 / 转写互相覆盖
        let oldBase = recording.baseName
        let newBase = dest.deletingPathExtension().lastPathComponent
        meta = MetadataMigration.migrate(meta: meta, from: oldBase, to: newBase) { m in
            m.trashedAt = Date()
        }
        saveMeta()
        cloudRemove(oldBase)
        return true
    }

    /// 清理超过保留期的回收站条目（启动时调用）。返回清理条数
    @discardableResult
    func purgeExpiredTrash(now: Date = Date()) -> Int {
        // 旧版本删除的条目没有 trashedAt：按文件修改时间兜底
        var fileDates: [String: Date] = [:]
        for item in trash where meta[item.baseName]?.trashedAt == nil {
            fileDates[item.baseName] =
                (try? FileManager.default.attributesOfItem(atPath: item.url.path)[.modificationDate] as? Date) ?? nil
        }
        let expired = TrashPolicy.expiredItems(in: trash,
                                               meta: meta,
                                               retentionDays: Self.trashRetentionDays,
                                               now: now,
                                               fileDates: fileDates)
        guard !expired.isEmpty else { return 0 }
        for item in expired {
            try? FileManager.default.removeItem(at: item.url)
            meta.removeValue(forKey: item.baseName)
            cloudRemove(item.baseName)
        }
        let expiredIDs = Set(expired.map(\.id))
        trash.removeAll { expiredIDs.contains($0.id) }
        saveMeta()
        return expired.count
    }

    @discardableResult
    func restore(_ recording: Recording) -> Bool {
        saveErrorMessage = nil
        let dest = uniqueDestination(for: recording.url.lastPathComponent, in: folder)
        do {
            try FileManager.default.moveItem(at: recording.url, to: dest)
        } catch {
            // 移动失败却仍插入列表：录音指向不存在的文件，重启后消失（假恢复）
            saveErrorMessage = String(
                localized: "恢复失败：\(error.localizedDescription)。录音仍在回收站中。")
            return false
        }

        // uniqueDestination 可能改名（同名冲突 → xxx-2）：元数据必须跟到新 base，
        // 否则标题/转写/标记/时长全部失联（旧 base 的 meta 成了孤儿）
        let oldBase = recording.baseName
        let newBase = dest.deletingPathExtension().lastPathComponent
        meta = MetadataMigration.migrate(meta: meta, from: oldBase, to: newBase) { m in
            m.trashedAt = nil
        }
        let m = meta[newBase] ?? ItemMeta()

        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            trash.removeAll { $0.id == recording.id }
            var restored = recording
            restored.url = dest
            // 元数据里的标题/时长优先（文件重命名后 base 变了，但内容不该变）
            if let t = m.title, !t.isEmpty { restored.title = t }
            restored.transcript = m.transcript ?? restored.transcript
            restored.markers = m.markers ?? restored.markers
            if let d = m.duration, d > 0 { restored.duration = d }
            restored.trashedAt = nil
            recordings.insert(restored, at: 0)
        }
        // 恢复波形缩略图（delete 时被清掉了；meta 里缓存过就直接用）
        if let bars = m.bars, !bars.isEmpty {
            thumbnails[recording.id] = bars
        }
        saveMeta()
        // 云端记录以 baseName 哈希为 id：改名后必须先删旧记录，否则云上留重复份
        if newBase != oldBase { cloudRemove(oldBase) }
        if let r = recordings.first(where: { $0.id == recording.id }) {
            cloudPush(r)
            // 无缓存缩略图时异步补算
            if thumbnails[recording.id] == nil { refreshMetadata(for: r) }
        }
        return true
    }

    func emptyTrash() {
        for item in trash {
            try? FileManager.default.removeItem(at: item.url)
            meta.removeValue(forKey: item.baseName)
            cloudRemove(item.baseName)
        }
        withAnimation { trash.removeAll() }
        saveMeta()
    }

    // MARK: - 重命名 / 转写 / 标记
    func rename(_ recording: Recording, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[i].title = trimmed
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.title = trimmed
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    func setTranscript(_ text: String,
                       segments: [TranscriptSegment] = [],
                       for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[i].transcript = text
        recordings[i].segments = segments
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.transcript = text
        m.segments = segments
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    func togglePin(_ recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[i].pinned.toggle()
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.pinned = recordings[i].pinned
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    /// 保存手动排序：按给定顺序写入每条录音的 manualOrder。
    /// 用文件名做键，因为 Recording.id 每次启动都会重新生成。
    func setManualOrder(_ ordered: [Recording]) {
        var changed = false
        for (index, rec) in ordered.enumerated() {
            if let i = recordings.firstIndex(where: { $0.id == rec.id }) {
                if recordings[i].manualOrder != index {
                    recordings[i].manualOrder = index
                }
            }
            // 用库内实时 base（rec 可能是改名前的快照）
            let base = recordings.first(where: { $0.id == rec.id })?.baseName ?? rec.baseName
            var m = meta[base] ?? ItemMeta()
            if m.manualOrder != index {
                m.manualOrder = index
                meta[base] = m
                changed = true
            }
        }
        if changed { saveMeta() }
    }

    /// 清除手动顺序（恢复按时间浏览时用）
    func clearManualOrder() {
        for i in recordings.indices { recordings[i].manualOrder = nil }
        var changed = false
        for key in meta.keys {
            if meta[key]?.manualOrder != nil {
                meta[key]?.manualOrder = nil
                changed = true
            }
        }
        if changed { saveMeta() }
    }

    // MARK: - 片段收藏

    func addClip(_ clip: RecordingClip, for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[i].clips.insert(clip, at: 0)
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.clips = recordings[i].clips
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    func renameClip(id: UUID, to name: String, for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }),
              let c = recordings[i].clips.firstIndex(where: { $0.id == id }) else { return }
        recordings[i].clips[c].name = name
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.clips = recordings[i].clips
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    func deleteClip(_ clip: RecordingClip, for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[i].clips.removeAll { $0.id == clip.id }
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.clips = recordings[i].clips
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    func addMarker(_ time: Double, for recording: Recording) {
        addMarker(RecordingMarker(time: time), for: recording)
    }

    /// 新增一个标记点（带名称 / 分组）
    @discardableResult
    func addMarker(_ marker: RecordingMarker, for recording: Recording) -> RecordingMarker? {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return nil }
        recordings[i].markers.append(marker)
        recordings[i].markers.sort { $0.time < $1.time }
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.markers = recordings[i].markers
        meta[recordings[i].baseName] = m
        saveMeta()
        return marker
    }

    /// 更新标记点的名称 / 分组
    func updateMarker(_ marker: RecordingMarker, for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        guard let j = recordings[i].markers.firstIndex(where: { $0.id == marker.id }) else { return }
        recordings[i].markers[j] = marker
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.markers = recordings[i].markers
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    /// 移动标记点到新时间（拖拽时间轴用）。
    ///
    /// 注意：`RecordingMarker.id` 由 time/name/group 组成，改时间后 id 会变，
    /// 所以这里用「旧 id 定位 → 写入新时间 → 重排」的方式处理。
    func moveMarker(_ marker: RecordingMarker, to newTime: Double, for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        guard let j = recordings[i].markers.firstIndex(where: { $0.id == marker.id }) else { return }
        recordings[i].markers[j].time = max(0, newTime)
        recordings[i].markers.sort { $0.time < $1.time }
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.markers = recordings[i].markers
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    /// 删除标记点
    func removeMarker(_ marker: RecordingMarker, for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[i].markers.removeAll { $0.id == marker.id }
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.markers = recordings[i].markers
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    /// 批量把某分组的标记整体改到新分组（用于分组重命名）
    func renameMarkerGroup(from old: String, to new: String, for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        for j in recordings[i].markers.indices where recordings[i].markers[j].group == old {
            recordings[i].markers[j].group = new
        }
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.markers = recordings[i].markers
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    func setMood(_ mood: String?, for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[i].mood = mood
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.mood = mood
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    /// 批量操作撤销历史（全局，跨录音）
    ///
    /// 批量操作可能发生在不同录音里，历史面板的「回滚」要作用于对应的录音，
    /// 所以这里由 store 统一处理：按标记 id 找到所属录音再还原。
    /// 还原标记快照
    ///
    /// - Parameter recordingID: 快照所属录音；有值时**只**还原到这条录音，
    ///   避免撤销「批量删除」时把标记塞进别的录音（原来的实现会落到第一条录音）。
    func restoreMarkers(_ snapshot: [RecordingMarker], recordingID: UUID? = nil) {
        guard !snapshot.isEmpty else { return }
        if let recordingID,
           let rec = recordings.first(where: { $0.id == recordingID }) {
            let existing = Set(rec.markers.map(\.id))
            for m in snapshot {
                if existing.contains(m.id) { updateMarker(m, for: rec) }
                else { addMarker(m, for: rec) }
            }
            return
        }
        for rec in recordings {
            let targets = snapshot.filter { m in
                rec.markers.contains { $0.id == m.id }
            }
            guard !targets.isEmpty else { continue }
            let existing = Set(rec.markers.map(\.id))
            for m in targets {
                if existing.contains(m.id) {
                    updateMarker(m, for: rec)
                } else {
                    addMarker(m, for: rec)
                }
            }
        }
        // 未指定录音且快照里的标记已不存在 → 无法判断归属，直接跳过
        // （旧实现会塞进第一条录音，导致跨录音串数据）
    }

    /// 标记重命名（全局：所有录音里同名说话人一起改）
    ///
    /// - Parameters:
    ///   - oldName: 原说话人名
    ///   - newName: 新名
    /// - Returns: 改动的录音数
    @discardableResult
    func renameSpeakerGlobally(from oldName: String, to newName: String) -> Int {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != oldName else { return 0 }
        var changed = 0
        for i in recordings.indices {
            let rec = recordings[i]
            var segments = rec.segments
            var touched = false
            for s in segments.indices where segments[s].speaker == oldName {
                segments[s].speaker = trimmed
                touched = true
            }
            guard touched else { continue }
            let transcript = (rec.transcript ?? "").replacingOccurrences(
                of: "[\(oldName)]", with: "[\(trimmed)]")
            setTranscript(transcript, segments: segments, for: rec)
            changed += 1
        }
        return changed
    }

    /// 还原说话人改名（撤销用）
    ///
    /// 注意：不能靠「新名 → 原名」反推 —— 合并后多个原名都变成了同一个新名，
    /// 反推会把它们全改成同一个。要靠**逐段快照**精确还原。
    ///
    /// - Parameter snapshot: 每条录音每个分段的原说话人
    func restoreSpeakerRenames(_ snapshot: SpeakerRenameSnapshot) {
        guard !snapshot.items.isEmpty else { return }
        for item in snapshot.items {
            guard let i = recordings.firstIndex(where: { $0.id == item.recordingID }) else { continue }
            var segments = recordings[i].segments
            var touched = false
            // 按段落 id 还原（id 由时间构成，稳定）
            for (idx, seg) in segments.enumerated() {
                guard let original = item.speakers[seg.id] else { continue }
                if seg.speaker != original {
                    segments[idx].speaker = original
                    touched = true
                }
            }
            guard touched else { continue }
            // 转写全文按段落重建（用**还原后**的 segments，否则名字改不回去）。
            // 注意：全局替换前缀无法区分「合并后同名」的多个原名，必须逐段重建。
            let transcript: String
            if segments.isEmpty {
                // 没有分段（纯文本转写）：退回前缀替换，避免把正文清空
                transcript = (recordings[i].transcript ?? "")
                    .replacingOccurrences(of: "[\(snapshot.newName)]", with: "[\(snapshot.oldName)]")
            } else {
                transcript = segments
                    .map { seg in
                        let speaker = seg.speaker ?? ""
                        return speaker.isEmpty ? seg.text : "[\(speaker)]\(seg.text)"
                    }
                    .joined(separator: "\n")
            }
            setTranscript(transcript, segments: segments, for: recordings[i])
        }
    }

    /// 说话人改名的逐段快照
    struct SpeakerRenameSnapshot: Codable, Equatable {
        /// 原名（合并前的代表名）
        var oldName: String
        /// 新名
        var newName: String
        /// 逐段快照
        var items: [Item] = []
        /// 合并前的所有变体名（撤销时用来还原转写里的「[名字]」前缀）
        var variants: [String] = []

        /// 一条录音的快照
        struct Item: Codable, Equatable {
            var recordingID: UUID
            /// 段落 id → 原说话人
            var speakers: [String: String]
        }
    }

    /// 生成说话人改名的逐段快照（改名前调用）
    func snapshotSpeakerRenames(from oldName: String, to newName: String) -> SpeakerRenameSnapshot {
        var items: [SpeakerRenameSnapshot.Item] = []
        for rec in recordings {
            let affected = rec.segments.filter { $0.speaker == oldName }
            guard !affected.isEmpty else { continue }
            var speakers: [String: String] = [:]
            for seg in affected {
                speakers[seg.id] = seg.speaker
            }
            items.append(SpeakerRenameSnapshot.Item(recordingID: rec.id, speakers: speakers))
        }
        return SpeakerRenameSnapshot(oldName: oldName, newName: newName, items: items)
    }

    /// 全部录音里出现过的说话人（去重，按出现次数降序）
    var allSpeakerNames: [String] {
        var counts: [String: Int] = [:]
        for rec in recordings {
            var seen = Set<String>()
            for s in rec.segments {
                guard let name = s.speaker, !name.isEmpty, !seen.contains(name) else { continue }
                seen.insert(name)
                counts[name, default: 0] += 1
            }
        }
        // 词频高的在前；同频按名称自然排序，避免字典遍历顺序导致筛选条跳动
        return counts.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.key.localizedStandardCompare($1.key) == .orderedAscending
        }.map(\.key)
    }

    /// 某说话人出现在几条录音里
    func recordingCount(forSpeaker name: String) -> Int {
        recordings.filter { rec in
            rec.segments.contains { $0.speaker == name }
        }.count
    }

    // MARK: - 标签
    func setTags(_ tags: [String], for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        let cleaned = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        recordings[i].tags = cleaned
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.tags = cleaned.isEmpty ? nil : cleaned
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    func addTag(_ tag: String, for recording: Recording) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        var tags = recordings[i].tags
        if !tags.contains(trimmed) { tags.append(trimmed) }
        setTags(tags, for: recording)
    }

    func removeTag(_ tag: String, for recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        setTags(recordings[i].tags.filter { $0 != tag }, for: recording)
    }

    /// 全局删除标签（所有录音上的该标签都移除）
    func removeTagGlobally(_ tag: String) {
        for rec in recordings where rec.tags.contains(tag) {
            removeTag(tag, for: rec)
        }
    }

    /// 全部已使用的标签（去重排序）
    var allTags: [String] {
        var set = Set<String>()
        for r in recordings where !r.tags.isEmpty {
            r.tags.forEach { set.insert($0) }
        }
        return set.sorted()
    }

    // MARK: - 自动命名
    /// 用转写内容的关键词自动重命名
    func applyAutoTitle(_ recording: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        guard let title = SummaryEngine.suggestTitle(text: recordings[i].transcript ?? "") else { return }
        rename(recordings[i], to: title)
    }

    // MARK: - 位置标签
    func setLocation(_ recording: Recording, lat: Double, lon: Double) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[i].locationLat = lat
        recordings[i].locationLon = lon
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.locationLat = lat
        m.locationLon = lon
        meta[recordings[i].baseName] = m
        saveMeta()
    }

    // MARK: - 备注
    func setNotes(_ recording: Recording, notes: String) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[i].notes = notes
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.notes = notes.isEmpty ? nil : notes
        meta[recordings[i].baseName] = m
        saveMeta()
    }

    // MARK: - 连续录音天数
    private func readStreak() {
        guard let m = meta["_streak"],
              let day = m.title, let count = m.streakCount else { return }
        streakDay = day
        streak = Int(count)
    }

    private func updateStreak() {
        let today = Self.dayString(Date())
        let cal = Calendar.current
        if let last = streakDay {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd"
            if last == today {
                return
            }
            if let lastDate = fmt.date(from: last),
               let yesterday = cal.date(byAdding: .day, value: 1, to: lastDate),
               fmt.string(from: yesterday) == today {
                streak += 1
            } else {
                streak = 1
            }
        } else {
            streak = 1
        }
        streakDay = today
        var m = meta["_streak"] ?? ItemMeta()
        m.title = today
        m.streakCount = streak
        meta["_streak"] = m
        saveMeta()
    }

    private nonisolated static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    // MARK: - 编辑结果替换（裁剪 / 标准化）
    func replaceFile(of recording: Recording, withTempURL tempURL: URL) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        let old = recordings[i]

        let ext = tempURL.pathExtension.lowercased()
        let base = old.baseName
        let dest = folder.appendingPathComponent(base).appendingPathExtension(ext)
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.moveItem(at: tempURL, to: dest) } catch { return }

        // 旧文件不同扩展名时清掉
        if old.url.path != dest.path {
            try? FileManager.default.removeItem(at: old.url)
            thumbnailKeyMove(from: old.id)
        }

        recordings[i].url = dest
        recordings[i].byteSize = Self.fileSize(of: dest)
        thumbnails[recording.id] = nil
        refreshMetadata(for: recordings[i])
        cloudPush(recordings[i])
    }

    private func thumbnailKeyMove(from id: UUID) { thumbnails[id] = nil }

    // MARK: - 搜索
    func filtered(_ query: String) -> [Recording] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return recordings }
        // 支持空格分隔的多关键词（AND 匹配）
        let keys = q.split(separator: " ").map(String.init)
        return recordings.filter { rec in
            let title = rec.title.lowercased()
            let transcript = (rec.transcript ?? "").lowercased()
            let notes = (rec.notes ?? "").lowercased()
            let tags = rec.tags.map { $0.lowercased() }.joined(separator: " ")
            let speakers = rec.segments.compactMap { $0.speaker }.joined(separator: " ").lowercased()
            let haystack = [title, transcript, notes, tags, speakers]
            return keys.allSatisfy { key in
                haystack.contains { $0.contains(key) }
            }
        }
    }

    /// 全部出现过的说话人（跨录音，去重，按频次降序）
    var allSpeakers: [String] {
        var counts: [String: Int] = [:]
        for rec in recordings {
            for seg in rec.segments {
                if let name = seg.speaker, !name.isEmpty {
                    counts[name, default: 0] += 1
                }
            }
        }
        // 词频高的在前；同频按名称自然排序，避免字典遍历顺序导致筛选条跳动
        return counts.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.key.localizedStandardCompare($1.key) == .orderedAscending
        }.map(\.key)
    }

    // MARK: - 元数据加载
    private func refreshMetadata(for recording: Recording) {
        let id = recording.id
        let url = recording.url
        let base = recording.baseName

        // 已缓存过（meta.json）就直接用，不再打开音频文件 —— 录音库变大时启动才不会变慢
        if let cached = meta[base], let dur = cached.duration, dur > 0 {
            if let i = recordings.firstIndex(where: { $0.id == id }) {
                recordings[i].duration = dur
                recordings[i].byteSize = Self.fileSize(of: url)
            }
            if let bars = cached.bars, !bars.isEmpty {
                thumbnails[id] = bars
            }
            return
        }

        Task.detached(priority: .utility) {
            var duration: TimeInterval = 0
            var bars: [Float] = []

            if let file = try? AVAudioFile(forReading: url) {
                let sr = file.processingFormat.sampleRate
                if sr > 0 { duration = Double(file.length) / sr }
                bars = Self.makeThumbnail(from: file, barCount: 32)
            }
            let size = Self.fileSize(of: url)

            // 只捕获不可变值，避免 Swift 6 并发告警
            let finalDuration = duration
            let finalBars = bars
            await MainActor.run {
                guard let i = self.recordings.firstIndex(where: { $0.id == id }) else { return }
                if finalDuration > 0 { self.recordings[i].duration = finalDuration }
                self.recordings[i].byteSize = size
                if !finalBars.isEmpty { self.thumbnails[id] = finalBars }
                // 写回缓存，下次启动直接用
                var m = self.meta[base] ?? ItemMeta()
                if finalDuration > 0 { m.duration = finalDuration }
                if !finalBars.isEmpty { m.bars = finalBars }
                self.meta[base] = m
                self.saveMeta()
            }
        }
    }

    private nonisolated static func makeThumbnail(from file: AVAudioFile, barCount: Int) -> [Float] {
        let format = file.processingFormat
        let sr = format.sampleRate
        let totalFrames = file.length
        guard sr > 0, totalFrames > 0 else { return [] }

        // 只取前 60 秒，且流式分块读取，避免整段载入内存
        let maxFrames = AVAudioFramePosition(min(totalFrames, AVAudioFramePosition(sr * 60)))
        let chunk: AVAudioFrameCount = 65536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return [] }

        var peaks = [Float](repeating: 0, count: barCount)
        var read: AVAudioFramePosition = 0
        while read < maxFrames {
            let n = AVAudioFrameCount(min(AVAudioFramePosition(chunk), maxFrames - read))
            do { try file.read(into: buffer, frameCount: n) } catch { break }
            let count = Int(buffer.frameLength)
            guard count > 0, let data = buffer.floatChannelData?[0] else { break }
            let base = read
            var i = 0
            while i < count {
                let frac = Double(base + AVAudioFramePosition(i)) / Double(maxFrames)
                let bucket = min(barCount - 1, max(0, Int(frac * Double(barCount))))
                let v = abs(data[i])
                if v > peaks[bucket] { peaks[bucket] = v }
                i += 8
            }
            read += AVAudioFramePosition(count)
            if count < Int(n) { break }
        }

        let peakMax = peaks.max() ?? 0
        if peakMax > 0.0005 {
            let scale = min(10.0, 0.95 / peakMax)
            return peaks.map { min(1, max(0.06, $0 * scale)) }
        }
        return Array(repeating: 0.06, count: barCount)
    }

    private nonisolated static func fileSize(of url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: - 压缩成 M4A（caf/wav/aiff）
    private func compressIfNeeded(_ recording: Recording) {
        let ext = recording.url.pathExtension.lowercased()
        guard ["caf", "wav", "aiff", "aif"].contains(ext) else { return }

        let id = recording.id
        let srcURL = recording.url
        let m4aURL = srcURL.deletingPathExtension().appendingPathExtension("m4a")

        Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: srcURL)
            guard let exporter = AVAssetExportSession(asset: asset,
                                                      presetName: AVAssetExportPresetAppleM4A) else { return }
            try? FileManager.default.removeItem(at: m4aURL)

            var ok = false
            if #available(macOS 15.0, iOS 18.0, *) {
                do { try await exporter.export(to: m4aURL, as: .m4a); ok = true } catch { ok = false }
            } else {
                exporter.outputURL = m4aURL
                exporter.outputFileType = .m4a
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    exporter.exportAsynchronously { cont.resume() }
                }
                ok = exporter.status == .completed
            }

            guard ok else {
                try? FileManager.default.removeItem(at: m4aURL)
                return
            }

            let size = Self.fileSize(of: m4aURL)
            await MainActor.run {
                guard let i = self.recordings.firstIndex(where: { $0.id == id }) else { return }
                // 不立即删除源文件，避免正在播放时中断；下次启动统一清理
                self.recordings[i].url = m4aURL
                self.recordings[i].byteSize = size
            }
        }
    }

    // MARK: - 载入
    private func loadAll() {
        // 清理转码残留：同名 .m4a 有效时删除源文件；.m4a 损坏（转码中断残留）时删除 m4a 保留源
        if let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for url in items where ["caf", "wav", "aiff", "aif"].contains(url.pathExtension.lowercased()) {
                let base = url.deletingPathExtension().lastPathComponent
                let m4aURL = folder.appendingPathComponent(base + ".m4a")
                if FileManager.default.fileExists(atPath: m4aURL.path) {
                    if (try? AVAudioFile(forReading: m4aURL)) != nil {
                        try? FileManager.default.removeItem(at: url)
                    } else {
                        try? FileManager.default.removeItem(at: m4aURL)
                    }
                }
            }
        }

        recordings = load(from: folder)
        trash = load(from: trashFolder)
        // 回收站条目回填删除时间（meta 记录优先，旧条目按文件修改时间兜底）
        for i in trash.indices {
            let base = trash[i].baseName
            trash[i].trashedAt = meta[base]?.trashedAt
                ?? (try? FileManager.default.attributesOfItem(atPath: trash[i].url.path)[.modificationDate] as? Date)
        }
        purgeExpiredTrash()

        for rec in recordings {
            refreshMetadata(for: rec)
            compressIfNeeded(rec)
        }
        for rec in trash {
            refreshMetadata(for: rec)
        }
    }

    /// 重新扫描存储目录刷新列表（WebDAV 拉取等外部写入后调用）。
    func reload() {
        loadAll()
    }

    private func load(from dir: URL) -> [Recording] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else { return [] }

        return items.compactMap { url -> Recording? in
            let ext = url.pathExtension.lowercased()
            guard ["m4a", "mp3", "caf", "wav", "aiff", "aif", "aac", "flac", "m4b", "amr"].contains(ext) else { return nil }
            let fileDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            let base = url.deletingPathExtension().lastPathComponent
            let m = meta[base]
            return Recording(
                id: UUID(),
                url: url,
                title: m?.title ?? Self.title(for: m?.createdAt ?? fileDate),
                createdAt: m?.createdAt ?? fileDate,
                duration: 0,
                byteSize: Self.fileSize(of: url),
                transcript: m?.transcript,
                markers: m?.markers ?? [],
                pinned: m?.pinned ?? false,
                manualOrder: m?.manualOrder,
                clips: m?.clips ?? [],
                segments: m?.segments ?? [],
                mood: m?.mood,
                tags: m?.tags ?? [],
                notes: m?.notes,
                locationLat: m?.locationLat,
                locationLon: m?.locationLon,
                folderID: m?.folderID
            )
        }.sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - meta.json
    private func loadMeta() {
        guard let data = try? Data(contentsOf: metaURL),
              let decoded = try? JSONDecoder().decode([String: ItemMeta].self, from: data) else { return }
        meta = decoded
        loadOrganization()
    }

    private func saveMeta() {
        guard let data = try? JSONEncoder().encode(meta) else {
            reportMetaSaveFailure("元数据编码失败")
            return
        }
        do {
            try data.write(to: metaURL, options: .atomic)
            metaSaveFailures.recordSuccess()
        } catch {
            // 磁盘满时：编辑（改名/标签/转写）只在内存生效，重启后全部丢失且无提示
            reportMetaSaveFailure(error.localizedDescription)
        }
    }

    /// 连续失败达阈值才提示；成功后由 saveMeta 清零
    private func reportMetaSaveFailure(_ detail: String) {
        guard metaSaveFailures.recordFailure() else { return }
        saveErrorMessage = String(
            localized: "元数据保存失败：\(detail)。改动重启后可能丢失，请清理磁盘空间。")
    }

    // MARK: - 文件夹与智能收藏夹（组织层，全部存在 meta.json）

    private enum OrgKeys {
        static let folders = "library.folders"
        static let smartFolders = "library.smartFolders"
    }

    private func loadOrganization() {
        if let d = UserDefaults.standard.data(forKey: OrgKeys.folders),
           let f = try? JSONDecoder().decode([LibraryFolder].self, from: d) {
            folders = f
        }
        if let d = UserDefaults.standard.data(forKey: OrgKeys.smartFolders),
           let s = try? JSONDecoder().decode([SmartFolder].self, from: d) {
            smartFolders = s
        }
    }

    private func saveOrganization() {
        if let d = try? JSONEncoder().encode(folders) {
            UserDefaults.standard.set(d, forKey: OrgKeys.folders)
        }
        if let d = try? JSONEncoder().encode(smartFolders) {
            UserDefaults.standard.set(d, forKey: OrgKeys.smartFolders)
        }
    }

    /// 创建手动文件夹
    @discardableResult
    func createFolder(name: String, icon: String = "folder") -> LibraryFolder {
        let f = LibraryFolder(name: name, icon: icon)
        folders.append(f)
        saveOrganization()
        return f
    }

    /// 重命名文件夹
    func renameFolder(_ id: UUID, to name: String) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].name = name
        saveOrganization()
    }

    /// 文件夹排序：把 from 位置的文件夹移到 to 位置（数组顺序即展示顺序）
    func moveFolder(from: Int, to: Int) {
        guard let reordered = LibraryOrder.reordered(folders, from: from, to: to) else { return }
        folders = reordered
        saveOrganization()
    }

    /// 删除文件夹：其中录音回到「未归档」，不丢数据
    func deleteFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        for i in recordings.indices where recordings[i].folderID == id {
            recordings[i].folderID = nil
            var m = meta[recordings[i].baseName] ?? ItemMeta()
            m.folderID = nil
            meta[recordings[i].baseName] = m
        }
        saveMeta()
        saveOrganization()
    }

    /// 把录音移入文件夹；folderID = nil 表示移出（未归档）
    func move(_ recording: Recording, toFolder folderID: UUID?) {
        guard let i = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[i].folderID = folderID
        var m = meta[recordings[i].baseName] ?? ItemMeta()
        m.folderID = folderID
        meta[recordings[i].baseName] = m
        saveMeta()
        cloudPush(recordings[i])
    }

    /// 批量移动
    func move(ids: Set<UUID>, toFolder folderID: UUID?) {
        for rec in recordings where ids.contains(rec.id) {
            move(rec, toFolder: folderID)
        }
    }

    /// 文件夹内的录音（按创建时间降序）
    func recordings(inFolder id: UUID?) -> [Recording] {
        recordings.filter { $0.folderID == id }.sorted { $0.createdAt > $1.createdAt }
    }

    /// 各文件夹的录音数（含未归档：id 为 nil 的 key）
    func folderCounts() -> [UUID?: Int] {
        var counts: [UUID?: Int] = [nil: 0]
        for r in recordings { counts[r.folderID, default: 0] += 1 }
        return counts
    }

    /// 创建智能收藏夹
    @discardableResult
    func createSmartFolder(name: String, icon: String = "sparkles", rule: SmartFolderRule) -> SmartFolder {
        let f = SmartFolder(name: name, icon: icon, rule: rule)
        smartFolders.append(f)
        saveOrganization()
        return f
    }

    /// 更新智能收藏夹规则
    func updateSmartFolder(_ id: UUID, name: String? = nil, icon: String? = nil, rule: SmartFolderRule? = nil) {
        guard let i = smartFolders.firstIndex(where: { $0.id == id }) else { return }
        if let name { smartFolders[i].name = name }
        if let icon { smartFolders[i].icon = icon }
        if let rule { smartFolders[i].rule = rule }
        saveOrganization()
    }

    func deleteSmartFolder(_ id: UUID) {
        smartFolders.removeAll { $0.id == id }
        saveOrganization()
    }

    /// 智能收藏夹命中的录音（实时计算，规则变化无需刷新）
    func recordings(matching smart: SmartFolder, now: Date = Date()) -> [Recording] {
        SmartFolderEngine.filter(recordings: recordings, by: smart.rule, now: now)
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// 各智能收藏夹的命中数
    func smartFolderCounts(now: Date = Date()) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for f in smartFolders {
            counts[f.id] = SmartFolderEngine.filter(recordings: recordings, by: f.rule, now: now).count
        }
        return counts
    }

    // MARK: - iCloud 云同步
    func syncCloud() {
        guard cloud.isEnabled else { return }
        Task {
            cloud.isSyncing = true
            let available = await cloud.checkAvailability()
            guard available else {
                cloud.statusText = String(localized: "iCloud 不可用（未登录，或未配置开发者团队）")
                cloud.isSyncing = false
                return
            }
            do {
                let items = try await cloud.downloadAll()
                for item in items { importDownloaded(item) }
                for rec in recordings { await cloud.upload(rec) }
                cloud.statusText = String(localized: "已同步 \(recordings.count) 条")
            } catch {
                cloud.statusText = String(localized: "同步失败：\(error.localizedDescription)")
            }
            cloud.isSyncing = false
            cloud.lastSyncDate = Date()
        }
    }

    private func cloudPush(_ rec: Recording) {
        guard cloud.isEnabled else { return }
        Task { await cloud.upload(rec) }
    }

    private func cloudRemove(_ baseName: String) {
        guard cloud.isEnabled else { return }
        Task { await cloud.delete(baseName: baseName) }
    }

    private func importDownloaded(_ item: CloudRecording) {
        // 本地已有同名则跳过（本地优先）
        guard !recordings.contains(where: { $0.baseName == item.baseName }) else { return }
        let dest = folder.appendingPathComponent(item.fileName)
        guard !FileManager.default.fileExists(atPath: dest.path) else { return }
        do {
            try FileManager.default.moveItem(at: item.tempFileURL, to: dest)
        } catch { return }

        if meta[item.baseName] == nil {
            meta[item.baseName] = ItemMeta(
                title: item.title,
                createdAt: item.createdAt,
                transcript: item.transcript,
                markers: item.markers.isEmpty ? nil : item.markers,
                segments: item.segments.isEmpty ? nil : item.segments,
                mood: item.mood,
                tags: item.tags.isEmpty ? nil : item.tags
            )
        }
        let rec = Recording(
            id: UUID(), url: dest,
            title: item.title,
            createdAt: item.createdAt,
            duration: item.duration,
            byteSize: Self.fileSize(of: dest),
            transcript: item.transcript,
            markers: item.markers,
            pinned: false,
            segments: item.segments,
            mood: item.mood,
            tags: item.tags
        )
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            recordings.insert(rec, at: 0)
        }
        refreshMetadata(for: rec)
        compressIfNeeded(rec)
        saveMeta()
    }

    private func uniqueDestination(for fileName: String, in dir: URL) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = dir.appendingPathComponent(fileName)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base)-\(index)").appendingPathExtension(ext)
            index += 1
        }
        return candidate
    }

    /// 友好标题：11月1日 15:47
    private nonisolated static func title(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f.string(from: date)
    }
}

/// 生成录音输出 URL
func makeRecordingURL() -> URL {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    let name = formatter.string(from: Date())
    return docs.appendingPathComponent("录音-\(name).caf")
}



