import Foundation
import SwiftUI

private struct HistoryEntry: Identifiable {
    let dose: Dose
    let gap: TimeInterval?
    var id: String { dose.id }
    var timed: Bool { dose.source != "clinic" }
    var amount: String { AdministrationLabel.actual(dose.details) }
    var given: String {
        if timed { return dose.givenAt.formatted(date: .abbreviated, time: .shortened) }
        // Clinic imports use an arbitrary UTC hour to carry a calendar date.
        let f = DateFormatter()
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateStyle = .medium
        return f.string(from: dose.givenAt) + " · Time unknown"
    }
    var via: String {
        switch dose.source {
        case "sms": return "Text reply"
        case "clinic": return "Clinic"
        case "doses": return "Doses"
        case "web": return "KareySharey"
        case "ios": return "iPhone"
        case "self-log": return "Self-report"
        case nil, "": return "Source unknown"
        default: return dose.source ?? "Source unknown"
        }
    }
}

private struct HistoryBand: Identifiable {
    let id: String
    let name: String
    let entries: [HistoryEntry]
}

private struct HistoryWindow {
    let start: Date
    let end: Date
    let entries: [HistoryEntry]
    let bands: [HistoryBand]
    let step: Int

    init(_ snapshot: UpcomingSnapshot, days: Int?, newest: Bool) {
        let limit = snapshot.fetchedAt
        let ordered = snapshot.doses.filter { $0.givenAt <= limit }.sorted {
            if $0.givenAt == $1.givenAt { return $0.id < $1.id }
            return $0.givenAt < $1.givenAt
        }
        let first = days.map { limit.addingTimeInterval(-Double($0) * 86400) }
            ?? ordered.first?.givenAt ?? limit.addingTimeInterval(-86400)
        start = first
        end = limit
        let span = limit.timeIntervalSince(first) / 86400
        step = span <= 1 ? 2 : span <= 3 ? 3 : 6

        // Look across the range boundary before filtering. Never calculate an interval
        // to or from a clinic entry with only a date, even when its name matches.
        var previous: [String: Date] = [:]
        var selected = [HistoryEntry]()
        for dose in ordered {
            let key = dose.medicationID
            let timed = dose.source != "clinic"
            let gap = timed ? previous[key].map { dose.givenAt.timeIntervalSince($0) } : nil
            previous[key] = timed ? dose.givenAt : nil
            if dose.givenAt >= first { selected.append(HistoryEntry(dose: dose, gap: gap)) }
        }
        if newest { selected.reverse() }
        entries = selected
        let rows = Dictionary(grouping: selected, by: { $0.dose.medicationID })
        let names = Dictionary(snapshot.medications.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        bands = rows.map { key, items in
            HistoryBand(id: key, name: names[key] ?? items.first?.dose.name ?? "Unknown", entries: items)
        }.sorted {
            if $0.name == $1.name { return $0.id < $1.id }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

private func historyTint(_ key: String) -> Color {
    // Deterministic across app launches, date ranges, sorting and medication renames.
    let hash = key.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
    return Color(hue: Double(hash % 360) / 360, saturation: 0.78, brightness: 0.77)
}

@MainActor
struct DoseHistoryReport: View {
    let snapshot: UpcomingSnapshot
    @EnvironmentObject private var store: DoseStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var chartOverride: Bool?
    @State private var days: Int? = 5
    @State private var newest = true
    @State private var grouped = false
    @State private var detail: HistoryEntry?
    @State private var exporting = false
    @State private var custom = false
    @State private var customText = ""

    private var chart: Bool { chartOverride ?? (verticalSize == .compact) }
    private var rangeName: String {
        guard let days else { return "All time" }
        return days == 1 ? "1 day" : "\(days) days"
    }

    var body: some View {
        let window = HistoryWindow(snapshot, days: days, newest: newest)
        NavigationStack {
            VStack(spacing: 6) {
                controls
                status(window)
                if window.entries.isEmpty {
                    ContentUnavailableView("No doses in this range", systemImage: "clock.arrow.circlepath",
                                           description: Text("Choose another range to see earlier entries."))
                } else if chart {
                    HistoryTimeline(window: window) { detail = $0 }
                        .id(days)
                } else {
                    table(window)
                }
            }
            .background(DoseTheme.canvas)
            .navigationTitle("Dose history · \(snapshot.pet.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Export") { exporting = true }.disabled(window.entries.isEmpty)
                }
            }
        }
        .onChange(of: verticalSize) { _, _ in chartOverride = nil }
        .alert("Custom range", isPresented: $custom) {
            TextField("Days", text: $customText).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Apply") { if let n = Int(customText), (1...365).contains(n) { days = n } }
                .disabled(!(1...365).contains(Int(customText) ?? 0))
        } message: {
            Text("Enter a number from 1 to 365 days.")
        }
        .sheet(item: $detail) { entry in
            HistoryDetail(entry: entry)
        }
        .sheet(isPresented: $exporting) {
            let visible = grouped ? window.bands.flatMap(\.entries) : window.entries
            DoseExportView(pet: snapshot.pet, doses: visible.map(\.dose), allDoses: snapshot.doses,
                           start: window.start, end: window.end, fetchedAt: snapshot.fetchedAt)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach([1, 3, 5, 7], id: \.self) { n in
                    Button(n == 1 ? "1 day" : "\(n) days") { days = n }
                }
                Button("Custom days…") { customText = ""; custom = true }
                Button("Since tracking began") { days = nil }
            } label: {
                HStack(spacing: 4) {
                    Text(rangeName).font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption)
                }.frame(minHeight: 40)
            }
            .accessibilityHint("Choose a date range")
            Spacer(minLength: 0)
            Picker("View", selection: Binding(get: { chart }, set: { chartOverride = $0 })) {
                Text("Table").tag(false)
                Text("Chart").tag(true)
            }
            .pickerStyle(.segmented).frame(maxWidth: 200)
            if !chart {
                Menu {
                    Toggle("Group by medication", isOn: $grouped)
                    Picker("Order", selection: $newest) {
                        Text("Newest first").tag(true)
                        Text("Oldest first").tag(false)
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle").font(.title3)
                        .frame(width: 36, height: 40)
                }
                .accessibilityLabel("Sort and group doses")
            }
        }
        .padding(.horizontal, 14)
    }

    private func status(_ window: HistoryWindow) -> some View {
        let stamp = snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened)
        let sync = store.stale ? "Offline copy" : "Synced"
        return Text("\(window.entries.count) confirmed · \(sync) \(stamp)" +
                    (store.pending.isEmpty ? "" : " · Pending entries excluded"))
            .font(.caption).foregroundStyle(store.stale ? DoseTheme.amber : DoseTheme.muted)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14)
    }

    private func table(_ window: HistoryWindow) -> some View {
        List {
            if grouped {
                ForEach(window.bands) { band in
                    Section {
                        ForEach(band.entries) { row($0) }
                    } header: {
                        HStack {
                            Circle().fill(historyTint(band.id)).frame(width: 9, height: 9)
                            Text(band.name).font(.headline)
                            Spacer()
                            Text(band.entries.count.formatted())
                        }
                        .foregroundStyle(DoseTheme.ink).textCase(nil)
                    }
                }
            } else {
                ForEach(window.entries) { row($0) }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func row(_ entry: HistoryEntry) -> some View {
        Button { detail = entry } label: {
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(historyTint(entry.dose.medicationID)).frame(width: 10, height: 10).padding(.top, 5)
                VStack(alignment: .leading, spacing: 4) {
                    if !grouped { Text(entry.dose.name).font(.headline) }
                    Text(entry.given).font(.subheadline.weight(.semibold))
                        .monospacedDigit().foregroundStyle(DoseTheme.teal)
                    Text(entry.amount).font(.subheadline)
                    Text([entry.via, entry.gap.map { AdministrationLabel.duration($0) + " since previous" }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(DoseTheme.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(DoseTheme.muted).font(.footnote)
            }
            .foregroundStyle(DoseTheme.ink)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .listRowBackground(DoseTheme.paper)
    }
}

private struct HistoryDetail: View {
    let entry: HistoryEntry
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Text(entry.dose.name).font(.title3.bold())
                LabeledContent("Given", value: entry.given)
                LabeledContent("Dose", value: entry.amount)
                LabeledContent("Since previous", value: entry.gap.map { AdministrationLabel.duration($0) } ?? "Unknown")
                LabeledContent("Logged via", value: entry.via)
                LabeledContent("Logged at", value: entry.dose.loggedAt.formatted(date: .abbreviated, time: .shortened))
            }
            .navigationTitle("Dose details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Each calendar day is a lazy column. Row labels stay visible during horizontal
/// scrolling. Use actual elapsed time within each day, including DST transitions.
private struct HistoryTimeline: View {
    let window: HistoryWindow
    let select: (HistoryEntry) -> Void
    @Environment(\.calendar) private var calendar
    private let top: CGFloat = 45
    private let rowHeight: CGFloat = 46

    private var intervals: [DateInterval] {
        var result = [DateInterval]()
        var date = window.start
        while date <= window.end, let day = calendar.dateInterval(of: .day, for: date), day.end > date {
            result.append(day)
            date = day.end
        }
        return result
    }

    var body: some View {
        let timed = window.entries.filter(\.timed)
        let byDay = Dictionary(grouping: timed) { calendar.startOfDay(for: $0.dose.givenAt) }
        let bands = window.bands.filter { $0.entries.contains(where: \.timed) }
        let height = top + rowHeight * CGFloat(bands.count)
        let days = intervals
        VStack(alignment: .leading, spacing: 4) {
            if timed.count != window.entries.count {
                Text("Clinic doses without a time appear in the table only.")
                    .font(.caption).foregroundStyle(DoseTheme.muted).padding(.horizontal, 14)
            }
            if timed.isEmpty {
                ContentUnavailableView("No timed doses", systemImage: "clock")
            } else {
                GeometryReader { frame in
                    let column = min(156, max(100, frame.size.width * 0.27))
                    let width = max(CGFloat(24 / window.step) * 43,
                                    (frame.size.width - column) / CGFloat(max(1, days.count)))
                    ScrollView(.vertical) {
                        HStack(alignment: .top, spacing: 0) {
                            labels(bands).frame(width: column)
                            ScrollView(.horizontal) {
                                LazyHStack(spacing: 0) {
                                    ForEach(days, id: \.start) { day in
                                        dayPlot(day, width: width, height: height, bands: bands,
                                                entries: byDay[day.start] ?? [])
                                    }
                                }
                            }
                            .frame(height: height)
                            .defaultScrollAnchor(.trailing)
                        }
                    }
                }
                Text("Local time · \(window.step) hr grid · Tap a dot for details")
                    .font(.caption).foregroundStyle(DoseTheme.muted)
                    .padding(.horizontal, 14).padding(.bottom, 4)
            }
        }
        .background(DoseTheme.paper)
    }

    private func labels(_ bands: [HistoryBand]) -> some View {
        VStack(spacing: 0) {
            Text("Medication").font(.caption.bold()).foregroundStyle(DoseTheme.muted)
                .frame(maxWidth: .infinity, minHeight: top, alignment: .leading)
            ForEach(bands) { band in
                HStack(spacing: 5) {
                    Circle().fill(historyTint(band.id)).frame(width: 8, height: 8)
                    Text(band.name).font(.caption.weight(.semibold)).lineLimit(2)
                    Spacer(minLength: 0)
                }
                .frame(height: rowHeight)
                .overlay(alignment: .top) { Divider() }
            }
        }
        .padding(.horizontal, 8)
        .foregroundStyle(DoseTheme.ink)
    }

    private func dayPlot(_ day: DateInterval, width: CGFloat, height: CGFloat,
                         bands: [HistoryBand], entries: [HistoryEntry]) -> some View {
        let hours = Array(stride(from: 0, to: 24, by: window.step))
        let slots = Dictionary(uniqueKeysWithValues: bands.enumerated().map { ($0.element.id, $0.offset) })
        let ticks = hours.compactMap { calendar.date(bySettingHour: $0, minute: 0, second: 0, of: day.start) }
        func x(_ date: Date) -> CGFloat {
            min(width, max(0, CGFloat(date.timeIntervalSince(day.start) / day.duration) * width))
        }
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for hour in [0, 20] {
                    let a = hour == 0 ? day.start : calendar.date(bySettingHour: 20, minute: 0, second: 0, of: day.start) ?? day.end
                    let b = hour == 0 ? calendar.date(bySettingHour: 6, minute: 0, second: 0, of: day.start) ?? day.start : day.end
                    let rect = CGRect(x: x(a), y: top, width: x(b) - x(a), height: height - top)
                    context.fill(Path(rect), with: .color(DoseTheme.muted.opacity(0.09)))
                }
                for i in 0..<bands.count {
                    let rect = CGRect(x: 0, y: top + CGFloat(i) * rowHeight, width: width, height: 0.7)
                    context.fill(Path(rect), with: .color(DoseTheme.rule))
                }
                for tick in ticks {
                    let rect = CGRect(x: x(tick), y: top, width: tick == day.start ? 1.5 : 0.6, height: height - top)
                    context.fill(Path(rect), with: .color(DoseTheme.rule))
                }
                for bounds in [(CGFloat.zero, x(window.start)), (x(window.end), width)] where bounds.1 > bounds.0 {
                    let rect = CGRect(x: bounds.0, y: top, width: bounds.1 - bounds.0, height: height - top)
                    context.fill(Path(rect), with: .color(DoseTheme.rule.opacity(0.7)))
                }
            }
            Text(day.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .font(.caption.bold()).foregroundStyle(DoseTheme.ink).padding(.leading, 5).padding(.top, 3)
            ForEach(ticks, id: \.self) { tick in
                Text(tick.formatted(.dateTime.hour()))
                    .font(.system(size: 10)).foregroundStyle(DoseTheme.muted)
                    .offset(x: x(tick) + 3, y: 25)
            }
            ForEach(entries) { item in
                if let y = slots[item.dose.medicationID] {
                    Button { select(item) } label: {
                        Circle().fill(historyTint(item.dose.medicationID))
                            .overlay { Circle().stroke(Color.white, lineWidth: 1.5) }
                            .frame(width: 15, height: 15)
                            .frame(width: 32, height: 42).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel([item.dose.name, item.given, item.amount].joined(separator: ", "))
                    .position(x: x(item.dose.givenAt), y: top + (CGFloat(y) + 0.5) * rowHeight)
                }
            }
        }
        .frame(width: width, height: height)
    }
}
