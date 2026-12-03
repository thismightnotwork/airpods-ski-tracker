import SwiftUI
import SwiftData

@main
struct AirPodsSkiTrackerApp: App {
    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Run.self,
            Turn.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            // Never crash the app on store failure — fall back to an in-memory
            // store so the user can still record a session.
            return try! ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
        .modelContainer(sharedModelContainer)
    }
}
