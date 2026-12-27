//
//  AtomParser.swift
//  SwiftRSS
//
//  Created by Zabir Raihan on 23/10/2025.
//

import Foundation
import Fuzi

nonisolated struct AtomParser: FeedParser {
    let baseURL: URL
    
    func parseItems(from document: Fuzi.XMLDocument) throws -> [FeedItem] {
        let entryNodes = document.xpath("/feed/entry")
        let entries = entryNodes.isEmpty ? document.xpath("//*[local-name()='entry']") : entryNodes
        return entries.compactMap { parseItem($0) }
    }
    
    func parseMeta(from document: Fuzi.XMLDocument) -> FeedMeta {
        var meta = FeedMeta()

        meta.title = document.firstChild(xpath: "/feed/title")?.stringValue ??
                    document.firstChild(xpath: "//*[local-name()='feed']/*[local-name()='title']")?.stringValue

        meta.thumbnailURL = FeedMeta.faviconURL(for: baseURL)
        return meta
    }
    
    private func parseItem(_ entryNode: Fuzi.XMLElement) -> FeedItem? {
        guard let link = extractLink(from: entryNode) else { return nil }
        var item = FeedItem(
            title: entryNode.firstChild(tag: "title")?.stringValue ?? "",
            link: link,
            contentHTML: nil,
            author: nil,
            publishedAt: nil,
            featuredImageURL: nil
        )
        
        // Content (prefer content over summary)
        let content = entryNode.firstChild(tag: "content")?.stringValue
        let summary = entryNode.firstChild(tag: "summary")?.stringValue
        item.contentHTML = content ?? summary
        
        // Author
        item.author = entryNode.firstChild(xpath: "author/name")?.stringValue ??
                     entryNode.firstChild(xpath: "*[local-name()='author']/*[local-name()='name']")?.stringValue
        
        // Published date
        if let dateString = entryNode.firstChild(tag: "published")?.stringValue ??
                           entryNode.firstChild(tag: "updated")?.stringValue {
            item.publishedAt = RFCDate.parse(dateString)
        }
        
        // Extract image from HTML content
        if let html = item.contentHTML {
            item.featuredImageURL = extractImageFromHTML(html)
        }
        
        return item
    }
    
    private func extractLink(from node: Fuzi.XMLElement) -> URL? {
        // Prefer rel="alternate" (the default when rel is missing, RFC 4287); Blogger lists rel="edit" first.
        let links = node.children(tag: "link").filter { $0["href"] != nil }
        let linkElement = links.first { ($0["rel"] ?? "alternate") == "alternate" }
            ?? links.first { $0["type"] == "text/html" }
            ?? links.first
        if let href = linkElement?["href"],
           let url = URL(string: href, relativeTo: baseURL) {
            return url.absoluteURL
        }
        // Without a link, use the entry id only when it is a web URL, so entries don't collapse into the feed URL.
        if let id = node.firstChild(tag: "id")?.stringValue,
           let url = URL(string: id), ["http", "https"].contains(url.scheme?.lowercased()) {
            return url
        }
        return nil
    }
    
    private func extractImageFromHTML(_ html: String) -> URL? {
        let pattern = #"<img[^>]+src=["\']([^"\']+)["\']"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }
        
        let range = NSRange(html.startIndex..., in: html)
        guard let match = regex.firstMatch(in: html, range: range) else { return nil }
        
        let urlRange = match.range(at: 1)
        guard let swiftRange = Range(urlRange, in: html) else { return nil }
        
        let urlString = String(html[swiftRange])
        return URL(string: urlString, relativeTo: baseURL)?.absoluteURL
    }
    
}
