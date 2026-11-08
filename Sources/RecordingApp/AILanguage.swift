import Foundation

/// AI 输出语言跟随 App 界面语言（即系统语言）。
/// 生成式任务（纪要/问答/长文/标签/章节/情绪）附加输出指令；
/// 校对类任务保留原文语言，不注入。
enum AILanguage {
    /// 当前界面是否中文
    static var isChinese: Bool {
        let lang = Bundle.main.preferredLocalizations.first ?? "zh-Hans"
        return lang.hasPrefix("zh")
    }

    /// 附加到生成式 prompt 末尾的输出语言指令
    static var outputDirective: String {
        isChinese ? "请始终用中文回答。" : "Always respond in English."
    }
}