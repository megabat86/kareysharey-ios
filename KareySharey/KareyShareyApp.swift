import SwiftUI

@main
struct KareyShareyApp: App {
    @StateObject private var doses = DoseStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(doses)
                .tint(Theme.blue)
                .preferredColorScheme(.light)
        }
    }
}
