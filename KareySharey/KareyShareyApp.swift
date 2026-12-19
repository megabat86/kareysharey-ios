import SwiftUI

@main
@MainActor
struct KareyShareyApp: App {
    init() { DoseReminders.shared.install() }
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system
    @StateObject private var session = Session()

    var body: some Scene {
        WindowGroup {
            Group {
                if !session.signedIn {
                    SignInView()
                } else if session.locked {
                    LockView()
                } else {
                    RootView().id(session.screenID)
                }
            }
            .environmentObject(session)
            .tint(Theme.blue)
            .preferredColorScheme(appearance.scheme)
        }
    }
}
