import SwiftUI

/// One pet, one time, and an explicit list of administrations.
@MainActor
struct GroupDoseReview: View {
    let batch: DoseBatch
    private let timelines: [String: DoseTimeline]
    @EnvironmentObject private var store: DoseStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar
    @State private var selected: Set<String>
    @State private var extrasOpen: Bool
    @State private var time = DoseTime()
    @State private var reviewTime: Date?
    @State private var message: String?
    @State private var saving = false
    @State private var drafts: [String: DoseDraft]

    init(batch: DoseBatch) {
        self.batch = batch
        _selected = State(initialValue: batch.suggested)
        _extrasOpen = State(initialValue: batch.suggested.isEmpty)
        let grouped = Dictionary(grouping: batch.snapshot.doses, by: \.medicationID)
        let histories = Dictionary(uniqueKeysWithValues: batch.available.map {
            ($0.id, DoseTimeline($0, doses: grouped[$0.id] ?? []))
        })
        timelines = histories
        _drafts = State(initialValue: histories.mapValues(\.prefill))
    }

    private var picked: [Medication] { batch.available.filter { selected.contains($0.id) } }
    private var invalid: Medication? { picked.first { drafts[$0.id]?.details == nil } }
    private var changed: Bool {
        batch.changes(in: store.snapshot, selected: selected, pending: Set(store.pending.keys))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(batch.snapshot.pet.name, systemImage: "pawprint.fill").font(.headline)
                    if let reviewTime {
                        Label(stamp(reviewTime), systemImage: "clock")
                    } else {
                        DoseTimePicker(time: $time)
                    }
                    if store.stale {
                        caution("This saved schedule may be out of date. Entries will wait here until they can sync.")
                    }
                    if changed {
                        caution("A selected dose or its history changed. Close this list and review Upcoming again.")
                    }
                }
                if let reviewTime {
                    Section {
                        ForEach(picked) { med in
                            VStack(alignment: .leading, spacing: 6) {
                                details(med, at: reviewTime)
                                if let draft = drafts[med.id] {
                                    Text("Given · \(draft.summary)")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(DoseTheme.ink)
                                }
                            }
                        }
                    } header: {
                        Text("Confirm \(countLabel)")
                    } footer: {
                        Text("Only confirm doses already given. All checked entries will use the same time.")
                    }
                } else {
                    choices
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(DoseTheme.canvas)
            .navigationTitle(reviewTime == nil ? "Choose doses" : "Review doses")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(reviewTime == nil ? "Cancel" : "Back") {
                        if reviewTime != nil { reviewTime = nil; message = nil }
                        else { dismiss() }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { action }
        }
        .tint(DoseTheme.teal)
    }

    @ViewBuilder private var choices: some View {
        let suggested = batch.available.filter { batch.suggested.contains($0.id) }
        let extras = batch.available.filter { !batch.suggested.contains($0.id) }
        if !suggested.isEmpty {
            Section {
                ForEach(suggested) { med in choice(med) }
            } header: {
                HStack {
                    Text("Grouped doses")
                    Spacer()
                    Button(batch.suggested.isSubset(of: selected) ? "Clear group" : "Select group") {
                        if batch.suggested.isSubset(of: selected) { selected.subtract(batch.suggested) }
                        else { selected.formUnion(batch.suggested) }
                    }
                    .textCase(nil)
                    .frame(minHeight: 44)
                }
            }
        }
        if !extras.isEmpty {
            Section {
                if suggested.isEmpty {
                    ForEach(extras) { med in choice(med) }
                } else {
                    DisclosureGroup(isExpanded: $extrasOpen) {
                        ForEach(extras) { med in choice(med) }
                    } label: {
                        let count = selected.subtracting(batch.suggested).count
                        Label(count == 0 ? "Add another" : "Other doses · \(count) selected",
                              systemImage: "plus.circle")
                            .font(.headline).frame(minHeight: 44)
                    }
                }
            } footer: {
                Text("Unchecked medications keep their reminders.")
            }
        }
    }

    private func choice(_ med: Medication) -> some View {
        let checked = selected.contains(med.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if checked { selected.remove(med.id) } else { selected.insert(med.id) }
                message = nil
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(checked ? DoseTheme.teal : DoseTheme.muted)
                        .accessibilityHidden(true)
                    details(med, at: time.date(at: Date()))
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(checked ? "Selected" : "Not selected")
            .accessibilityIdentifier("group.med.\(med.id)")
            if checked {
                let draft = Binding<DoseDraft>(
                    get: { drafts[med.id] ?? DoseDraft(nil) },
                    set: { drafts[med.id] = $0; message = nil }
                )
                DisclosureGroup {
                    DoseFields(draft: draft, usual: false, amounts: timelines[med.id]?.amounts ?? [])
                } label: {
                    Label("Edit · \(draft.wrappedValue.summary)", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(DoseTheme.teal)
                        .frame(minHeight: 44)
                }
                .accessibilityHint("Change the amount or method for \(med.name) this time only")
            }
        }
    }

    private func stamp(_ date: Date) -> String {
        TimeLabel.stamp(date, now: Date(), calendar: calendar, today: true)
    }

    private func details(_ med: Medication, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(med.name).font(.headline).foregroundStyle(DoseTheme.ink)
            if !med.productLabel.isEmpty { Text(med.productLabel).font(.subheadline) }
            if med.isPaused {
                Text("Schedule off").font(.subheadline)
            } else if med.asNeeded {
                Text("As needed").font(.subheadline)
            } else if let due = med.nextDue {
                Text("Scheduled · \(stamp(due))").font(.subheadline)
            }
            if let last = med.lastDose { Text("Last logged · \(stamp(last))").font(.footnote) }
            if let reason = batch.caution(med, at: date) { caution(reason) }
        }
        .foregroundStyle(DoseTheme.muted)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func caution(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote.weight(.semibold)).foregroundStyle(DoseTheme.amber)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var countLabel: String { selected.count == 1 ? "1 dose" : "\(selected.count) doses" }

    private var action: some View {
        let disabled = selected.isEmpty || saving || changed || invalid != nil
        return VStack(spacing: 6) {
            if let invalid { caution("Check the dose details for \(invalid.name).") }
            if let message { caution(message) }
            Button {
                guard !saving, !changed, !selected.isEmpty, invalid == nil else { return }
                if let reviewTime {
                    let given = drafts.filter { selected.contains($0.key) }.compactMapValues { $0.details }
                    guard given.count == selected.count else { message = "Check the selected doses."; return }
                    saving = true
                    if let error = store.recordGroup(picked, at: reviewTime, details: given) {
                        saving = false
                        message = error
                    } else { dismiss() }
                } else {
                    message = nil
                    reviewTime = time.date(at: Date())
                }
            } label: {
                Text(reviewTime == nil ? "Review \(countLabel)" : "Log \(countLabel)")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(DoseTheme.navy)
                    .background(DoseTheme.butter, in: RoundedRectangle(cornerRadius: 15))
            }
            .buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.5 : 1)
            .accessibilityIdentifier(reviewTime == nil ? "group.review" : "group.log")
        }
        .padding(.horizontal, 16).padding(.vertical, 10).background(.regularMaterial)
    }
}
