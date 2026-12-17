import SwiftUI
import PDFKit
import UIKit
import UniformTypeIdentifiers

/// The same table as the web certificate, separate from the ER status table.
/// Render in memory so Files and Share always use the document being previewed.
struct ERVaccinationCertificate: View {
    let profile: ERProfile
    @Environment(\.dismiss) private var dismiss
    @State private var file: CertificateFile?
    @State private var preview: PDFDocument?
    @State private var saving = false
    @State private var includeOwner = true
    @State private var message: String?

    private var hasOwner: Bool { profile.owner.name != nil }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if let preview, let file {
                    CertificatePreview(document: preview)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel("Vaccination certificate for \(profile.name)")
                    if hasOwner {
                        Toggle("Include owner contact details", isOn: $includeOwner)
                            .onChange(of: includeOwner) { _, _ in prepare() }
                    }
                    Text("Review the information shown in the PDF before saving or sharing.")
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Button { saving = true } label: {
                            Label("Save to Files", systemImage: "folder")
                        }
                        Spacer()
                        ShareLink(item: file, preview: SharePreview(file.name)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .id(includeOwner)
                    }.buttonStyle(.bordered)
                } else if message == nil {
                    ProgressView("Preparing certificate…")
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            .padding()
            .navigationTitle("Vaccination certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .fileExporter(isPresented: $saving, document: file, contentType: .pdf,
                          defaultFilename: file?.name ?? "Vaccination-certificate.pdf") { result in
                switch result {
                case .success: message = "Certificate saved."
                case .failure: message = "Couldn’t save this certificate. Try another folder."
                }
            }
            .task { if file == nil { prepare() } }
        }
    }

    private func prepare() {
        let now = Date()
        let stamp = ERDate.iso(now)
        let data = CertificateReport(profile: profile, date: now, includeOwner: includeOwner).render()
        guard let doc = PDFDocument(data: data), doc.pageCount > 0 else {
            file = nil
            preview = nil
            message = "Couldn’t prepare the certificate."
            return
        }
        message = nil
        preview = doc
        file = CertificateFile(data: data, name: "Vaccination-certificate-\(stamp).pdf")
    }
}

private struct CertificateFile: FileDocument, Transferable {
    let data: Data
    let name: String
    static var readableContentTypes: [UTType] { [.pdf] }
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { (item: Self) in item.data }
            .suggestedFileName { $0.name }
    }
    init(data: Data, name: String) { self.data = data; self.name = name }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
        name = configuration.file.preferredFilename ?? "Vaccination-certificate.pdf"
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct CertificatePreview: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.document = document
        view.autoScales = true
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}

private struct CertificateReport {
    let profile: ERProfile
    let date: Date
    let includeOwner: Bool
    private let ink = UIColor(red: 0.12, green: 0.16, blue: 0.22, alpha: 1)
    private let muted = UIColor(red: 0.34, green: 0.38, blue: 0.44, alpha: 1)
    private let rule = UIColor(white: 0.89, alpha: 1)
    private let teal = UIColor(red: 0.06, green: 0.36, blue: 0.34, alpha: 1)

