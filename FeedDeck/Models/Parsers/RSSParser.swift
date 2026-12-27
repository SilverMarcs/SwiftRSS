//
//  RSSParser.swift
//  SwiftRSS
//
//  Created by Zabir Raihan on 23/10/2025.
//

import Foundation
import Fuzi

nonisolated struct RSSParser: FeedParser {
    let baseURL: URL
    private let imgRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: #"<img[^>]+src=["\']([^"\']+)["\']"#, options: .caseInsensitive)
    }()
    
    func parseItems(from document: Fuzi.XMLDocument) throws -> [FeedItem] {
        var itemNodes = Array(document.xpath("/rss/channel/item"))
        // RSS 1.0 (RDF) — items are at the root level, not nested in channel
        if itemNodes.isEmpty {
            itemNodes = Array(document.xpath("//*[local-name()='item']"))
        }
        return itemNodes.compactMap { parseItem($0) }
    }

    func parseMeta(from document: Fuzi.XMLDocument) -> FeedMeta {
        var meta = FeedMeta()
        meta.title = document.firstChild(xpath: "/rss/channel/title")?.stringValue
            ?? document.firstChild(xpath: "//*[local-name()='channel']/*[local-name()='title']")?.stringValue
        meta.thumbnailURL = FeedMeta.faviconURL(for: baseURL)
        return meta
    }
    
    private func parseItem(_ itemNode: Fuzi.XMLElement) -> FeedItem? {
        guard let link = extractLink(from: itemNode, tag: "link") else { return nil }
        var item = FeedItem(
            title: itemNode.firstChild(tag: "title")?.stringValue ?? "",
            link: link,
            contentHTML: nil,
            author: nil,
            publishedAt: nil,
            featuredImageURL: nil
        )
        
        // Content (prefer content:encoded over description)
        let contentEncoded = itemNode.firstChild(xpath: "*[local-name()='encoded']")?.stringValue
        let description = itemNode.firstChild(tag: "description")?.stringValue
        item.contentHTML = contentEncoded ?? description
        
        // Author
        item.author = itemNode.firstChild(tag: "author")?.stringValue ??
                     itemNode.firstChild(xpath: "*[local-name()='creator']")?.stringValue
        
        // Published date (pubDate for RSS 2.0, dc:date for RSS 1.0/RDF)
        if let dateString = itemNode.firstChild(tag: "pubDate")?.stringValue ??
                           itemNode.firstChild(tag: "published")?.stringValue ??
                           itemNode.firstChild(xpath: "*[local-name()='date']")?.stringValue {
            item.publishedAt = RFCDate.parse(dateString)
        }
        
        // Featured image
        item.featuredImageURL = extractImage(from: itemNode, html: item.contentHTML)
        
        return item
    }
    
    private func extractImage(from itemNode: Fuzi.XMLElement, html: String?) -> URL? {
        // Try enclosure first
        if let enclosure = itemNode.firstChild(tag: "enclosure"),
           let type = enclosure["type"],
           type.hasPrefix("image/"),
           let urlString = enclosure["url"],
           let url = URL(string: urlString, relativeTo: baseURL) {
            return url.absoluteURL
        }
        
        // Try media:content or media:thumbnail
        if let mediaURL = itemNode.firstChild(xpath: "*[local-name()='content']")?["url"] ??
                         itemNode.firstChild(xpath: "*[local-name()='thumbnail']")?["url"],
           let url = URL(string: mediaURL, relativeTo: baseURL) {
            return url.absoluteURL
        }
        
        // Extract from HTML content as fallback
        if let html = html {
            return extractImageFromHTML(html)
        }
        
        return nil
    }
    
    private func extractLink(from node: Fuzi.XMLElement, tag: String) -> URL? {
        // Try every <link>: an <atom:link> element can come first, and some feeds wrap the URL in whitespace.
        for linkNode in node.children(tag: tag) {
            let linkString = linkNode.stringValue
            if let url = URL(string: linkString, relativeTo: baseURL)
                ?? URL(string: linkString.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: baseURL) {
                return url.absoluteURL
            }
        }
        // Without a link, fall back to a permalink guid, then the enclosure, so items don't collapse into the feed URL.
        if let guid = node.firstChild(tag: "guid"), guid["isPermaLink"] != "false",
           let url = URL(string: guid.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)), ["http", "https"].contains(url.scheme?.lowercased()) {
            return url
        }
        if let urlString = node.firstChild(tag: "enclosure")?["url"],
           let url = URL(string: urlString, relativeTo: baseURL) {
            return url.absoluteURL
        }
        return nil
    }
    
    private func extractImageFromHTML(_ html: String) -> URL? {
        guard let regex = imgRegex else { return nil }
        
        let range = NSRange(html.startIndex..., in: html)
        guard let match = regex.firstMatch(in: html, range: range) else { return nil }
        
        let urlRange = match.range(at: 1)
        guard let swiftRange = Range(urlRange, in: html) else { return nil }
        
        let urlString = String(html[swiftRange])
        return URL(string: urlString, relativeTo: baseURL)?.absoluteURL
    }
    
}
