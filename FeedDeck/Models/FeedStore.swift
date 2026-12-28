import CryptoKit
import SwiftUI
import SwiftData

@Observable
@MainActor
final class FeedStore {
    private var activeRefreshes = 0
    var isRefreshing: Bool { activeRefreshes > 0 }

    @ObservationIgnored
    let modelContext: ModelContext

    /// What each feed URL's last saved merge was based on. A refresh that gets the same key skips the merge.
    @ObservationIgnored
    private var lastMerges: [URL: MergeKey] = [:]

    /// The article count the last saved refresh left behind. Any other count means rows were added or
    /// deleted outside our merges (sync from another device, adding or removing a feed).
    @ObservationIgnored
    private var expectedArticleCount: Int?

    private struct MergeKey: Equatable {
        let bodyHash: SHA256.Digest
        let limitArticlesPerFeed: Bool
        let feedIDs: Set<PersistentIdentifier>
    }

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Refresh

    /// Returns true when the refresh wasn't cancelled and at least one feed was fetched. Only then is
    /// lastRefreshDate stamped, so a cancelled or offline refresh doesn't hold off auto-refresh for an hour.
    @discardableResult
    func refreshAll() async -> Bool {
        await refresh(feedURLs: nil)
    }

    /// Refreshes only the feeds with these URLs, or every feed when nil. Only a full refresh stamps
    /// lastRefreshDate, since a single feed being current says nothing about the others.
    @discardableResult
    func refresh(feedURLs only: Set<URL>?) async -> Bool {
        activeRefreshes += 1
        defer { activeRefreshes -= 1 }

        let feeds: [Feed]
        do {
            feeds = try modelContext.fetch(FetchDescriptor<Feed>())
        } catch { return false }

        let feedURLs = Set(feeds.compactMap(\.url)).filter { only?.contains($0) ?? true }
        var fetchedAny = false
        let feedsByURL = Dictionary(grouping: feeds, by: \.url)
        var merges: [URL: MergeKey] = [:]
        let articleCount = try? modelContext.fetchCount(FetchDescriptor<Article>())
        if articleCount == nil || articleCount != expectedArticleCount {
            lastMerges.removeAll()
        }
        var mergedDelta = 0

        await withTaskGroup(of: (URL, FetchedFeed?).self) { group in
            for url in feedURLs {
                group.addTask {
                    let result = try? await FeedService.fetch(url: url)
                    return (url, result)
                }
            }
            for await (url, result) in group {
                guard !Task.isCancelled, let result else { continue }
                fetchedAny = true

                let targets = (feedsByURL[url] ?? []).filter { !$0.isDeleted && $0.modelContext != nil }
                let key = MergeKey(
                    bodyHash: result.bodyHash,
                    limitArticlesPerFeed: UserDefaults.standard.bool(forKey: "limitArticlesPerFeed"),
                    feedIDs: Set(targets.map(\.persistentModelID))
                )
                // The same body was already merged into these same feeds and saved.
                guard lastMerges[url] != key else { continue }
                for feed in targets {
                    mergedDelta += mergeArticles(result.items, into: feed)
                }
                merges[url] = key
            }
        }
        do {
            try modelContext.save()
            lastMerges.merge(merges) { $1 }
            expectedArticleCount = articleCount.map { $0 + mergedDelta }
        } catch {}

        guard fetchedAny, !Task.isCancelled else { return false }
        if only == nil {
            UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "lastRefreshDate")
        }
        return true
    }

    /// Returns the number of articles inserted minus the number deleted.
    @discardableResult
    private func mergeArticles(_ items: [FeedItem], into feed: Feed) -> Int {
        var delta = 0
        let storedArticles = feed.articles ?? []
        let storedByID = Dictionary(
            storedArticles.map { ($0.articleID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let fetchedByID = Dictionary(
            items.map { (URLNormalizer.normalizedArticleID(from: $0.link), $0) },
            uniquingKeysWith: { _, last in last }
        )

        var datesByID = storedByID.mapValues(\.publishedAt)
        for (id, item) in fetchedByID {
            // Undated entries keep a stable position across refreshes.
            datesByID[id] = item.publishedAt ?? datesByID[id] ?? .distantPast
        }

        let retainedIDs: Set<String>
        if UserDefaults.standard.bool(forKey: "limitArticlesPerFeed") {
            let newest = datesByID.sorted {
                $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
            }
            // Starred articles are kept even when they fall outside the newest 50.
            let starredIDs = storedArticles.lazy.filter(\.isStarred).map(\.articleID)
            retainedIDs = Set(newest.prefix(50).map(\.key)).union(starredIDs)
        } else {
            retainedIDs = Set(datesByID.keys)
        }

        for (id, item) in fetchedByID where retainedIDs.contains(id) {
            let publishedAt = datesByID[id] ?? .distantPast
            if let article = storedByID[id] {
                // Assigning an equal value still marks the article changed, so the save would rewrite every row.
                if article.link != item.link { article.link = item.link }
                if article.title != item.title { article.title = item.title }
                if article.author != item.author { article.author = item.author }
                if article.featuredImageURL != item.featuredImageURL { article.featuredImageURL = item.featuredImageURL }
                if article.publishedAt != publishedAt { article.publishedAt = publishedAt }
            } else {
                modelContext.insert(Article(
                    feed: feed,
                    link: item.link,
                    title: item.title,
                    author: item.author,
                    featuredImageURL: item.featuredImageURL,
                    publishedAt: publishedAt
                ))
                delta += 1
            }
        }

        for article in storedArticles where !retainedIDs.contains(article.articleID) || storedByID[article.articleID] !== article {
            modelContext.delete(article)
            delta -= 1
        }
        return delta
    }

    // MARK: - Feed Management

    /// `save: false` leaves the save to the caller, so bulk imports save once instead of once per feed.
    func addFeed(url: URL, save: Bool = true) async throws {
        let descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.url == url })
        guard try modelContext.fetch(descriptor).isEmpty else { return }

        let result = try await FeedService.fetch(url: url)
        try Task.checkCancellation()
        guard try modelContext.fetch(descriptor).isEmpty else { return }

        let feed = Feed(
            title: result.metadata.title ?? url.host ?? "Untitled Feed",
            url: url,
            thumbnailURL: result.metadata.thumbnailURL
        )
        modelContext.insert(feed)
        mergeArticles(result.items, into: feed)
        if save { try modelContext.save() }
    }

    func removeFeed(url: URL) {
        let descriptor = FetchDescriptor<Feed>(predicate: #Predicate { $0.url == url })
        guard let feeds = try? modelContext.fetch(descriptor) else { return }
        for feed in feeds {
            modelContext.delete(feed)
        }
    }

    // MARK: - OPML

    /// Adds feeds a few at a time so slow servers overlap instead of queueing.
    /// A feed that fails doesn't stop the others; the failed URLs are returned.
    @discardableResult
    func addFeeds(urls: [URL], maxConcurrent: Int = 8) async -> [URL] {
        var seen = Set<URL>()
        var pending = Array(urls.filter { seen.insert($0).inserted }.reversed())
        var failed: [URL] = []

        await withTaskGroup(of: URL?.self) { group in
            func startNext() {
                guard let url = pending.popLast() else { return }
                group.addTask {
                    do {
                        try await self.addFeed(url: url, save: false)
                        return nil
                    } catch {
                        return url
                    }
                }
            }

            for _ in 0..<maxConcurrent { startNext() }
            for await failedURL in group {
                if let failedURL { failed.append(failedURL) }
                if !Task.isCancelled { startNext() }
            }
        }
        try? modelContext.save()
        return failed
    }

    func importOPML(data: Data) async throws {
        let urls = OPMLParser.parse(data: data)
        let failed = await addFeeds(urls: urls)
        if !failed.isEmpty {
            throw OPMLImportError(failedCount: failed.count, totalCount: urls.count)
        }
    }
}

struct OPMLImportError: LocalizedError {
    let failedCount: Int
    let totalCount: Int

    var errorDescription: String? {
        "Couldn't add \(failedCount) of \(totalCount) feeds. The rest were imported."
    }
}
