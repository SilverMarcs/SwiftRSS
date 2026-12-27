import CryptoKit
import Foundation
import Fuzi

// Fetch and parse run off the main actor; only the Sendable FetchedFeed comes back to the caller.
nonisolated enum FeedService {
    @concurrent
    static func fetch(url: URL) async throws -> FetchedFeed {
        var request = URLRequest(url: url)
        // A stalled host otherwise holds the refresh for URLSession's 60s default.
        request.timeoutInterval = 20
        request.setValue("application/rss+xml, application/atom+xml, application/xml;q=0.9, text/xml;q=0.8, */*;q=0.5",
                         forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw FeedError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw FeedError.badStatus(response.statusCode) }
        guard let document = try? Fuzi.XMLDocument(data: data),
              let format = detectFormat(of: document, data: data) else { throw FeedError.notFeed }

        let parser: any FeedParser = switch format {
        case .rss2: RSSParser(baseURL: url)
        case .atom: AtomParser(baseURL: url)
        }
        return FetchedFeed(
            metadata: parser.parseMeta(from: document),
            items: try parser.parseItems(from: document),
            bodyHash: SHA256.hash(data: data)
        )
    }

    private static func detectFormat(of document: Fuzi.XMLDocument, data: Data) -> FeedFormat? {
        // The root element decides. libxml2 has already handled the BOM, the declared encoding
        // (UTF-16, ISO-8859-1, ...) and any stylesheet or comment prolog, which a byte prefix can't.
        switch document.root?.tag?.lowercased() {
        case "rss", "rdf": return .rss2
        case "feed": return .atom
        default: break
        }
        // Unusual root: keep the old check on the first 512 bytes.
        let prefix = String(data: data.prefix(512), encoding: .utf8)?.lowercased() ?? ""
        if prefix.contains("<rss") || prefix.contains("<rdf") { return .rss2 }
        if prefix.contains("<feed") { return .atom }
        return nil
    }
}
