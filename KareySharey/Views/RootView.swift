import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Home", systemImage: "house") }
            UpcomingView()
                .tabItem { Label("Upcoming", systemImage: "clock") }
            RecordsView()
                .tabItem { Label("Records", systemImage: "folder") }
            FactoryView()
                .tabItem { Label("Factory", systemImage: "photo.on.rectangle") }
            CalculatorsView()
                .tabItem { Label("Calculators", systemImage: "plus.forwardslash.minus") }
        }
    }
}

/// Wraps a tab's content with the shared top bar: the pet, the ER cross and the account.
struct Screen<Content: View>: View {
    let title: String
    let content: Content
    @State private var showER = false
    @State private var showAccount = false

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            content
                .background(Theme.ground)
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Text("Karen")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Theme.ink)
                            .padding(.vertical, 5)
                            .padding(.horizontal, 12)
                            .background(Theme.card)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            showER = true
                        } label: {
                            Image(systemName: "cross.case.fill")
                                .foregroundStyle(Theme.alert)
                        }
                        .accessibilityLabel("ER card")
                        Button {
                            showAccount = true
                        } label: {
                            Image(systemName: "person.crop.circle")
                        }
                        .accessibilityLabel("Account")
                    }
                }
                .sheet(isPresented: $showER) {
                    PlaceholderSheet(
                        title: "ER card",
                        message: "Karen's emergency card will open here: contacts, current medications, vaccine status and the signed consent."
                    )
                }
                .sheet(isPresented: $showAccount) {
                    PlaceholderSheet(
                        title: "Account",
                        message: "Sign-in, sharing, text size and help will live here."
                    )
                }
        }
    }
}

struct PlaceholderSheet: View {
    let title: String
    let message: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(message)
                    .foregroundStyle(Theme.sub)
                SampleBanner()
                Spacer()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.ground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
