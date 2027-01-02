import SwiftUI
import WidgetKit

private struct CareEntry: TimelineEntry {
    let date: Date
    let snapshot: CareSnapshot?

    static var example: Self {
        let now = Date()
        return Self(date: now, snapshot: CareSnapshot(updated: now, meds: [
            CareRow(pet: "Maple", title: "Tablet", due: now.addingTimeInterval(900), last: now.addingTimeInterval(-27900)),
            CareRow(pet: "Scout", title: "Chew", due: now.addingTimeInterval(3600), last: now.addingTimeInterval(-39600))
        ], meals: [
            CareRow(pet: "Maple", title: "90 g", due: now.addingTimeInterval(1200), last: now.addingTimeInterval(-14400)),
            CareRow(pet: "Scout", title: "60 g", due: now.addingTimeInterval(1200), last: now.addingTimeInterval(-10800))
        ]))
    }
}

private struct CareProvider: TimelineProvider {
    func placeholder(in context: Context) -> CareEntry { .example }

    func getSnapshot(in context: Context, completion: @escaping (CareEntry) -> Void) {
        completion(context.isPreview ? .example : CareEntry(date: Date(), snapshot: CareSnapshot.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CareEntry>) -> Void) {
        let now = Date()
        let current = CareSnapshot.read()
        var dates = Set([now])
        if let current, current.valid(at: now) {
            dates.insert(current.updated.addingTimeInterval(CareSnapshot.lifetime))
            if let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end { dates.insert(midnight) }
            for row in current.meds + current.meals {
                if let due = row.due, due > now, due.timeIntervalSince(now) < CareSnapshot.lifetime { dates.insert(due) }
            }
        }
        let entries = dates.sorted().map { CareEntry(date: $0, snapshot: current) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(1800))))
    }
}

private struct CareView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CareEntry
    private let gold = Color(red: 1, green: 0.81, blue: 0.33)
    private let mint = Color(red: 0.50, green: 0.91, blue: 0.80)
    private let navy = Color(red: 0.06, green: 0.15, blue: 0.24)
    private var data: CareSnapshot? {
        guard let value = entry.snapshot, value.valid(at: entry.date) else { return nil }
        return value
    }

    private func clock(_ date: Date?) -> String {
        guard let date else { return "—" }
        let today = Calendar.current.isDate(date, inSameDayAs: entry.date)
        if today { return date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    private func action(_ route: CareRoute) -> some View {
        Label(route == .meds ? "Log meds" : "Log meal", systemImage: route == .meds ? "pills.fill" : "fork.knife")
            .font(.system(.subheadline, design: .rounded, weight: .bold))
            .lineLimit(1).minimumScaleFactor(0.72)
            .foregroundStyle(navy)
            .frame(maxWidth: .infinity, minHeight: family == .systemSmall ? 44 : 30)
            .background(route == .meds ? gold : mint, in: RoundedRectangle(cornerRadius: 11))
    }

    private func column(_ route: CareRoute, limit: Int) -> some View {
        let rows = data?.rows(route) ?? []
        return Link(destination: route.url) {
            VStack(alignment: .leading, spacing: 4) {
                action(route)
                if rows.isEmpty {
                    Text("Open to refresh").font(.caption).foregroundStyle(.white.opacity(0.8))
                } else {
                    ForEach(0..<min(rows.count, limit), id: \.self) { index in
                        let row = rows[index]
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.pet + " · " + row.title)
                                .font(.system(size: family == .systemLarge ? 14 : 12, weight: .bold, design: .rounded))
                                .lineLimit(1).minimumScaleFactor(0.75)
                            if family == .systemLarge {
                                Text("Due " + clock(row.due)).font(.caption.bold())
                                    .foregroundStyle(route == .meds ? gold : mint)
                                Text((route == .meds ? "Last given " : "Last fed ") + clock(row.last))
                                    .font(.caption2).foregroundStyle(.white.opacity(0.8))
                                if !row.detail.isEmpty { Text(row.detail).font(.caption2) }
                            } else {
                                Text("Due " + clock(row.due) + " · Last " + clock(row.last))
                                    .font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.7)
                                    .foregroundStyle(.white.opacity(0.86))
                            }
                        }
                        .monospacedDigit().privacySensitive()
                    }
                    if rows.count > limit {
                        Text("+\(rows.count - limit) more").font(.caption2.bold())
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            if family == .systemSmall {
                ForEach(CareRoute.allCases) { route in
                    Link(destination: route.url) { action(route) }
                }
            } else {
                if family == .systemLarge {
                    HStack {
                        Label("Care today", systemImage: "pawprint.fill").font(.headline)
                        Spacer()
                        if let data { Text("Updated " + clock(data.updated)).font(.caption2) }
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    column(.meds, limit: family == .systemLarge ? 4 : 2)
                    column(.meal, limit: family == .systemLarge ? 4 : 2)
                }
            }
        }
        .foregroundStyle(.white)
        .containerBackground(for: .widget) {
            LinearGradient(colors: [navy, Color(red: 0.09, green: 0.24, blue: 0.32)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

@main
struct KareyShareyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CareSnapshot.kind, provider: CareProvider()) { entry in
            CareView(entry: entry)
        }
        .configurationDisplayName("Meals & meds")
        .description("See the next doses and meals. Tap to review and confirm in KareySharey.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
