//
//  ArticleListView.swift
//  SwiftRSS
//
//  Created by Zabir Raihan on 06/09/2025.
//

import SwiftUI
import SwiftData
import Combine

struct ArticleListView: View {
    @Environment(FeedStore.self) private var store
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    /// Every article, newest first. All and Unread filter this in memory; because this view
    /// outlives filter switches, returning to them reuses the fetch instead of refetching.
    @Query(sort: \Article.publishedAt, order: .reverse) private var allArticles: [Article]

    let filter: ArticleFilter
    @Binding var selection: Article?

    @State private var searchText = ""
    @State private var showingUnreadOnly = false
    @State private var showingMarkAllReadAlert = false
    @State private var isRefreshableInFlight = false
    @State private var showAISummarySheet = false
    @State private var summaryModel = AISummaryModel()
    @State private var startOfToday = Calendar.current.startOfDay(for: .now)

    var body: some View {
        // Read here so this view re-renders when they change.
        let unreadOnly = showingUnreadOnly
        let query = searchText

        // Today, a feed and Starred are small slices that SQLite picks; All and Unread filter
        // `allArticles`, which is only fetched once one of them is shown. The list stays the
        // same view either way, so switching filters keeps its identity.
        let predicate = Self.predicate(for: filter, startOfToday: startOfToday)
        let inMemory = predicate == nil
            ? Self.refine(allArticles, requireFeed: true, unreadOnly: filter == .unread || unreadOnly, searchText: query)
            : nil

        QueriedArticles(predicate: predicate ?? Self.noArticles) { queried in
            listContent(inMemory ?? Self.refine(queried, requireFeed: false, unreadOnly: unreadOnly, searchText: query))
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshStartOfToday() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            refreshStartOfToday()
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification).receive(on: RunLoop.main)) { _ in
            refreshStartOfToday()
        }
        #elseif os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange).receive(on: RunLoop.main)) { _ in
            refreshStartOfToday()
        }
        #endif
        .overlay {
            if store.isRefreshing && !isRefreshableInFlight {
                ProgressView()
                    .controlSize(.large)
            }
        }
    }

    private func refreshStartOfToday() {
        let start = Calendar.current.startOfDay(for: .now)
        if start != startOfToday { startOfToday = start }
    }

    private static let noArticles = #Predicate<Article> { _ in false }

    /// SQLite filter for the filters that select a small slice; nil for All and Unread,
    /// which filter `allArticles` in memory. Orphaned articles (no feed) are excluded.
    static func predicate(for filter: ArticleFilter, startOfToday: Date) -> Predicate<Article>? {
        switch filter {
        case .all, .unread:
            return nil
        case .starred:
            return #Predicate { $0.feed != nil && $0.isStarred == true }
        case .feed(let feed):
            let url = feed.url
            return #Predicate { $0.feed != nil && $0.feed?.url == url }
        case .today:
            let start = startOfToday
            let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
            return #Predicate { $0.feed != nil && $0.publishedAt >= start && $0.publishedAt < end }
        }
    }

    /// The single in-memory pass per render: orphan, unread and search filtering.
    static func refine(_ source: [Article], requireFeed: Bool, unreadOnly: Bool, searchText: String) -> [Article] {
        guard requireFeed || unreadOnly || !searchText.isEmpty else { return source }
        return source.filter { article in
            if requireFeed && article.feed == nil { return false }
            if unreadOnly && article.isRead { return false }
            if !searchText.isEmpty && !article.title.localizedStandardContains(searchText) { return false }
            return true
        }
    }
}

/// Fetches the articles matching `predicate`, newest first, and hands them to `content`.
private struct QueriedArticles<Content: View>: View {
    @Query private var articles: [Article]
    let content: ([Article]) -> Content

    init(predicate: Predicate<Article>, @ViewBuilder content: @escaping ([Article]) -> Content) {
        _articles = Query(filter: predicate, sort: \.publishedAt, order: .reverse)
        self.content = content
    }

    var body: some View {
        content(articles)
    }
}

