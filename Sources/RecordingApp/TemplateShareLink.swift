import Foundation

/// 纪要模板的分享链接编解码。
///
/// 链接形如：`recordingapp://template?d=<base64url(json)>`
/// 模板数据压缩后放进 URL，无需服务器即可跨设备分享。
enum TemplateShareLink {

    /// 自定义 URL scheme
    static let scheme = "recordingapp"
    /// 模板分享的 host
    static let host = "template"
    /// query 参数名（承载 base64 数据）
    static let dataKey = "d"

    /// 编码模板为分享链接
    static func encode(_ templates: [SummaryTemplate]) -> String? {
        guard !templates.isEmpty else { return nil }
        let bundle = TemplateBundle(version: 1, exportedAt: Date(), templates: templates)
        guard let data = try? JSONEncoder().encode(bundle) else { return nil }
        // JSON 压缩（去掉空白），再 base64url
        let compact = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let stripped = compact.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) } ?? data
        let b64 = stripped.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(scheme)://\(host)?\(dataKey)=\(b64)"
    }

    /// 从分享链接解析模板
    static func decode(_ link: String) throws -> [SummaryTemplate] {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme == scheme,
              components.host == host,
              let raw = components.queryItems?.first(where: { $0.name == dataKey })?.value,
              !raw.isEmpty else {
            throw TemplateShareError.invalidLink
        }

        // base64url → base64
        var b64 = raw
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        // 补 padding
        let remainder = b64.count % 4
        if remainder > 0 { b64 += String(repeating: "=", count: 4 - remainder) }

        guard let data = Data(base64Encoded: b64) else {
            throw TemplateShareError.invalidLink
        }
        let bundle = try JSONDecoder().decode(TemplateBundle.self, from: data)
        guard !bundle.templates.isEmpty else { throw TemplateShareError.empty }
        return bundle.templates.map { t in
            var copy = t
            copy.isBuiltIn = false
            return copy
        }
    }

    /// 判断字符串是否是模板分享链接
    static func isShareLink(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.lowercased().hasPrefix("\(scheme)://\(host)?")
    }
}

enum TemplateShareError: LocalizedError {
    case invalidLink
    case empty

    var errorDescription: String? {
        switch self {
        case .invalidLink: return String(localized: "不是有效的模板分享链接")
        case .empty: return String(localized: "链接里没有模板")
        }
    }
}
