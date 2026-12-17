import SwiftUI

struct HomeView: View {
    let showUpcoming: () -> Void
    @EnvironmentObject private var store: DoseStore

    var body: some View {
        Screen("Home") {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let current = store.snapshot {
                        Label(current.pet.name, systemImage: "pawprint.fill")
                            .font(.system(.title, design: .rounded, weight: .bold))
                        if store.stale {
                            Label("Saved schedule · Open Upcoming to refresh", systemImage: "icloud.slash")
                        }
                        Button(action: showUpcoming) {
                            Card {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Text("Upcoming").font(.headline)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                    }
                                    Text("Active medications · \(current.medications.filter { !$0.isPaused }.count)")
                                    if !store.failed.isEmpty {
                                        Label("Check unconfirmed entries", systemImage: "exclamationmark.circle")
                                    } else if !store.pending.isEmpty {
                                        Label("Waiting to sync · \(store.pending.count)", systemImage: "icloud.and.arrow.up")
                                    }
                                    if let next = current.medications.filter({
                                        !$0.isPaused && !$0.asNeeded && $0.nextDue != nil && store.pending[$0.id] == nil
                                    }).min(by: { ($0.nextDue ?? .distantFuture) < ($1.nextDue ?? .distantFuture) }),
                                       let date = next.nextDue {
                                        Text(next.name).font(.title2.bold())
                                        Text(date.formatted(date: .abbreviated, time: .shortened))
                                    }
                                }
                            }
                        }.buttonStyle(.plain)
                        Text("Recently logged").font(.headline)
                        ForEach(current.doses.prefix(5)) { dose in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(dose.name).font(.body.weight(.semibold))
                                if let detail = dose.details, !detail.summary.isEmpty {
                                    Text(detail.summary).font(.subheadline)
                                }
                                Text(dose.givenAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.subheadline).foregroundStyle(Theme.sub)
                            }
                        }
                        if current.doses.isEmpty { Text("No recent doses on record.") }
                    } else {
                        Button("Open Upcoming", action: showUpcoming)
                    }
                }
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }.refreshable { await store.refresh() }
        }
    }
}
