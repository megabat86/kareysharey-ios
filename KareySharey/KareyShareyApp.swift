import SwiftUI

@main
struct KareyShareyApp: App {
    @StateObject private var doses = DoseStore()
    @StateObject private var session = Session()

    var body: some Scene {
        WindowGroup {
            Group {
                if !session.signedIn {
                    SignInView()
                } else if session.locked {
                    LockView()
                } else {
                    RootView()
                }
            }
            .environmentObject(doses)
            .environmentObject(session)
            .tint(Theme.blue)
            .preferredColorScheme(.light)
        }
    }
}
