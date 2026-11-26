import SwiftUI

struct UpcomingView: View {
    @EnvironmentObject private var doses: DoseStore

    var body: some View {
        Screen("Upcoming") {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                List {
                    Section {
                        ForEach(doses.displayMeds) { med in
                            DoseRow(med: med, now: context.date) {
                                doses.give(med.id)
                            }
                            .listRowBackground(Theme.card)
                        }
                        .onMove { source, destination in
                            doses.move(from: source, to: destination)
                        }
                    } header: {
                        HStack {
                            Text("Karen")
                                .font(.headline)
                                .foregroundStyle(Theme.ink)
                            Text(orderLabel)
                                .font(.caption)
                                .foregroundStyle(Theme.sub)
                            Spacer()
                            Button {
                                doses.toggleSort()
                            } label: {
                                Image(systemName: sortIcon)
                                    .font(.body.weight(.semibold))
                            }
                            .accessibilityLabel("Change sort order")
                        }
                        .textCase(nil)
                    } footer: {
                        Text("Sample data. Hold and drag a row to set your own order; the arrow puts it back to time remaining.")
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var sortIcon: String {
        if doses.customOrder { return "arrow.up.arrow.down" }
        return doses.ascending ? "arrow.up" : "arrow.down"
    }

    private var orderLabel: String {
        if doses.customOrder { return "your order" }
        return doses.ascending ? "soonest first" : "latest first"
    }
}

struct DoseRow: View {
    let med: Med
    let now: Date
    let onGive: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(Theme.sub)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(med.name)
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                Text(med.strength)
                    .font(.subheadline)
                    .foregroundStyle(Theme.sub)
                Text(Clock.dueText(med.nextDue, now: now))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(med.nextDue < now ? Theme.alert : Theme.blue)
            }
            Spacer()
            Text(Clock.sinceText(med.lastGiven, now: now))
                .font(.body.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
            Button(action: onGive) {
                Image(systemName: "plus")
                    .font(.body.weight(.bold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 40, height: 40)
                    .background(Theme.yellow)
                    .clipShape(Circle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Log a dose of \(med.name)")
        }
        .padding(.vertical, 4)
    }
}
