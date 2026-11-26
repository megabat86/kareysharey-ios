import SwiftUI

/// The app's palette: a faint cloud blue ground, warm yellow buttons.
enum Theme {
    static let ground = Color(red: 0.945, green: 0.965, blue: 0.984)
    static let card = Color.white
    static let ink = Color(red: 0.078, green: 0.188, blue: 0.310)
    static let sub = Color(red: 0.247, green: 0.337, blue: 0.447)
    static let blue = Color(red: 0.145, green: 0.388, blue: 0.788)
    static let yellow = Color(red: 0.965, green: 0.769, blue: 0.271)
    static let line = Color(red: 0.835, green: 0.886, blue: 0.945)
    static let alert = Color(red: 0.753, green: 0.224, blue: 0.169)
    static let alertGround = Color(red: 0.992, green: 0.910, blue: 0.902)
}

/// A white rounded card, the basic surface on every screen.
struct Card<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.line, lineWidth: 1)
            )
    }
}

/// Shown on every screen until the app talks to the real KareySharey account.
struct SampleBanner: View {
    var body: some View {
        Text("Sample data. This build is the shell; nothing here is saved yet.")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.yellow.opacity(0.35))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
