import CryptoKit
import Foundation

nonisolated struct FetchedFeed: Sendable {
    let metadata: FeedMeta
    let items: [FeedItem]
    let bodyHash: SHA256.Digest
}
