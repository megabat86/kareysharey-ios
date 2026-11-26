import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var doses: DoseStore

    private var nextDose: Med? {
        doses.meds.min { $0.nextDue < $1.nextDue }
    }

    var body: some View {
        Screen("Home") {
            ScrollView {
                VStack(spacing: 10) {
                    SampleBanner()

                    ProfileHero()

                    HStack(spacing: 10) {
                        Tile(label: "Current meds", value: "\(doses.meds.count)", note: nextDoseNote)
                        Tile(label: "Calories per day", value: "1050", note: "1 meal a day")
                    }
                    HStack(spacing: 10) {
                        Tile(label: "Open claims", value: "2", note: "awaiting the insurer")
                        Tile(label: "Next vaccine", value: "Bordetella", note: "overdue")
                    }
                }
                .padding(16)
            }
        }
    }

    private var nextDoseNote: String {
        guard let med = nextDose else { return "nothing due" }
        return "\(med.name) " + Clock.dueText(med.nextDue, now: Date())
    }
}

struct Tile: View {
    let label: String
    let value: String
    let note: String

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 3) {
                Text(label.uppercased())
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(Theme.sub)
                Text(value)
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Theme.sub)
                    .lineLimit(2)
            }
        }
    }
}

/// The big profile block at the top of Home: who this is, at a glance.
struct ProfileHero: View {
    var body: some View {
        VStack(spacing: 14) {
            Circle()
                .fill(Theme.card)
                .frame(width: 132, height: 132)
                .overlay(
                    Image(systemName: "pawprint.fill")
                        .font(.system(size: 54))
                        .foregroundStyle(Theme.yellow)
                )
                .overlay(Circle().stroke(Theme.card, lineWidth: 5))
                .shadow(color: Theme.ink.opacity(0.12), radius: 10, y: 4)
                .accessibilityLabel("Karen's photo")

            VStack(spacing: 4) {
                Text("Karen Francis")
                    .font(.largeTitle.weight(.heavy))
                    .foregroundStyle(Theme.ink)
                Text("also answers to Peter")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.sub)
            }

            HStack(spacing: 8) {
                HeroChip(text: "Hungarian Vizsla")
                HeroChip(text: "Golden Rust")
                HeroChip(text: "Female")
            }

            HStack(spacing: 0) {
                HeroFact(label: "Age", value: "7 yr 6 mo")
                Divider().frame(height: 34)
                HeroFact(label: "Weight", value: "52.7 lb")
                Divider().frame(height: 34)
                HeroFact(label: "Condition", value: "4/9 ideal")
            }
            .padding(.vertical, 10)
            .background(Theme.card.opacity(0.85))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(.vertical, 26)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(
                colors: [Theme.yellow.opacity(0.55), Theme.yellow.opacity(0.18)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.yellow.opacity(0.6), lineWidth: 1)
        )
    }
}

struct HeroChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote.weight(.bold))
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 5)
            .padding(.horizontal, 10)
            .background(Theme.card)
            .clipShape(Capsule())
    }
}

struct HeroFact: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 2) {
            Text(label.uppercased())
                .font(.caption2.weight(.heavy))
                .foregroundStyle(Theme.sub)
            Text(value)
                .font(.subheadline.weight(.heavy))
                .foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity)
    }
}
