import SwiftUI
import PDFKit
import UIKit

@MainActor
struct NativeRecordsView: View {
    @EnvironmentObject private var session: Session
    @State private var records: [PetRecord]?
    @State private var labs = LabArchive(records: [])
    @State private var showingLabs = false
    @State private var filters = RecordFilters()
    @State private var problem: String?
    @State private var requestID = UUID()
    @State private var fetched = Date.distantPast
    @State private var retry = 0

    var body: some View {
        Screen("Records") {
            Group {
                if let records {
                    VStack(spacing: 0) {
                        Picker("Records view", selection: $showingLabs) {
                            Text("Records").tag(false)
                            Text("Labs").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("kareysharey.records.labs.picker")
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        if showingLabs {
                            LabsView(archive: labs, problem: problem)
                                .refreshable { await refresh() }
                        } else {
                            index(records)
                        }
                    }
                } else if let problem {
                    RecordsErrorView(message: problem) { retry += 1 }
                } else {
                    ProgressView("Loading records…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: retry) {
                if records == nil || Date().timeIntervalSince(fetched) > 60 { await refresh() }
            }
        }
    }

    private func index(_ all: [PetRecord]) -> some View {
        let (matches, homeCount) = filters.results(in: all)
        let onlyHidden = !filters.showHomeDoses && homeCount > 0 && matches.isEmpty
        return List {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.alert)
            }
            HStack {
                Text("\(matches.count) of \(all.count)").font(.subheadline.weight(.medium))
                Spacer()
                Menu {
                    Toggle("With documents only", isOn: $filters.filesOnly)
                    Picker("Record type", selection: $filters.category) {
                        Text("All types").tag("")
                        ForEach(Set(all.map(\.type)).sorted(), id: \.self) { type in
                            Text(type).tag(type)
                        }
                    }
                } label: {
                    Label(filterTitle, systemImage: "line.3.horizontal.decrease.circle")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            if !all.isEmpty {
                Button { filters.showHomeDoses.toggle() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: filters.showHomeDoses ? "checkmark.square.fill" : "square")
                            .font(.title3).foregroundStyle(Theme.blue)
                        Text("Show at-home doses").foregroundStyle(Theme.ink)
                        Spacer(minLength: 2)
                        Text(homeCount.formatted()).monospacedDigit().foregroundStyle(Theme.sub)
                    }
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                .accessibilityRepresentation {
                    Toggle("Show at-home doses", isOn: $filters.showHomeDoses)
                        .accessibilityHint("Changes only the list. All doses stay recorded.")
                }
                .accessibilityIdentifier("records.showHomeDoses")
            }
            if all.isEmpty {
                ContentUnavailableView("No records yet", systemImage: "folder")
            } else if onlyHidden {
                ContentUnavailableView("Only at-home doses match", systemImage: "pills",
                    description: Text("Turn on Show at-home doses to see these records."))
            } else if matches.isEmpty {
                ContentUnavailableView {
                    Label("No matches", systemImage: "magnifyingglass")
                } description: {
                    Text("Try another word or a different record type.")
                } actions: {
                    Button("Clear filters and search") { filters = RecordFilters() }
                }
            }
            ForEach(matches) { record in
                NavigationLink {
                    RecordDetail(record: record, archive: labs)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(record.type).foregroundStyle(Theme.blue)
                            Spacer()
                            Text(record.date).foregroundStyle(Theme.sub)
                        }.font(.caption.weight(.semibold))
                        Text(record.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(3)
                        HStack {
                            if !record.clinic.isEmpty { Text(record.clinic).lineLimit(1) }
                            Spacer(minLength: 4)
                            if let amount = record.amount { Text(amount).monospacedDigit() }
                            if !record.files.isEmpty {
                                Label("\(record.files.count)", systemImage: "paperclip")
                                    .accessibilityLabel("\(record.files.count) documents")
                            }
                        }.font(.subheadline).foregroundStyle(Theme.sub)
                    }.padding(.vertical, 6)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .searchable(text: $filters.query, prompt: "Search records, clinics and notes")
        .refreshable { await refresh() }
    }

    private var filterTitle: String {
        let base = filters.category.isEmpty ? "All types" : filters.category
        return filters.filesOnly ? base + " · Files" : base
    }

    private func refresh() async {
        guard let token = session.token else { return }
        let id = UUID()
        requestID = id
        problem = nil
        do {
            let loaded = try await RecordsService().records(token: token)
            guard !Task.isCancelled, requestID == id, token == session.token else { return }
            records = loaded
            labs = LabArchive(records: loaded)
            fetched = Date()
        } catch {
            guard !Task.isCancelled, requestID == id, token == session.token else { return }
            if (error as? KareyAPIError) == .unauthorized { session.forget(); return }
            let message = (error as? RecordsIssue)?.localizedDescription ?? RecordsIssue.offline.localizedDescription
            problem = records == nil ? message : "Showing earlier records. Pull down to retry. " + message
        }
    }
}

struct RecordDetail: View {
    let record: PetRecord
    let archive: LabArchive

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(record.title).font(.title3.bold())
                    Text(record.date).font(.subheadline.weight(.medium)).foregroundStyle(Theme.blue)
                    if !record.clinic.isEmpty { Label(record.clinic, systemImage: "building.2") }
                    if !record.vet.isEmpty { Label(record.vet, systemImage: "stethoscope") }
                    if let amount = record.amount { Text(amount).font(.headline).monospacedDigit() }
                }
                .padding(.vertical, 4)
                .textSelection(.enabled)
            }
            if !record.files.isEmpty {
                Section("Documents") {
                    ForEach(record.files) { file in
                        NavigationLink {
                            RecordViewer(file: file)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(file.title).font(.headline)
                                    if !file.subtitle.isEmpty {
                                        Text(file.subtitle).font(.caption).foregroundStyle(Theme.sub)
                                    }
                                }
                            } icon: { Image(systemName: "doc.text").foregroundStyle(Theme.blue) }
                        }
                    }
                }
            }
            if !record.notes.isEmpty {
                Section("Notes") {
                    Text(record.notes).textSelection(.enabled)
                }
            }
            if !record.labs.isEmpty {
                Section("Lab results") {
                    ForEach(record.labs) { result in
                        LabResultLink(result: result, archive: archive)
                    }
                }
            }
            ForEach(record.details.filter { record.labs.isEmpty || $0.title != "Lab results" }) { section in
                Section(section.title) {
                    ForEach(section.lines.indices, id: \.self) { index in
                        Text(section.lines[index]).textSelection(.enabled)
                    }
                }
            }
            if let number = record.number {
                Text("Record #\(number)").font(.footnote).foregroundStyle(Theme.sub)
                    .listRowBackground(Color.clear)
            }
        }
        .foregroundStyle(Theme.ink)
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle(record.type)
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
private struct RecordViewer: View {
    let file: RecordFile
    @EnvironmentObject private var session: Session
    @State private var document: PDFDocument?
    @State private var text: String?
    @State private var problem: String?
    @State private var retry = 0

