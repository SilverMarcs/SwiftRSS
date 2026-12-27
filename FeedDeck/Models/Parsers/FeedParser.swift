import Foundation
import Fuzi

/// Protocol for feed format parsers
nonisolated protocol FeedParser {
    var baseURL: URL { get }

    /// Parse feed items from XML document
    func parseItems(from document: Fuzi.XMLDocument) throws -> [FeedItem]
    
    /// Parse feed metadata from XML document
    func parseMeta(from document: Fuzi.XMLDocument) -> FeedMeta
}

private nonisolated let imgTagRegex = try? NSRegularExpression(
    pattern: #"<img[^>]+src=["\']([^"\']+)["\']"#, options: .caseInsensitive
)

nonisolated extension FeedParser {
    /// The first `<img src>` in an item's HTML, resolved against the feed URL.
    func extractImageFromHTML(_ html: String) -> URL? {
        guard let regex = imgTagRegex,
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else { return nil }
        return URL(string: String(html[range]), relativeTo: baseURL)?.absoluteURL
    }
}
