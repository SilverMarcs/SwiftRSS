//
//  OPMLParser.swift
//  SwiftRSS
//
//  Created by Zabir Raihan on 20/10/2025.
//

import Foundation

class OPMLParser: NSObject, XMLParserDelegate {
    private var urls: [URL] = []
    private var currentUrl: String?
    
    static func parse(data: Data) -> [URL] {
        let opmlParser = OPMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = opmlParser
        parser.parse()
        return opmlParser.urls
    }
    
    // MARK: - XMLParserDelegate
    
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String : String] = [:]) {
        // Exporters vary type ("rss", "RSS", "atom" or none), so any outline with an xmlUrl is a feed.
        if elementName == "outline", let xmlUrl = attributeDict["xmlUrl"], !xmlUrl.isEmpty {
            currentUrl = xmlUrl
        }
    }
    
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "outline",
           let urlString = currentUrl,
           let url = URL(string: urlString) {
            var secureUrl = url
            if url.scheme?.lowercased() == "http",
               var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                components.scheme = "https"
                secureUrl = components.url ?? url
            }
            
            urls.append(secureUrl)
            currentUrl = nil
        }
    }
}
