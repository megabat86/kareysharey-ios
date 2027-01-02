import SwiftUI
import UIKit

extension Medication {
    /// Strength and a user-set default describe this medication. Neither says what was given.
    var productDetails: String {
        var parts: [String] = []
        if !productLabel.isEmpty { parts.append(productLabel) }
        if isPaused { parts.append("Schedule off") }
        else if asNeeded { parts.append("As needed") }
        else if let hours = intervalHours {
            let minutes = hours * 60
            if hours > 0, hours < 24 * 365, abs(minutes.rounded() - minutes) < 0.00001, minutes.rounded() > 0 {
                let n = Int(minutes.rounded())
                let frequency = [n >= 60 ? "\(n / 60) hr" : nil, n % 60 > 0 ? "\(n % 60) min" : nil]
                    .compactMap { $0 }.joined(separator: " ")
                parts.append("Every " + frequency)
            } else {
                parts.append("Every " + DoseDraft.display(hours) + " hr")
            }
        }
        if hasDefault, let usual, !usual.summary.isEmpty { parts.append("Usual " + usual.summary) }
        return parts.joined(separator: " · ")
    }
}

/// Never match an older dose's amount to a newer time from a tracker or another device.
private struct RecentAdministrations {
    private var latest: [String: Dose] = [:]
    init(_ doses: [Dose]) {
        for dose in doses {
            if let old = latest[dose.medicationID],
               old.givenAt > dose.givenAt || (old.givenAt == dose.givenAt && old.loggedAt >= dose.loggedAt) {
                continue
            }
            latest[dose.medicationID] = dose
        }
    }

    func details(for id: String, at date: Date) -> DoseDetails? {
        guard let dose = latest[id], dose.givenAt == date else { return nil }
        return dose.details
    }
}

enum AdministrationLabel {
    static func actual(_ details: DoseDetails?) -> String {
        guard let details, details.valid else { return "Amount not recorded" }
        if details.amount != nil { return details.summary }
        return ["Amount not recorded", details.route].compactMap { $0 }.joined(separator: " · ")
    }

    static func elapsed(_ interval: TimeInterval) -> String {
        let seconds = Int(max(0, interval))
        let days = seconds / 86400
        let hours = (days >= 2 ? seconds % 86400 : seconds) / 3600
        let clock = String(format: "%02d:%02d:%02d", hours, (seconds / 60) % 60, seconds % 60)
        return days >= 2 ? "\(days)d " + clock : clock
    }

    /// Durations use actual seconds, including when clocks cross midnight or change for DST.
    static func duration(_ interval: TimeInterval, spoken: Bool = false) -> String {
        let seconds = Int(max(0, interval))
        let values = [seconds / 86400, (seconds / 3600) % 24, (seconds / 60) % 60, seconds % 60]
        let units = spoken ? ["day", "hour", "minute", "second"] : ["d", "h", "m", "s"]
        var words = [String]()
        for (i, n) in values.enumerated() where n > 0 || (seconds == 0 && i == 3) {
            let unit = spoken ? " " + units[i] + (n == 1 ? "" : "s") : units[i]
            words.append(String(n) + unit)
        }
        return words.joined(separator: " ")
    }

    static func due(_ delta: TimeInterval, spoken: Bool = false) -> String {
        if abs(delta) < 1 { return "Due now" }
        let seconds = abs(delta)
        let minutes = seconds / 60
        let amount = seconds < 60 ? seconds : (delta > 0 ? ceil(minutes) : floor(minutes)) * 60
        return (delta > 0 ? "Due in " : "Overdue by ") + duration(amount, spoken: spoken)
    }
}

enum DoseTheme {
    static let canvas = Theme.adaptive(0xE9F1F8, 0x101C29)
    static let paper = Theme.adaptive(0xFFFFFF, 0x1D3044)
    static let ink = Theme.adaptive(0x20354A, 0xF4F8FC)
    static let muted = Theme.adaptive(0x506984, 0xBACDDF)
    static let teal = Theme.adaptive(0x006B66, 0x85E1CD)
    static let amber = Theme.adaptive(0x895000, 0xFFCB72)
    static let rule = Theme.adaptive(0xD3E1EE, 0x324B63)
    static let butter = Color(red: 242/255, green: 194/255, blue: 48/255)
    static let navy = Color(red: 32/255, green: 53/255, blue: 74/255)