    var body: some View {
        Group {
            if let document {
                RecordsPDF(document: document, firstPage: file.firstPage)
            } else if let text {
                ScrollView {
                    Text(text).textSelection(.enabled).padding().frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let problem {
                RecordsErrorView(message: problem) { retry += 1 }
            } else {
                ProgressView("Opening document…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
        .navigationTitle(file.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: retry) { await open() }
    }

    private func open() async {
        guard let token = session.token, document == nil, text == nil else { return }
        problem = nil
        do {
            let data = try await RecordsService().document(file, token: token)
            guard !Task.isCancelled, token == session.token else { return }
            if let content = file.text(from: data), !content.isEmpty {
                text = content
            } else if let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 {
                document = pdf
            } else if let image = UIImage(data: data), let page = PDFPage(image: image) {
                let pdf = PDFDocument()
                pdf.insert(page, at: 0)
                document = pdf
            } else {
                problem = RecordsIssue.unsupported.localizedDescription
            }
        } catch {
            guard !Task.isCancelled, token == session.token else { return }
            if (error as? KareyAPIError) == .unauthorized { session.forget(); return }
            problem = (error as? RecordsIssue)?.localizedDescription ?? RecordsIssue.offline.localizedDescription
        }
    }
}

private struct RecordsPDF: UIViewRepresentable {
    let document: PDFDocument
    let firstPage: Int?

    func makeUIView(context: Context) -> PDFView {
        let viewer = PDFView()
        viewer.displayMode = .singlePageContinuous
        viewer.displayDirection = .vertical
        viewer.autoScales = true
        return viewer
    }

    func updateUIView(_ viewer: PDFView, context: Context) {
        guard viewer.document !== document else { return }
        viewer.document = document
        if let page = firstPage, page > 1, page <= document.pageCount, let start = document.page(at: page - 1) {
            DispatchQueue.main.async {
                if viewer.document === document { viewer.go(to: start) }
            }
        }
    }
}

private struct RecordsErrorView: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        ContentUnavailableView {
            Label("Couldn’t open records", systemImage: "doc.badge.ellipsis")
        } description: {
            Text(message)
        } actions: {
            Button("Try again", action: retry).buttonStyle(.bordered)
        }
    }
}
