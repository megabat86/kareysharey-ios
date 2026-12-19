import SwiftUI
import UIKit

enum AppAppearance: String, CaseIterable {
    case system, light, dark
    static let key = "appearance.preference"

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Resolve colors against the presenting view, including sheets and live changes.
enum Theme {
    static let ground = adaptive(0xF1F6FB, 0x101C29)
    static let card = adaptive(0xFFFFFF, 0x1D3044)
    static let ink = adaptive(0x14304F, 0xF4F8FC)
    static let sub = adaptive(0x3F5672, 0xBACDDF)
    static let blue = adaptive(0x2563C9, 0x9ACBFF)
    static let yellow = Color(red: 0.965, green: 0.769, blue: 0.271)
    static let onYellow = Color(red: 0.078, green: 0.188, blue: 0.310)
    static let highlight = adaptive(0xFFF0C2, 0x514226)
    static let line = adaptive(0xD5E2F1, 0x3B5167)
    static let alert = adaptive(0xB02D25, 0xFFACA4)
    static let alertGround = adaptive(0xFDE8E6, 0x49282D)
    static let destructiveFill = adaptive(0xAC3027, 0xAD352F)

    static func adaptive(_ day: Int, _ night: Int) -> Color {
        Color(uiColor: UIColor { appearance in
            let rgb = appearance.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

/// Rounded surface shared by the account and record screens.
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

