import Foundation
import CoreML
import AVFoundation
import SwiftUI

/// 端侧离线方言识别：SenseVoice-Small（CoreML / Apple Neural Engine）。
/// 模型按需下载到本机 Documents/sensevoice，离线推理，音频不出设备。
/// 支持普通话/粤语/英/日/韩；徽语等低资源方言精度有限（需微调）。
/// 注意：推理管线需在真机验证（模拟器无 ANE）。
@MainActor
final class LocalASR: ObservableObject {
    static let shared = LocalASR()

    @Published var isBusy = false
    @Published var isDownloading = false
    @Published var downloadProgress: Double = 0
    @Published var statusText = ""

    private var preprocessor: MLModel?
    private var encoder: MLModel?
    private var vocab: [String] = []
    private var blankId = 0

    private static let repo = "FluidInference/sensevoice-small-coreml"
    private static let needed = ["SenseVoicePreprocessor.mlmodelc", "SenseVoiceSmall_int8.mlmodelc", "vocab.json"]

    static var modelDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("sensevoice", isDirectory: true)
    }

    var isReady: Bool {
        let d = Self.modelDir
        return FileManager.default.fileExists(atPath: d.appendingPathComponent("vocab.json").path)
            && FileManager.default.fileExists(atPath: d.appendingPathComponent("SenseVoicePreprocessor.mlmodelc").path)
            && FileManager.default.fileExists(atPath: d.appendingPathComponent("SenseVoiceSmall_int8.mlmodelc").path)
    }

    // MARK: - 模型下载（HuggingFace）
    func downloadModels() async throws {
        guard !isDownloading else { return }
        isDownloading = true
        downloadProgress = 0
        statusText = String(localized: "正在下载端侧模型（约 230MB）…")
        defer { isDownloading = false }
        let fm = FileManager.default
        try fm.createDirectory(at: Self.modelDir, withIntermediateDirectories: true)

        // 枚举仓库文件树
        guard let treeURL = URL(string: "https://huggingface.co/api/models/\(Self.repo)/tree/main?recursive=true") else {
            throw NSError(domain: "LocalASR", code: 3, userInfo: [NSLocalizedDescriptionKey: String(localized: "模型地址无效")])
        }
        let (treeData, _) = try await URLSession.shared.data(from: treeURL)
        guard let tree = try JSONSerialization.jsonObject(with: treeData) as? [[String: Any]] else {
            throw NSError(domain: "LocalASR", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "无法获取模型文件列表")])
        }
        let files = tree.compactMap { $0["path"] as? String }
            .filter { path in Self.needed.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) }
            .filter { path in
                let type = tree.first(where: { ($0["path"] as? String) == path })?["type"] as? String
                return type == "file"
            }
        guard !files.isEmpty else {
            throw NSError(domain: "LocalASR", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "未找到模型文件")])
        }
        for (i, path) in files.enumerated() {
            guard let url = URL(string: "https://huggingface.co/\(Self.repo)/resolve/main/\(path)")
                    ?? URL(string: "https://huggingface.co/\(Self.repo)/resolve/main/\(path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")")
            else {
                throw NSError(domain: "LocalASR", code: 4, userInfo: [NSLocalizedDescriptionKey: String(localized: "模型文件地址无效")])
            }
            let (data, _) = try await URLSession.shared.data(from: url)
            let dest = Self.modelDir.appendingPathComponent(path)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: dest)
            downloadProgress = Double(i + 1) / Double(files.count)
        }
        statusText = String(localized: "模型已就绪")
        try loadModels()
    }

    // MARK: - 加载
    func loadModels() throws {
        let d = Self.modelDir
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        preprocessor = try MLModel(contentsOf: d.appendingPathComponent("SenseVoicePreprocessor.mlmodelc"), configuration: config)
        encoder = try MLModel(contentsOf: d.appendingPathComponent("SenseVoiceSmall_int8.mlmodelc"), configuration: config)
        let vdata = try Data(contentsOf: d.appendingPathComponent("vocab.json"))
        if let arr = try JSONSerialization.jsonObject(with: vdata) as? [String] {
            vocab = arr
        } else if let dict = try JSONSerialization.jsonObject(with: vdata) as? [String: Any],
                  let arr = dict["vocab"] as? [String] {
            vocab = arr
        }
        blankId = vocab.firstIndex(of: "<blank>") ?? vocab.firstIndex(of: "<ctc_blank>") ?? 0
    }

    private func ensureLoaded() throws {
        if preprocessor == nil || encoder == nil || vocab.isEmpty { try loadModels() }
    }

    // MARK: - 转写（≤30s 分块）
    func transcribe(url: URL) async throws -> String {
        guard isReady else {
            throw NSError(domain: "LocalASR", code: 3, userInfo: [NSLocalizedDescriptionKey: String(localized: "请先下载端侧模型")])
        }
        try ensureLoaded()
        let chunk = 16000 * 25   // 25s 一块（SenseVoice 上限 30s）
        var texts: [String] = []
        var i = 0
        while true {
            let samples = try await Task.detached(priority: .userInitiated) {
                try ASRAudio.samples16k(url: url, from: i, maxSamples: chunk)
            }.value
            if samples.isEmpty { break }
            let t = try infer(samples)
            if !t.isEmpty { texts.append(t) }
            i += samples.count
        }
        return texts.joined(separator: "\n")
    }

    // MARK: - 单块推理
    private func infer(_ samples: [Int16]) throws -> String {
        guard let pre = preprocessor, let enc = encoder else { return "" }
        // waveform fp32 ×32768（kaldi 缩放）
        let n = samples.count
        let wave = try MLMultiArray(shape: [1, NSNumber(value: n)], dataType: .float32)
        let wp = wave.dataPointer.bindMemory(to: Float.self, capacity: n)
        for j in 0..<n { wp[j] = Float(samples[j]) }
        let preIn = try MLDictionaryFeatureProvider(dictionary: ["waveform": wave])
        let preOut = try pre.prediction(from: preIn)
        guard let features = preOut.featureValue(for: "features")?.multiArrayValue else { return "" }

        // 取特征 [1, T, 560]，pad T 到枚举桶
        let shape = features.shape.map { $0.intValue }
        let T = shape.count >= 2 ? shape[1] : 0
        let D = shape.count >= 3 ? shape[2] : 560
        let bucket = [128, 256, 512, 1024, 1800].first(where: { $0 >= T }) ?? 1800
        let speech = try MLMultiArray(shape: [1, NSNumber(value: bucket), NSNumber(value: D)], dataType: .float32)
        let sp = speech.dataPointer.bindMemory(to: Float.self, capacity: bucket * D)
        let fp = features.dataPointer.bindMemory(to: Float.self, capacity: T * D)
        for t in 0..<T { for d in 0..<D { sp[t * D + d] = fp[t * D + d] } }

        let lang = try MLMultiArray(shape: [1], dataType: .int32)
        lang[0] = 0   // auto
        let textnorm = try MLMultiArray(shape: [1], dataType: .int32)
        textnorm[0] = 1
        let encIn = try MLDictionaryFeatureProvider(dictionary: ["speech": speech, "language": lang, "textnorm": textnorm])
        let encOut = try enc.prediction(from: encIn)
        // 输出 logits（取第一个 multiArray）
        guard let logits = encOut.featureValue(for: "logits")?.multiArrayValue
                ?? encOut.featureValue(for: "ctc")?.multiArrayValue
                ?? encOut.featureValue(for: "output")?.multiArrayValue else { return "" }
        return decodeCTC(logits)
    }

    // MARK: - CTC 贪心解码 + SentencePiece 还原
    private func decodeCTC(_ logits: MLMultiArray) -> String {
        let shape = logits.shape.map { $0.intValue }
        guard shape.count == 3 else { return "" }
        let T = shape[1], V = shape[2]
        let ptr = logits.dataPointer.bindMemory(to: Float.self, capacity: T * V)
        var ids: [Int] = []
        var prev = -1
        for t in 0..<T {
            var best = 0; var bestVal: Float = -.infinity
            let base = t * V
            for v in 0..<V {
                let val = ptr[base + v]
                if val > bestVal { bestVal = val; best = v }
            }
            if best != prev && best != blankId { ids.append(best) }
            prev = best
        }
        return detokenize(ids)
    }

    private func detokenize(_ ids: [Int]) -> String {
        var pieces: [String] = []
        for id in ids {
            guard id >= 0 && id < vocab.count else { continue }
            let tok = vocab[id]
            if tok.hasPrefix("<|") || tok.hasPrefix("<0x") { continue }  // 跳过语种/情感/事件标记
            pieces.append(tok)
        }
        var s = pieces.joined()
        s = s.replacingOccurrences(of: "▁", with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}