    static let nextSurface = Theme.adaptive(0xDDF5E6, 0x153E30)
    static let green = Theme.adaptive(0x12613B, 0xA2EBC0)

    // Presentation only. Keep the schedule and reminder windows unchanged.
    static func timing(_ late: TimeInterval) -> (ink: Color, fill: Color) {
        if late > UpcomingAgenda.window { return (Theme.alert, Theme.alertGround) }
        if late >= 900 { return (amber, attentionSurface) }
        if late < -UpcomingAgenda.window { return (muted, canvas) }
        return (green, nextSurface)
    }
    static let attentionSurface = Theme.adaptive(0xFFF1D8, 0x483822)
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
    private let pendingEntries: [String: DoseDetails]
    private let recent: RecentAdministrations
    private let failed: Set<String>
    private let snoozed: [String: Date]
    private let isStale: Bool
    private let onSelect: (Medication) -> Void
    private let onRefresh: () async -> Void

    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var showingHistory = false
    @State private var showingPrescriptions = false
    @State private var prescriptionID: String?
    @State private var batch: DoseBatch?

    init(snapshot: UpcomingSnapshot, pending: [String: Date] = [:], entries: [DoseJournal.Entry] = [],
         failed: Set<String> = [],
         snoozed: [String: Date] = [:], isStale: Bool = false,
         onSelect: @escaping (Medication) -> Void, onRefresh: @escaping () async -> Void) {
        self.snapshot = snapshot
        self.pendingIDs = Set(pending.keys)
        self.pendingTimes = pending
        self.pendingEntries = entries.reduce(into: [String: DoseDetails]()) { values, entry in
            if pending[entry.med.id] == entry.givenAt { values[entry.med.id] = entry.details }
        }
        self.recent = RecentAdministrations(snapshot.doses)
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
        self.pendingEntries = [:]
        self.recent = RecentAdministrations(snapshot.doses)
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
        .fullScreenCover(isPresented: $showingHistory) {
            DoseHistoryReport(snapshot: snapshot)
        }
        .sheet(isPresented: $showingPrescriptions, onDismiss: { Task { await onRefresh() } }) {
            PrescriptionTracker(selectedID: prescriptionID)
        }
        .sheet(item: $batch) { draft in
            GroupDoseReview(batch: draft)
        }
    }

