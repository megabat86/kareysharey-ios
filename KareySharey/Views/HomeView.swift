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

                    Card {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Theme.yellow)
                                .frame(width: 56, height: 56)
                                .overlay(Image(systemName: "pawprint.fill").foregroundStyle(Theme.ink))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Karen Francis")
                                    .font(.title3.weight(.heavy))
                                    .foregroundStyle(Theme.ink)
                                Text("Hungarian Vizsla · 7 yr 6 mo")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.sub)
                            }
                        }
                    }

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
