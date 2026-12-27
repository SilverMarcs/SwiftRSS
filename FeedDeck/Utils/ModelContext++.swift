//
//  ModelContext++.swift
//  FeedDeck
//

import SwiftData

extension ModelContext {
    /// Saves a user edit (read, star) right away instead of waiting for autosave.
    /// While the context holds unsaved changes, SwiftData merges them into every
    /// refetched @Query and re-sorts the whole result in memory; the edit itself
    /// triggers that refetch, which takes ~2.6 s for the 30k-article All list.
    /// Once saved, SQLite sorts and the refetch takes ~0.4 s.
    func saveUserEdit() {
        try? save()
    }
}
