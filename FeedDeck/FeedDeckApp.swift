import SwiftUI
import SwiftData

@main
struct FeedDeckApp: App {
    let container: ModelContainer
    @State var store: FeedStore

    init() {
        TipStore.start()
        let container = try! ModelContainer(
            for: Feed.self, Article.self,
            configurations: ModelConfiguration(cloudKitDatabase: .automatic)
        )
        self.container = container
        self._store = State(initialValue: FeedStore(modelContext: container.mainContext))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .modelContainer(container)
        }

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(store)
                .modelContainer(container)
        }
        #endif
    }
}
