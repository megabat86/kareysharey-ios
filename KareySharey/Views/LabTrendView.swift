import Charts
import SwiftUI

struct LabTrendView: View {
    let series: LabSeries
    let archive: LabArchive
    let initial: LabResult
    @State private var selectedDay: Date?
    @State private var recent = false

    private var canZoom: Bool {
        guard let first = series.points.first?.day, let last = series.points.last?.day else { return false }
        return last.timeIntervalSince(first) > 90 * 86400
    }

    private var visiblePoints: [LabResult] {
        guard recent, let last = series.points.last?.day,
              let cutoff = Calendar.current.date(byAdding: .day, value: -89, to: last) else {
            return series.points
        }
        return series.points.filter { ($0.day ?? .distantPast) >= cutoff }
    }

    private func focus(in points: [LabResult]) -> LabResult? {
        if let selectedDay {
            return points.min {
                abs(($0.day ?? .distantPast).timeIntervalSince(selectedDay))
                    < abs(($1.day ?? .distantPast).timeIntervalSince(selectedDay))
            }
        }
        // A filed copy can be represented by a different record in a deduplicated series.
        return points.first { $0.id == initial.id }
            ?? points.first { $0.day == initial.day && $0.number == initial.number }
            ?? points.last
    }

    var body: some View {
        let points = visiblePoints
        return List {
            Section {
                summary
                if let focus = focus(in: points) {
                    plot(points, focus: focus)
                } else {
                    Label("No dated numeric values to plot. The reported results are listed below.",
                          systemImage: "list.bullet")
                        .font(.subheadline).foregroundStyle(Theme.sub)
                }
            }
            Section {
                ForEach(series.results) { result in
                    if let record = archive.byRecord[result.recordID] {
                        NavigationLink {
                            RecordDetail(record: record, archive: archive)
                        } label: {
                            history(result)
                        }.accessibilityHint("Opens the full record and documents")
                    } else {
                        history(result)
                    }
                }
            } header: {
                Text("All results · newest first")
            } footer: {
                Text("Each result uses its own saved reference range. Open a row to see the full record.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle(series.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var summary: some View {
        let high = series.results.filter { $0.flag == .high }.count
        let low = series.results.filter { $0.flag == .low }.count
        let count = series.results.count
        return VStack(alignment: .leading, spacing: 6) {
            Text("Latest · \(series.latest.displayDate)").font(.subheadline).foregroundStyle(Theme.sub)
            LabReading(result: series.latest).font(.title2)
            HStack(spacing: 14) {
                Text("\(count) \(count == 1 ? "result" : "results")").foregroundStyle(Theme.ink)
                Text("\(high) high").foregroundStyle(high > 0 ? Theme.alert : Theme.sub)
                Text("\(low) low").foregroundStyle(low > 0 ? Theme.blue : Theme.sub)
            }.font(.subheadline.weight(.medium))
        }.padding(.vertical, 6)
    }

    private func plot(_ points: [LabResult], focus: LabResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if canZoom {
                Picker("Chart range", selection: $recent) {
                    Text("All dates").tag(false)
                    Text("90 days to latest").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: recent) { _, _ in selectedDay = nil }
            }
            HStack {
                Text(focus.displayDate).foregroundStyle(Theme.sub)
                Spacer()
                LabReading(result: focus)
            }
            .font(.subheadline)
            LabPlot(points: points, band: series.latestRange, focused: focus, selection: $selectedDay)
                .frame(height: 208)
            if let first = points.first, let last = points.last, first.day != last.day {
                HStack {
                    Text(first.displayDate)
                    Spacer()
                    Text(last.displayDate)
                }.font(.caption).foregroundStyle(Theme.sub)
            }
            if let band = series.latestRange, let range = band.rangeText {
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.green.opacity(0.25)).frame(width: 18, height: 12)
                    Text("Latest reference range \(range) · \(band.displayDate)")
                }
                .font(.caption).foregroundStyle(Theme.sub)
            }
            if points.count > 1 {
                Text("Tap or drag across the chart to inspect results.").font(.footnote).foregroundStyle(Theme.sub)
            }
            if series.results.count != series.points.count {
                Text("Only dated numeric results are plotted.").font(.footnote).foregroundStyle(Theme.sub)
            }
        }.padding(.vertical, 6)
    }

    private func history(_ result: LabResult) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(result.displayDate).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
            LabReading(result: result)
            Text(result.rangeText.map { "Reference " + $0 } ?? "No reference range")
                .font(.caption).foregroundStyle(Theme.sub)
            if !result.clinic.isEmpty || !result.vet.isEmpty {
                Text([result.clinic, result.vet].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Theme.sub)
            }
        }.padding(.vertical, 4)
    }
}

private struct LabPlot: View {
    let points: [LabResult]
    let band: LabResult?
    let focused: LabResult
    @Binding var selection: Date?

    private var horizontal: ClosedRange<Date> {
        let first = points.first?.day ?? .distantPast
        let last = points.last?.day ?? first
        let span = last.timeIntervalSince(first)
        let padding = span > 0 ? span * 0.04 : 86400
        return first.addingTimeInterval(-padding)...last.addingTimeInterval(padding)
    }

    private var vertical: ClosedRange<Double> {
        let values = points.compactMap(\.number) + [band?.low, band?.high].compactMap { $0 }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let span = high > low ? high - low : max(abs(high), 1)
        let bottom = low - span * 0.12
        let top = high + span * 0.12
        if !bottom.isFinite || !top.isFinite { return low...high }
        return (low >= 0 ? max(0, bottom) : bottom)...top
    }

    var body: some View {
        Chart {
            if let low = band?.low, let high = band?.high, high > low {
                RectangleMark(xStart: .value("Start", horizontal.lowerBound),
                              xEnd: .value("End", horizontal.upperBound),
                              yStart: .value("Lower reference", low),
                              yEnd: .value("Upper reference", high))
                    .foregroundStyle(Color.green.opacity(0.15))
            }
            ForEach(points) { entry in
                if let day = entry.day, let number = entry.number {
                    LineMark(x: .value("Date", day), y: .value("Result", number))
                        .foregroundStyle(Theme.sub.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
            }
            if let day = focused.day {
                RuleMark(x: .value("Selected date", day))
                    .foregroundStyle(Theme.sub.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            ForEach(points) { entry in
                if let day = entry.day, let number = entry.number {
                    PointMark(x: .value("Date", day), y: .value("Result", number))
                        .foregroundStyle(entry.tint)
                        .symbolSize(entry.id == focused.id ? 110 : 45)
                        .accessibilityLabel(Text(entry.displayDate))
                        .accessibilityValue(Text(entry.displayValue + (entry.isFlagged ? " " + entry.flag.rawValue : "")))
                }
            }
        }
        .chartXScale(domain: horizontal)
        .chartYScale(domain: vertical)
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) }
        .chartXSelection(value: $selection)
    }
}
