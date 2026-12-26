import Foundation

nonisolated struct FetchedFeed: Sendable {
    let metadata: FeedMeta
    let items: [FeedItem]
}
