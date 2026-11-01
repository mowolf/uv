import SwiftUI

@main
struct UVIndexApp: App {
    @State private var store = ForecastStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
        }
    }
}