// The list itself. A method rather than a child view so SwiftUI never has to compare
// the 30k-element array as a view input.
extension ArticleListView {
    private func todaysArticleTitles(in articles: [Article]) -> [String] {
        let today = Self.todayInterval()
        return articles
            .filter { today.contains($0.publishedAt) }
            .map(\.title)
    }

    /// Half-open [start of today, start of tomorrow), evaluated at render time like before.
    private static func todayInterval() -> Range<Date> {
        let start = Calendar.current.startOfDay(for: .now)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        return start..<end
    }

    @ViewBuilder
    private func listContent(_ articles: [Article]) -> some View {
        let allRead = articles.allSatisfy(\.isRead)
        let today = Self.todayInterval()
        let hasTodaysArticles = articles.contains { today.contains($0.publishedAt) }

        List(selection: $selection) {
            ForEach(articles) { article in
                ArticleRow(article: article)
                    .tag(article)
            }
            .listRowSeparator(.hidden, edges: .top)
            .listRowSeparator(.visible, edges: .bottom)
        }
        .navigationTitle(filter.displayName)
        .toolbarTitleDisplayMode(.inline)
        .navigationSubtitle("\(articles.count) articles")
//        .safeAreaBar(edge: .top) {
//            HStack {
//                Image(systemName: "magnifyingglass")
//                    .foregroundStyle(.secondary)
//                TextField("Search Articles", text: $searchText)
//                    .textFieldStyle(.plain)
//                
//                if !searchText.isEmpty {
//                    Button(action: { searchText = "" }) {
//                        Image(systemName: "xmark.circle.fill")
//                            .foregroundStyle(.secondary)
//                    }
//                }
//            }
//            .padding(.vertical, 5)
//            .padding(.horizontal, 7)
//            .background(.fill.tertiary)
//            .cornerRadius(16)
//            .padding(.horizontal, 10)
//        }
        #if !os(macOS)
        .searchable(text: $searchText, prompt: "Search Articles")
        #endif
        .refreshable {
            isRefreshableInFlight = true
            defer { isRefreshableInFlight = false }
            // A single feed's list only needs that feed.
            if case .feed(let feed) = filter, let url = feed.url {
                await store.refresh(feedURLs: [url])
            } else {
                await store.refreshAll()
            }
        }
        .toolbar {
            ToolbarItem(placement: .platformBar) {
                Button {
                    if !articles.allSatisfy(\.isRead) {
                        showingMarkAllReadAlert = true
                    }
                } label: {
                    Label("Mark all as read", systemImage: "largecircle.fill.circle")
                }
                .disabled(allRead)
                .confirmationDialog("Mark All as Read", isPresented: $showingMarkAllReadAlert) {
                    Button("Cancel", role: .cancel) { }
                    Button("Mark All Read", role: .destructive) {
                        for article in articles where !article.isRead { article.isRead = true }
                        modelContext.saveUserEdit()
                    }
                } message: {
                    Text("Are you sure you want to mark all \(articles.count) articles as read?")
                }
            }

            if filter != .unread {
                ToolbarItem {
                    Button {
                        withAnimation {
                            showingUnreadOnly.toggle()
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                            .foregroundStyle(showingUnreadOnly ? .accent : .primary)
                    }
                }
            }

            #if os(macOS)
            ToolbarSpacer()
            #else
            ToolbarSpacer(.flexible, placement: .bottomBar)
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.flexible, placement: .bottomBar)
            #endif

            ToolbarItem(placement: .platformBar) {
                Button {
                    showAISummarySheet = true
                } label: {
                    Label("AI Summary", systemImage: "sparkles")
                }
                .disabled(!hasTodaysArticles)
            }
        }
        .sheet(isPresented: $showAISummarySheet) {
            let titles = todaysArticleTitles(in: articles)
            AISummaryView(
                instructions: "You summarize a list of news article headlines published today. For each important article, write a plain 1-2 sentence paragraph. Do not reference, quote, or repeat the article titles. Separate each summary with a blank line. Skip articles that are not important.",
                prompt: "Articles published today:\n\n" + titles.map { "- \($0)" }.joined(separator: "\n"),
                navigationTitle: "Summary of \(filter.displayName)",
                model: summaryModel
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}
