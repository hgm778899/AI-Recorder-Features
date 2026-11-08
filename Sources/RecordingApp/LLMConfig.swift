import Foundation
import SwiftUI

/// 大模型 API 协议风格
enum LLMAPIStyle { case openai, anthropic, gemini }

/// 主流大模型提供商
enum LLMProvider: String, CaseIterable, Identifiable {
    case openai, anthropic, gemini, deepseek, kimi, zhipu, qwen,
         ernie, doubao, hunyuan, spark, yi, minimax, step, baichuan,
         ollama, lmstudio, custom
    var id: String { rawValue }

    var title: String {
        switch self {
        case .openai: return "OpenAI"
        case .anthropic: return "Claude"
        case .gemini: return "Gemini"
        case .deepseek: return "DeepSeek"
        case .kimi: return "Kimi"
        case .zhipu: return String(localized: "智谱 GLM")
        case .qwen: return String(localized: "通义千问")
        case .ernie: return String(localized: "文心一言")
        case .doubao: return String(localized: "豆包")
        case .hunyuan: return String(localized: "腾讯混元")
        case .spark: return String(localized: "讯飞星火")
        case .yi: return String(localized: "零一万物")
        case .minimax: return "MiniMax"
        case .step: return String(localized: "阶跃星辰")
        case .baichuan: return String(localized: "百川")
        case .ollama: return String(localized: "Ollama 本地")
        case .lmstudio: return "LM Studio"
        case .custom: return String(localized: "自定义")
        }
    }

    var baseURL: String {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .deepseek: return "https://api.deepseek.com/v1"
        case .kimi: return "https://api.moonshot.cn/v1"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .ernie: return "https://qianfan.baidubce.com/v2"
        case .doubao: return "https://ark.cn-beijing.volces.com/api/v3"
        case .hunyuan: return "https://api.hunyuan.cloud.tencent.com/v1"
        case .spark: return "https://spark-api-open.xf-yun.com/v1"
        case .yi: return "https://api.lingyiwanwu.com/v1"
        case .minimax: return "https://api.minimax.chat/v1"
        case .step: return "https://api.stepfun.com/v1"
        case .baichuan: return "https://api.baichuan-ai.com/v1"
        case .ollama: return "http://localhost:11434/v1"
        case .lmstudio: return "http://localhost:1234/v1"
        case .custom: return ""
        }
    }

    var style: LLMAPIStyle {
        switch self {
        case .anthropic: return .anthropic
        case .gemini: return .gemini
        default: return .openai
        }
    }

    var models: [String] {
        switch self {
        case .openai: return ["gpt-4o", "gpt-4o-mini", "gpt-4.1", "gpt-4.1-mini", "o3-mini"]
        case .anthropic: return ["claude-sonnet-4-20250514", "claude-3-5-haiku-20241022", "claude-3-5-sonnet-20241022"]
        case .gemini: return ["gemini-2.0-flash", "gemini-1.5-pro", "gemini-1.5-flash"]
        case .deepseek: return ["deepseek-chat", "deepseek-reasoner"]
        case .kimi: return ["moonshot-v1-8k", "moonshot-v1-32k", "moonshot-v1-128k"]
        case .zhipu: return ["glm-4-plus", "glm-4-air", "glm-4-flash"]
        case .qwen: return ["qwen-plus", "qwen-max", "qwen-turbo"]
        case .ernie: return ["ernie-4.0-turbo-8k", "ernie-3.5-8k", "ernie-speed-8k"]
        case .doubao: return ["doubao-pro-32k", "doubao-lite-32k", "doubao-seed-1-6"]
        case .hunyuan: return ["hunyuan-pro", "hunyuan-standard", "hunyuan-turbo"]
        case .spark: return ["4.0Ultra", "generalv3.5", "generalv3"]
        case .yi: return ["yi-lightning", "yi-large", "yi-medium"]
        case .minimax: return ["MiniMax-Text-01", "abab6.5s-chat"]
        case .step: return ["step-1-8k", "step-2-16k"]
        case .baichuan: return ["Baichuan4", "Baichuan3-Turbo"]
        case .ollama: return ["llama3.1", "qwen2.5", "mistral", "gemma2"]
        case .lmstudio: return ["local-model", "loaded-model"]
        case .custom: return []
        }
    }
}

/// 大模型设置：提供商 / 模型 / Key（Keychain）/ 自定义地址。
@MainActor
final class LLMSettings: ObservableObject {
    static let shared = LLMSettings()

    @Published var provider: LLMProvider {
        didSet {
            UserDefaults.standard.set(provider.rawValue, forKey: "llm.provider")
            apiKey = Keychain.read("llm.key.\(provider.rawValue)") ?? ""
            if !provider.models.contains(model) { model = provider.models.first ?? "" }
        }
    }
    @Published var model: String {
        didSet { UserDefaults.standard.set(model, forKey: "llm.model") }
    }
    @Published var customBaseURL: String {
        didSet { UserDefaults.standard.set(customBaseURL, forKey: "llm.customURL") }
    }
    @Published var apiKey: String {
        didSet { Keychain.save("llm.key.\(provider.rawValue)", value: apiKey) }
    }

    init() {
        let p = LLMProvider(rawValue: UserDefaults.standard.string(forKey: "llm.provider") ?? "openai") ?? .openai
        provider = p
        model = UserDefaults.standard.string(forKey: "llm.model") ?? (p.models.first ?? "")
        customBaseURL = UserDefaults.standard.string(forKey: "llm.customURL") ?? ""
        apiKey = Keychain.read("llm.key.\(p.rawValue)") ?? ""
    }

    var isConfigured: Bool {
        if provider == .ollama || provider == .lmstudio { return true }
        return !apiKey.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var effectiveBaseURL: String {
        provider == .custom ? customBaseURL.trimmingCharacters(in: .whitespaces) : provider.baseURL
    }
}
