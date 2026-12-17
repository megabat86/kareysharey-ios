import SwiftUI

/// Built once from the pet's verified records, before applying any record-type or file filters.
struct LabArchive {
    let panels: [PetRecord]
    let tests: [LabSeries]
    let byTest: [String: LabSeries]
    let byRecord: [String: PetRecord]

    init(records: [PetRecord]) {
        let reports = records.filter { !$0.labs.isEmpty }.sorted {
            ($0.labs.first?.day ?? .distantPast) > ($1.labs.first?.day ?? .distantPast)
        }
        let grouped = LabSeries.group(reports)
        panels = reports
        tests = grouped
        byTest = Dictionary(grouped.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        byRecord = Dictionary(reports.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

struct LabsView: View {
    let archive: LabArchive
    let problem: String?
    @State private var query = ""
    @State private var byTest = false
    @State private var flaggedOnly = false

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func matches(_ result: LabResult) -> Bool {
        if flaggedOnly && !result.isFlagged { return false }
        if term.isEmpty { return true }
        let names = archive.byTest[result.seriesID]?.searchable ?? result.name
        return names.localizedStandardContains(term) || result.name.localizedStandardContains(term)
    }

    private func matchingResults(_ panel: PetRecord) -> [LabResult] {
        let text = [panel.title, panel.date, panel.vet, panel.clinic, panel.notes].joined(separator: " ")
        if !term.isEmpty && text.localizedStandardContains(term) {
            return panel.labs.filter { !flaggedOnly || $0.isFlagged }
        }
        return panel.labs.filter(matches)
    }

    private var matchingPanels: [PetRecord] {
        archive.panels.filter { !matchingResults($0).isEmpty }
    }

    private var matchingTests: [LabSeries] {
        archive.tests.filter { matches($0.latest) }
    }

    var body: some View {
        let panels = byTest ? [] : matchingPanels
        let tests = byTest ? matchingTests : []
        let count = byTest ? tests.count : panels.count
        return List {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.alert)
            }
            if archive.panels.isEmpty {
                ContentUnavailableView("No lab results yet", systemImage: "testtube.2",
                                       description: Text("Results will appear here when a record includes lab values."))
            } else {
                controls(count: count)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                if count == 0 {
                    ContentUnavailableView {
                        Label("No matching results", systemImage: "magnifyingglass")
                    } description: {
                        Text("Try another test name or clear the filters.")
                    } actions: {
                        Button("Clear search and filters") { query = ""; flaggedOnly = false }
                    }
                } else if byTest {
                    Section("Latest results") {
                        ForEach(tests) { test in
                            LabResultLink(result: test.latest, archive: archive, summary: true)
                        }
                    }
                } else {
                    ForEach(panels) { panel in
                        Section {
                            NavigationLink {
                                RecordDetail(record: panel, archive: archive)
                            } label: {
                                panelTitle(panel)
                            }
                            ForEach(matchingResults(panel)) { result in
                                LabResultLink(result: result, archive: archive)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .searchable(text: $query, prompt: byTest ? "Search tests" : "Search panels, tests, clinics or dates")
    }

    private func controls(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                let kind = byTest ? (count == 1 ? "test" : "tests") : (count == 1 ? "panel" : "panels")
                Text("\(count) \(kind)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Menu {
                    Picker("Browse labs", selection: $byTest) {
                        Text("By panel").tag(false)
                        Text("By test").tag(true)
                    }
                    Toggle(byTest ? "Latest result high or low" : "High or low only", isOn: $flaggedOnly)
                } label: {
                    Label(byTest ? "By test" : "By panel",
                          systemImage: flaggedOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.subheadline.weight(.semibold))
                }
            }
            Text("Tap a value to see its history and chart.")
                .font(.footnote).foregroundStyle(Theme.sub)
        }
    }

    private func panelTitle(_ panel: PetRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(panel.title).font(.headline).foregroundStyle(Theme.ink)
            Text([panel.date, panel.clinic].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(Theme.sub)
            Label("View full record", systemImage: panel.files.isEmpty ? "doc.text" : "paperclip")
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.blue)
        }.padding(.vertical, 4)
    }
}

extension LabResult {
    var isFlagged: Bool { flag == .high || flag == .low }
    var tint: Color {
        switch flag {
        case .high: return Theme.alert
        case .low: return Theme.blue
        default: return Theme.ink
        }
    }
    var displayDate: String { day?.formatted(date: .abbreviated, time: .omitted) ?? date }
    var displayValue: String { [value, unit].filter { !$0.isEmpty }.joined(separator: " ") }
}

struct LabReading: View {
    let result: LabResult

    var body: some View {
        HStack(spacing: 6) {
            Text(result.displayValue).monospacedDigit().fontWeight(.semibold)
            if result.isFlagged {
                Text(result.flag == .high ? "High" : "Low")
                    .font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 3)
                    .background(result.tint.opacity(0.10), in: Capsule())
            }
        }
        .foregroundStyle(result.tint)
    }
}

struct LabResultLink: View {
    let result: LabResult
    let archive: LabArchive
    var summary = false

    var body: some View {
        if let series = archive.byTest[result.seriesID] {
            NavigationLink {
                LabTrendView(series: series, archive: archive, initial: result)
            } label: {
                row(series)
            }
            .accessibilityHint("Shows all results for this test and unit")
        } else {
            row(nil)
        }
    }

    private func row(_ series: LabSeries?) -> some View {
        let title = summary ? (series?.name ?? result.name) : result.name
        return VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(title).fontWeight(.medium).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    LabReading(result: result).fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium)
                    LabReading(result: result)
                }
            }
            HStack(spacing: 12) {
                if let number = result.number, let low = result.low, let high = result.high, high > low {
                    LabGauge(number: number, low: low, high: high, tint: result.tint)
                }
                Text(result.rangeText.map { "Ref. " + $0 } ?? "No reference range")
                    .font(.caption).foregroundStyle(Theme.sub).layoutPriority(1)
            }
            if summary, let series {
                Text("\(result.displayDate) · \(series.results.count) \(series.results.count == 1 ? "result" : "results")")
                    .font(.caption).foregroundStyle(Theme.sub)
            }
        }
        .font(.subheadline)
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Match the web panel: the green bar is this result's interval, the dot its measured value.
private struct LabGauge: View {
    let number: Double
    let low: Double
    let high: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let pad = (high - low) * 0.25
            let start = min(number, low) - pad
            let span = max(number, high) + pad - start
            let width = max(0, proxy.size.width - 10)
            if span > 0 && span.isFinite {
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.line).frame(height: 4)
                    Capsule().fill(Color.green.opacity(0.45))
                        .frame(width: width * CGFloat((high - low) / span), height: 7)
                        .offset(x: 5 + width * CGFloat((low - start) / span))
                    Circle().fill(tint)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1))
                        .frame(width: 10, height: 10)
                        .offset(x: width * CGFloat((number - start) / span))
                }.frame(height: 12)
            }
        }
        .frame(height: 12).accessibilityHidden(true)
    }
}