    private func page(at now: Date) -> some View {
        let prescriptions = snapshot.recentPrescriptions
        let agenda = UpcomingAgenda(snapshot: snapshot, now: now, calendar: calendar,
                                    pending: pendingIDs, failed: failed)
        let draft = DoseBatch(snapshot: snapshot, now: now, calendar: calendar, pending: pendingIDs,
                              failed: failed, snoozed: snoozed, stale: isStale)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                heading(now)
                if isStale {
                    Label("Saved schedule from \(TimeLabel.stamp(snapshot.fetchedAt, now: now, calendar: calendar, today: true)). Pull down to refresh.",
                          systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(DoseTheme.amber)
                }
                // Keep multi-select available even when every schedule is off or as needed.
                if draft.available.count > 1 && !agenda.groups.contains(where: { $0.kind == .next || $0.kind == .overdue }) {
                    groupButton(draft).clipShape(RoundedRectangle(cornerRadius: 14))
                }
                if agenda.groups.isEmpty && prescriptions.isEmpty {
                    ContentUnavailableView("No active medications", systemImage: "pills",
                                           description: Text("Medications tracked for \(snapshot.pet.name) will appear here."))
                }
                ForEach(agenda.groups) { group in
                    medicationGroup(group, agenda: agenda, draft: draft, now: now)
                }
                if !prescriptions.isEmpty {
                    prescriptionHistory(prescriptions, now: now)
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

    private func prescriptionHistory(_ rows: [Dose], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Recent medications", systemImage: "pills")
                .font(.headline).accessibilityAddTraits(.isHeader)
            Text("Given in the last 90 days · No active schedule shown")
                .font(.subheadline).foregroundStyle(DoseTheme.muted)
            VStack(spacing: 0) {
                ForEach(rows, id: \.medicationID) { dose in
                    if dose.id != rows.first?.id { Divider().padding(.leading, 16) }
                    Button { prescriptionID = dose.medicationID; showingPrescriptions = true } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(dose.name).font(.headline)
                                Text("Last given \(TimeLabel.stamp(dose.givenAt, now: now, calendar: calendar, today: true))")
                                    .font(.subheadline).foregroundStyle(DoseTheme.muted)
                                if let details = dose.details, details.valid, !details.summary.isEmpty {
                                    Text(details.summary).font(.subheadline).foregroundStyle(DoseTheme.muted)
                                }
                                Text("Edit inventory & refills").font(.footnote.weight(.semibold))
                                    .foregroundStyle(DoseTheme.teal)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(DoseTheme.muted)
                        }
                        .padding(16).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edit this prescription for \(snapshot.pet.name)")
                    .accessibilityIdentifier("upcoming.recentMedication")
                }
            }
            .background(DoseTheme.paper)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func groupButton(_ draft: DoseBatch) -> some View {
        Button {
            batch = draft
        } label: {
            HStack(spacing: 8) {
                Label(DoseCopy.action(draft.suggested.count),
                      systemImage: "checklist")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold())
            }
            .foregroundStyle(DoseTheme.teal)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(.horizontal, 16)
            .background(DoseTheme.paper)
            .contentShape(Rectangle())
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

    private func medicationGroup(_ group: UpcomingAgenda.Group, agenda: UpcomingAgenda, draft: DoseBatch, now: Date) -> some View {
        let isNext = group.kind == .next
        let overdue = group.kind == .overdue
        return VStack(alignment: .leading, spacing: 8) {
            if group.kind == .later, let date = group.medications.first?.nextDue {
                Label("Later · " + TimeLabel.stamp(date, now: now, calendar: calendar), systemImage: "clock")
                    .font(.headline).padding(.leading, 4).accessibilityAddTraits(.isHeader)
            } else if !isNext {
                sectionTitle(group.kind)
            }
            VStack(alignment: .leading, spacing: 0) {
                if overdue && draft.available.count > 1 {
                    groupButton(DoseBatch(snapshot: snapshot, now: now, calendar: calendar,
                                         pending: pendingIDs, failed: failed, snoozed: snoozed,
                                         stale: isStale, reviewing: group))
                    Divider().padding(.horizontal, 16)
                }
                if isNext, let date = group.medications.first?.nextDue {
                    if group.medications.count > 1 {
                        Button { batch = draft } label: {
                            nextHeader(date: date, now: now, count: group.medications.count)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Choose doses and time before saving")
                        .accessibilityIdentifier("upcoming.count")
                    } else {
                        nextHeader(date: date, now: now, count: 1)
                    }
                    if draft.available.count > 1 {
                        groupButton(draft)
                        Divider().padding(.horizontal, 16)
                    }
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
                    .strokeBorder(DoseTheme.rule, lineWidth: 1)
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
        case .overdue: (title, symbol, tint) = ("Past due", "clock.badge.exclamationmark", Theme.alert)
        case .next, .later: (title, symbol, tint) = ("Later", "clock", DoseTheme.ink)
        case .unknown: (title, symbol, tint) = ("Schedule unavailable", "calendar.badge.questionmark", DoseTheme.muted)
        case .paused: (title, symbol, tint) = ("Schedule off", "bell.slash", DoseTheme.muted)
        case .asNeeded: (title, symbol, tint) = ("As needed", "pills", DoseTheme.ink)
        }
        return Label(title, systemImage: symbol)
            .font(.system(.headline, design: .rounded, weight: .bold))
            .foregroundStyle(tint).padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func nextHeader(date: Date, now: Date, count: Int) -> some View {
        let palette = DoseTheme.timing(now.timeIntervalSince(date))
        let title = count > 1 ? "\(count) doses" : "Next dose"
        let time = TimeLabel.stamp(date, now: now, calendar: calendar)
        let accent = palette.ink
        return VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: count > 1 ? "chevron.right.circle" : "clock")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
            Text(count > 1 ? "First due · " + time : time)
                .font(.system(.title2, design: .rounded, weight: .bold))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(palette.fill)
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
                    medicationLine(med.name, date: due, overdue: due.map { $0 < now } ?? false, now: now)
                    if kind == .failed || kind == .pending {
                        let status = kind == .failed ? "Unconfirmed" : "Saved on this iPhone"
                        if let date = pendingTimes[med.id] {
                            Text(status + " · " + format(date) + " · " + AdministrationLabel.actual(pendingEntries[med.id]))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(kind == .failed ? DoseTheme.amber : DoseTheme.teal)
                        } else {
                            Text(status).font(.subheadline.weight(.semibold))
                                .foregroundStyle(kind == .failed ? DoseTheme.amber : DoseTheme.teal)
                        }
                    } else if kind == .inconsistent {
                        Text("A newer dose was logged. Refresh to check the next time.")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(DoseTheme.amber)
                    }
                    if let last {
                        let prefix = (kind == .pending || kind == .failed) ? "Last synced" : "Last dose"
                        let amount = AdministrationLabel.actual(recent.details(for: med.id, at: last))
                        Text(prefix + " · " + format(last) + " · " + amount)
                            .font(.subheadline.weight(.medium)).monospacedDigit()
                    } else if kind != .pending, kind != .failed {
                        Text("No dose on record").font(.subheadline).foregroundStyle(DoseTheme.muted)
                    }
                    if !description.isEmpty {
                        Text(description).font(.footnote).foregroundStyle(DoseTheme.muted)
                    }
                    if last != nil || due != nil {
                        AdministrationClock(last: last, due: due, usesDoses: med.scheduleSource == "doses",
                                            pending: kind == .pending || kind == .failed)
                    }
                    if let snooze, snooze > now, due != nil {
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
        .accessibilityHint("Review a dose or edit this medication and its schedule")
        .accessibilityIdentifier("upcoming.medication.\(med.id)")
    }

    private func medicationLine(_ name: String, date: Date?, overdue: Bool, now: Date) -> some View {
        let title = Text(name).font(.system(.title3, design: .rounded, weight: .bold))
        return Group {
            if let date {
                let time = Text("Due " + TimeLabel.stamp(date, now: now, calendar: calendar))
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(DoseTheme.timing(now.timeIntervalSince(date)).ink)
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

/// Only this strip redraws each second. The schedule, grouping, and history do not.
private struct AdministrationClock: View {
    let last: Date?
    let due: Date?
    let usesDoses: Bool
    let pending: Bool
    @Environment(\.scenePhase) private var phase
    @State private var visible = true

    var body: some View {
        if #available(iOS 18, *) {
            ticker.onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        } else {
            ticker
        }
    }

    @ViewBuilder private var ticker: some View {
        if visible && phase == .active {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                labels(now: context.date)
            }
        } else {
            labels(now: .now)
        }
    }

    private func labels(now: Date) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                since(now).fixedSize()
                Spacer(minLength: 0)
                remaining(now).fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) {
                since(now)
                remaining(now)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.footnote)
        .monospacedDigit()
    }

    @ViewBuilder private func since(_ now: Date) -> some View {
        if let last {
            let elapsed = now.timeIntervalSince(last)
            if elapsed < 0 {
                Text("Check recorded time").foregroundStyle(DoseTheme.amber)
            } else {
                let suffix = pending ? " since synced dose" : " ago"
                Label(AdministrationLabel.elapsed(elapsed) + suffix, systemImage: "timer")
                    .foregroundStyle(DoseTheme.muted)
                    .accessibilityLabel(AdministrationLabel.duration(elapsed, spoken: true) + suffix)
            }
        }
    }

    @ViewBuilder private func remaining(_ now: Date) -> some View {
        if let due {
            let delta = due.timeIntervalSince(now)
            let source = usesDoses ? " · Doses" : ""
            Text(AdministrationLabel.due(delta) + source)
                .fontWeight(delta <= 0 ? .semibold : .regular)
                .foregroundStyle(DoseTheme.timing(-delta).ink)
                .accessibilityLabel(AdministrationLabel.due(delta, spoken: true) + source)
        }
    }
}