    private func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
                       size: CGFloat = 11, weight: UIFont.Weight = .regular,
                       color: UIColor? = nil, height: CGFloat = 16, aligned: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = height > 26 ? .byWordWrapping : .byTruncatingTail
        style.alignment = aligned
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color ?? ink, .paragraphStyle: style
        ]
        (text as NSString).draw(in: CGRect(x: x, y: y, width: width, height: height), withAttributes: attrs)
    }

    private func badge(_ status: ERStatus, at y: CGFloat) {
        let tint: UIColor
        switch status.tone {
        case .current: tint = UIColor(red: 0.08, green: 0.50, blue: 0.24, alpha: 1)
        case .warning: tint = UIColor(red: 0.70, green: 0.32, blue: 0.04, alpha: 1)
        case .overdue: tint = UIColor(red: 0.73, green: 0.11, blue: 0.11, alpha: 1)
        case .missing: tint = muted
        }
        tint.withAlphaComponent(0.11).setFill()
        UIBezierPath(roundedRect: CGRect(x: 467, y: y + 7, width: 104, height: 21), cornerRadius: 11).fill()
        label(status.label, 468, y + 11, 102, size: 10, weight: .bold, color: tint, aligned: .center)
    }

    private func identity() -> CGFloat {
        let p = profile
        let hasPhoto: Bool
        // Reuse a cached public thumbnail if available. Export never initiates a network request.
        if let url = p.photoURL, let cached = URLCache.shared.cachedResponse(for: URLRequest(url: url)),
           let image = UIImage(data: cached.data), image.size.width > 0, image.size.height > 0 {
            let side: CGFloat = 82
            let scale = side / min(image.size.width, image.size.height)
            let width = image.size.width * scale
            let height = image.size.height * scale
            let frame = CGRect(x: 36, y: 55, width: side, height: side)
            let graphics = UIGraphicsGetCurrentContext()
            graphics?.saveGState()
            UIBezierPath(roundedRect: frame, cornerRadius: 13).addClip()
            image.draw(in: CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height))
            graphics?.restoreGState()
            hasPhoto = true
        } else { hasPhoto = false }
        let x: CGFloat = hasPhoto ? 132 : 36
        label(p.name + (p.nickname.map { " — AKA “\($0)”" } ?? ""), x, 52, 576 - x, size: 19, weight: .bold, height: 25)
        label(p.description, x, 79, 576 - x, color: muted)
        var y: CGFloat = 103
        func field(_ title: String, _ value: String?, height: CGFloat = 18) {
            guard let value, !value.isEmpty else { return }
            label(title, x, y, 94, weight: .medium, color: muted)
            label(value, x + 97, y, 479 - x, height: height)
            y += height
        }
        if includeOwner, let owner = p.owner.name {
            field("Owner", [owner, p.owner.phone].compactMap { $0 }.joined(separator: " · "))
            field("Address", p.owner.note, height: 31)
        }
        var birth = ERDate.formatted(p.birthDate)
        if let dob = ERDate.day(p.birthDate), dob <= date {
            birth += String(format: " — %.1f yrs", date.timeIntervalSince(dob) / 31_557_600)
        }
        field("DOB / age", birth)
        field("Weight / BCS", [p.weight, p.conditionScore.map { "BCS " + $0 }].compactMap { $0 }.joined(separator: " · "))
        field("Microchip #", p.chip)
        field("Rabies tag #", p.rabies)
        field("Regular vet", p.contacts.first { $0.role == "Regular vet" }?.name)
        field("Preferred ER", p.contacts.first { $0.role == "Preferred ER" }?.name?.components(separatedBy: "—").first)
        return max(y, 142)
    }

    func render() -> Data {
        let rows = profile.vaccines.filter { $0.cadence == nil }
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            func beginPage() -> CGFloat {
                context.beginPage()
                label("KAREYSHAREY", 36, 26, 200, size: 10, weight: .bold, color: teal)
                let generated = ERDate.formatted(ERDate.iso(date))
                label("Generated \(generated)  ·  kshare.net", 253, 26, 323, size: 10, color: muted, aligned: .right)
                let y = identity() + 15
                label("Vaccination certificate — \(profile.name)", 36, y, 540, size: 17, weight: .bold, height: 24)
                teal.setFill()
                UIBezierPath(roundedRect: CGRect(x: 36, y: y + 32, width: 540, height: 28), cornerRadius: 5).fill()
                for (x, title) in zip([CGFloat(43), 212, 357, 475], ["Vaccine", "Last given", "Next due", "Status"]) {
                    label(title, x, y + 39, 110, weight: .semibold, color: .white)
                }
                let snapshot = profile.fetchedAt.formatted(date: .abbreviated, time: .shortened)
                label("Records as of \(snapshot)", 36, 753, 540, size: 10, color: muted)
                return y + 60
            }
            var y = beginPage()
            if rows.isEmpty { label("No vaccination records available.", 43, y + 12, 490, color: muted) }
            for row in rows {
                if y + 36 > 733 { y = beginPage() }
                label(row.name, 43, y + 10, 165, weight: .semibold)
                let given = ERDate.formatted(row.given)
                label(given, 212, y + (row.inferred ? 3 : 10), 141)
                if row.inferred { label("(assumed)", 212, y + 18, 141, size: 10, color: muted) }
                label(ERDate.formatted(row.due), 357, y + 10, 106)
                badge(row.status(on: date), at: y)
                y += 36
                rule.setFill()
                UIBezierPath(rect: CGRect(x: 36, y: y - 1, width: 540, height: 0.7)).fill()
            }
        }
    }
}
