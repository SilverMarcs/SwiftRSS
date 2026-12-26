import Foundation
import Fuzi

/// Protocol for feed format parsers
nonisolated protocol FeedParser {
    /// Parse feed items from XML document
    func parseItems(from document: Fuzi.XMLDocument) throws -> [FeedItem]
    
    /// Parse feed metadata from XML document
    func parseMeta(from document: Fuzi.XMLDocument) -> FeedMeta
}
