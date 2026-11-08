import Foundation
import SwiftUI

/// 播客 RSS 发布：把录音生成标准 RSS feed（含 enclosure）。
@MainActor
enum PodcastRSS {

    static func generate(store: RecordingStore, channelTitle: String, baseURL: String, author: String) -> String {
        let base = baseURL.hasSuffix("/") ? baseURL : baseURL + "/"
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        var items = ""
        for rec in store.recordings {
            let enclosureURL = base + rec.fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
            let desc = (rec.transcript ?? rec.title).prefix(300)
            items += """
            <item>
              <title>\(escape(rec.title))</title>
              <description>\(escape(String(desc)))</description>
              <pubDate>\(fmt.string(from: rec.createdAt))</pubDate>
              <enclosure url="\(enclosureURL)" length="\(rec.byteSize)" type="audio/mp4"/>
              <guid isPermaLink="false">\(rec.baseName)</guid>
              <itunes:duration>\(Int(rec.duration))</itunes:duration>
            </item>
            """
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
        <channel>
          <title>\(escape(channelTitle))</title>
          <link>\(escape(base))</link>
          <description>\(escape(channelTitle)) 播客</description>
          <language>zh-cn</language>
          <itunes:author>\(escape(author))</itunes:author>
          \(items)
        </channel>
        </rss>
        """
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
