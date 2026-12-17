import SwiftUI
import UIKit

extension Medication {
    /// Strength describes the product. The recorded quantity may be a fraction
    /// of a unit. Keep those facts separate and never calculate a new amount.
    var productDetails: String {
        var parts: [String] = []
        if !presentation.isEmpty { parts.append(presentation) }
        if !strength.isEmpty { parts.append("Strength \(strength)") }
        if let perDose {
            let quantity = perDose.formatted(.number.precision(.significantDigits(1...15)))
            parts.append("\(quantity) per dose")
        }
        return parts.joined(separator: " · ")
    }
}

enum DoseTheme {
    static let canvas = adaptive(0xE9F1F8, 0x101C29)
    static let paper = adaptive(0xFFFFFF, 0x1D3044)
    static let ink = adaptive(0x20354A, 0xF4F8FC)
    static let muted = adaptive(0x506984, 0xBACDDF)
    static let teal = adaptive(0x006B66, 0x85E1CD)
    static let amber = adaptive(0x895000, 0xFFCB72)
    static let rule = adaptive(0xD3E1EE, 0x324B63)
    static let butter = Color(red: 242/255, green: 194/255, blue: 48/255)
    static let navy = Color(red: 32/255, green: 53/255, blue: 74/255)

    private static func adaptive(_ day: Int, _ night: Int) -> Color {
        Color(uiColor: UIColor { appearance in
            let rgb = appearance.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

enum TimeLabel {
    /// Include the day whenever a clock alone could point to the wrong dose.
    static func stamp(_ date: Date, now: Date, calendar: Calendar, today: Bool = false) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) {
            return today ? "Today at \(time)" : time
        }
        let start = calendar.startOfDay(for: now)
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: start),
           calendar.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow at \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: start),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday at \(time)" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

struct NativeUpcomingView: View {
    let snapshot: UpcomingSnapshot
    private let pendingIDs: Set<String>
    private let pendingTimes: [String: Date]
    private let failed: Set<String>
    private let snoozed: [String: Date]
    private let isStale: Bool
    private let onSelect: (Medication) -> Void
    private let onRefresh: () async -> Void

    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showingHistory = false
    @State private var batch: DoseBatch?

    init(snapshot: UpcomingSnapshot, pending: [String: Date] = [:], failed: Set<String> = [],
         snoozed: [String: Date] = [:], isStale: Bool = false,
         onSelect: @escaping (Medication) -> Void, onRefresh: @escaping () async -> Void) {
        self.snapshot = snapshot
        self.pendingIDs = Set(pending.keys)
        self.pendingTimes = pending
        self.failed = failed
        self.snoozed = snoozed
        self.isStale = isStale
        self.onSelect = onSelect
        self.onRefresh = onRefresh
    }

    init(snapshot: UpcomingSnapshot, pendingIDs: Set<String>, snoozedUntil: [String: Date],
         onSelect: @escaping (Medication) -> Void, onRefresh: @escaping () async -> Void) {
        self.snapshot = snapshot
        self.pendingIDs = pendingIDs
        self.pendingTimes = [:]
        self.failed = []
        self.snoozed = snoozedUntil
        self.isStale = false
        self.onSelect = onSelect
        self.onRefresh = onRefresh
    }

    var body: some View {
        TimelineView(.everyMinute) { clock in
            page(at: clock.date)
        }
        .sheet(isPresented: $showingHistory) {
            DoseHistory(snapshot: snapshot)
        }
        .sheet(item: $batch) { draft in
            GroupDoseReview(batch: draft)
        }
    }

    private func page(at now: Date) -> some View {
        let agenda = UpcomingAgenda(snapshot: snapshot, now: now, calendar: calendar,
                                    pending: pendingIDs, failed: failed)
        let draft = DoseBatch(snapshot: snapshot, now: now, calendar: calendar, pending: pendingIDs,
                              failed: failed, snoozed: snoozed, stale: isStale)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heading(now)
                if isStale {
                    Label("Saved schedule from \(TimeLabel.stamp(snapshot.fetchedAt, now: now, calendar: calendar, today: true)). Pull down to refresh.",
                          systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(DoseTheme.amber)
                }
                if draft.available.count > 1 {
                    groupButton(draft)
                }
                if agenda.groups.isEmpty {
                    ContentUnavailableView("No active medications", systemImage: "pills",
                                           description: Text("Medications tracked for \(snapshot.pet.name) will appear here."))
                }
                ForEach(agenda.groups) { group in
                    medicationGroup(group, agenda: agenda, now: now)
                }
                if !agenda.appointments.isEmpty {
                    visits(agenda.appointments, now: now)
                }
                if !isStale {
                    Text("Updated \(TimeLabel.stamp(snapshot.fetchedAt, now: now, calendar: calendar, today: true)) · Times on this device")
                        .font(.footnote).foregroundStyle(DoseTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .background(DoseTheme.canvas.ignoresSafeArea())
        .foregroundStyle(DoseTheme.ink)
        .refreshable { await onRefresh() }
    }

    private func groupButton(_ draft: DoseBatch) -> some View {
        let n = draft.suggested.count
        return Button {
            batch = draft
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "checklist")
                VStack(alignment: .leading, spacing: 3) {
                    Text(n > 1 ? "Log all \(n) doses" : "Log multiple doses")
                        .font(.headline)
                    Text("Choose which to include or add another")
                        .font(.footnote)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.bold())
            }
            .foregroundStyle(DoseTheme.navy)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(DoseTheme.butter, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Review the selection and time before saving")
        .accessibilityIdentifier("upcoming.group")
    }

    private func heading(_ date: Date) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .foregroundStyle(DoseTheme.teal).font(.subheadline.weight(.semibold))
                Text("Upcoming")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                showingHistory = true
            } label: {
                Label("History", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 13)
                    .frame(minHeight: 44)
                    .foregroundStyle(DoseTheme.teal)
                    .background(DoseTheme.paper, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dose history for \(snapshot.pet.name)")
            .accessibilityIdentifier("upcoming.history")
        }
    }

    private func medicationGroup(_ group: UpcomingAgenda.Group, agenda: UpcomingAgenda, now: Date) -> some View {
        let isNext = group.kind == .next
        return VStack(alignment: .leading, spacing: 8) {
            if group.kind == .later, let date = group.medications.first?.nextDue {
                Label("Later · " + TimeLabel.stamp(date, now: now, calendar: calendar), systemImage: "clock")
                    .font(.headline).padding(.leading, 4).accessibilityAddTraits(.isHeader)
            } else if !isNext {
                sectionTitle(group.kind)
            }
            VStack(alignment: .leading, spacing: 0) {
                if isNext, let date = group.medications.first?.nextDue {
                    nextHeader(date: date, now: now, count: group.medications.count)
                }
                ForEach(group.medications) { med in
                    if med.id != group.medications.first?.id {
                        Rectangle().fill(DoseTheme.rule).frame(height: 1).padding(.leading, 16)
                    }
                    medRow(med, kind: group.kind, last: agenda.mostRecent[med.id], now: now)
                }
            }
            .background(DoseTheme.paper)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(isNext ? DoseTheme.butter : DoseTheme.rule, lineWidth: isNext ? 2 : 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private func sectionTitle(_ kind: UpcomingAgenda.Kind) -> some View {
        let title: String
        let symbol: String
        let tint: Color
        switch kind {
        case .failed: (title, symbol, tint) = ("Check these entries", "exclamationmark.circle", DoseTheme.amber)
        case .inconsistent: (title, symbol, tint) = ("Check schedule", "arrow.clockwise", DoseTheme.amber)
        case .pending: (title, symbol, tint) = ("Waiting to sync", "icloud.and.arrow.up", DoseTheme.teal)
        case .overdue: (title, symbol, tint) = ("Past due", "clock.badge.exclamationmark", DoseTheme.amber)
        case .next, .later: (title, symbol, tint) = ("Later", "clock", DoseTheme.ink)
        case .unknown: (title, symbol, tint) = ("Schedule unavailable", "calendar.badge.questionmark", DoseTheme.muted)
        case .asNeeded: (title, symbol, tint) = ("As needed", "pills", DoseTheme.ink)
        }
        return Label(title, systemImage: symbol)
            .font(.system(.headline, design: .rounded, weight: .bold))
            .foregroundStyle(tint).padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func nextHeader(date: Date, now: Date, count: Int) -> some View {
        let dueNow = calendar.isDate(date, equalTo: now, toGranularity: .minute)
        let title = dueNow ? "Due now" : (date < now ? "Past due" : "Up next")
        let label = Label(count > 1 ? "\(count) doses" : title, systemImage: "clock.fill")
            .font(.headline)
        let first = TimeLabel.stamp(date, now: now, calendar: calendar, today: true)
        let time = Text(count > 1 ? "First · \(first)" : first)
            .font(.system(.headline, design: .rounded, weight: .bold)).monospacedDigit()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                label.fixedSize()
                Spacer(minLength: 0)
                time.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) { label; time }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12).padding(.horizontal, 16)
        .foregroundStyle(DoseTheme.navy)
        .background(DoseTheme.butter)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func medRow(_ med: Medication, kind: UpcomingAgenda.Kind, last: Date?, now: Date) -> some View {
        let format: (Date) -> String = { date in
            TimeLabel.stamp(date, now: now, calendar: calendar)
        }
        let description = med.productDetails
        let due = (kind == .next || kind == .later || kind == .overdue) ? med.nextDue : nil
        let snooze = snoozed[med.id]
        return Button {
            onSelect(med)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    if kind == .failed {
                        Text("Entry unconfirmed").foregroundStyle(DoseTheme.amber)
                            .font(.subheadline.weight(.semibold))
                    } else if kind == .pending, let date = pendingTimes[med.id] {
                        Text("Saved here at \(format(date))").foregroundStyle(DoseTheme.teal)
                            .font(.subheadline.weight(.semibold))
                    } else if kind == .inconsistent {
                        Text("A newer dose was logged. Refresh to check the next time.")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(DoseTheme.amber)
                    }
                    let isPast = due.map { $0 < now && !calendar.isDate($0, equalTo: now, toGranularity: .minute) } ?? false
                    medicationLine(med.name, date: due, overdue: isPast, now: now)
                    if isPast {
                        Text("Past due").font(.footnote.bold()).foregroundStyle(DoseTheme.amber)
                    }
                    if !description.isEmpty {
                        Text(description).font(.subheadline).foregroundStyle(DoseTheme.muted)
                    }
                    Text(last.map { "Last logged · " + format($0) } ?? "No dose on record")
                        .font(.footnote).monospacedDigit().foregroundStyle(DoseTheme.muted)
                    if let snooze, snooze > now, kind != .pending, kind != .failed {
                        Label("Reminder · \(format(snooze))", systemImage: "bell.badge")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(DoseTheme.teal)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold)).foregroundStyle(DoseTheme.muted)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 14).padding(.horizontal, 16)
            .frame(minHeight: 60).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Open medication details")
        .accessibilityIdentifier("upcoming.medication.\(med.id)")
    }

    private func medicationLine(_ name: String, date: Date?, overdue: Bool, now: Date) -> some View {
        let title = Text(name).font(.system(.title3, design: .rounded, weight: .bold))
        return Group {
            if let date {
                let time = Text(TimeLabel.stamp(date, now: now, calendar: calendar))
                    .font(.headline).monospacedDigit()
                    .foregroundStyle(overdue ? DoseTheme.amber : DoseTheme.teal)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        title.fixedSize()
                        Spacer(minLength: 0)
                        time.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 4) { title; time }
                }
            } else {
                title
            }
        }
    }

    private func visits(_ appointments: [Appointment], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Appointments", systemImage: "calendar").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(appointments) { visit in
                VStack(alignment: .leading, spacing: 4) {
                    Text(visit.title).font(.headline)
                    Text(TimeLabel.stamp(visit.date, now: now, calendar: calendar, today: true)).foregroundStyle(DoseTheme.teal)
                    if let place = visit.location, !place.isEmpty { Text(place).foregroundStyle(DoseTheme.muted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                .background(DoseTheme.paper, in: RoundedRectangle(cornerRadius: 18))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct DoseHistory: View {
    let snapshot: UpcomingSnapshot
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(snapshot.doses.sorted { $0.givenAt > $1.givenAt }) { dose in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(dose.name).font(.headline)
                            Text(TimeLabel.stamp(dose.givenAt, now: Date(), calendar: calendar, today: true))
                                .font(.subheadline).monospacedDigit().foregroundStyle(DoseTheme.teal)
                        }
                        .accessibilityElement(children: .combine)
                        .listRowBackground(DoseTheme.paper)
                    }
                } header: {
                    if !snapshot.doses.isEmpty { Text("Recent doses for \(snapshot.pet.name)") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DoseTheme.canvas)
            .overlay {
                if snapshot.doses.isEmpty {
                    ContentUnavailableView("No recent doses", systemImage: "clock.arrow.circlepath",
                                           description: Text("Synced entries for \(snapshot.pet.name) will appear here."))
                }
            }
            .navigationTitle("Dose history")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
