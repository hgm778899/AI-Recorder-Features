import Foundation
import Speech
import SwiftUI
import FoundationModels

/// 热词（提升专有名词识别）+ 转写纠错。
///
/// 统一走 HotwordStore：一处维护，三条识别链路共用
/// （讯飞 dhw 会话热词 / Apple contextualStrings / 自建服务器 hotwords 字段）。
enum Hotwords {
    /// 兼容旧代码的字符串形式
    static var raw: String {
        get { HotwordStore.shared.words.joined(separator: ",") }
        set {
            HotwordStore.shared.words = newValue
                .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" || $0 == "、" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
    }
    /// 用户词 + 专业领域词
    static var list: [String] { HotwordStore.shared.allTerms }
}

/// 转写偏好：语言/方言 + 专业领域。
enum TranscriptionPrefs {
    static var locale: String {
        get { UserDefaults.standard.string(forKey: "asr.locale") ?? "zh-CN" }
        set { UserDefaults.standard.set(newValue, forKey: "asr.locale") }
    }
    static var domain: String {
        get { UserDefaults.standard.string(forKey: "asr.domain") ?? "none" }
        set { UserDefaults.standard.set(newValue, forKey: "asr.domain") }
    }
    static var engine: String {
        get { UserDefaults.standard.string(forKey: "asr.engine") ?? "xfyun" }
        set { UserDefaults.standard.set(newValue, forKey: "asr.engine") }
    }
    static let locales: [(id: String, name: String)] = [
        ("zh-CN", "普通话"), ("zh-HK", "粤语"), ("zh-TW", "台湾国语"),
        ("en-US", "英语"), ("ja-JP", "日语"), ("ko-KR", "韩语")
    ]
}

/// 专业领域词库（注入 contextualStrings 提升术语识别）。
enum DomainLexicon {
    static let domains: [(id: String, name: String)] = [
        ("none", "通用"), ("medical", "医疗"), ("legal", "法律"),
        ("finance", "金融"), ("tech", "互联网")
    ]
    static func terms(_ id: String) -> [String] {
        switch id {
        case "medical": return ["临床", "诊断", "处方", "剂量", "适应症", "禁忌症", "血常规", "影像", "病理", "随访", "医保", "主治医师"]
        case "legal": return ["原告", "被告", "诉讼", "仲裁", "合同", "违约", "侵权", "举证", "庭审", "判决", "律师", "法务"]
        case "finance": return ["营收", "净利润", "毛利率", "现金流", "估值", "融资", "股权", "董事会", "财报", "同比", "环比", "风控"]
        case "tech": return ["微服务", "容器化", "部署", "迭代", "需求", "接口", "架构", "算法", "大模型", "算力", "灰度", "回滚"]
        default: return []
        }
    }
}

@MainActor
enum TranscriptProofreader {
    /// 用大模型校对转写错字；未配置时返回原文。
    static func correct(_ text: String) async -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return text }
        let instruction = """
        你是语音转写校对员。修正下面转写文本中的错别字、同音字和标点，\
        保持原意与口语风格，不要增删内容。只输出校对后的文本。
        """
        if LLMSettings.shared.isConfigured {
            if let r = try? await LLMClient.chat(system: instruction, user: String(t.prefix(6000)), followOutputLanguage: false) {
                return r
            }
        }
        if #available(macOS 26.0, iOS 26.0, *) {
            if let r = try? await FoundationModelsBridge.proofread(t) { return r }
        }
        return text
    }
}

@available(macOS 26.0, iOS 26.0, *)
extension FoundationModelsBridge {
    static func proofread(_ text: String) async throws -> String {
        let session = LanguageModelSession(instructions: "修正转写错别字与标点，保持原意，只输出校对后文本。")
        return try await session.respond(to: String(text.prefix(6000))).content
    }
}
