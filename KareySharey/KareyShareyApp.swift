import SwiftUI

@main
@MainActor
struct KareyShareyApp: App {
    init() { DoseReminders.shared.install() }
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system
    @State private var widgetReview: CareRoute?
    @StateObject private var session = Session()

    var body: some Scene {
        WindowGroup {
            Group {
                if !session.signedIn {
                    SignInView()
                } else if session.locked {
                    LockView()
                } else {
                    RootView(widgetReview: $widgetReview).id(session.screenID)
                }
            }
            .onOpenURL { url in
                if let review = CareRoute(link: url) { widgetReview = review }
            }
            .onChange(of: session.signedIn, initial: true) { _, signedIn in
                if !signedIn {
                    widgetReview = nil
                    CarePublisher.clear()
                }
            }
            .environmentObject(session)
            .tint(Theme.blue)
            .preferredColorScheme(appearance.scheme)
        }
    }
}
