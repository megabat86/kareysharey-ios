import SwiftUI
import PDFKit
import MessageUI
import UniformTypeIdentifiers

/// Only a user action in the system Mail, Files or Share sheet releases a copy.
struct DoseExportView: View {
    let pet: Pet
    let doses: [Dose]
    let allDoses: [Dose]
    let start: Date
    let end: Date
    let fetchedAt: Date

    @Environment(\.dismiss) private var dismiss
    @State private var file: DosePDFFile?
    @State private var document: PDFDocument?
    @State private var recipient = ""
    @State private var saving = false
    @State private var emailing = false
    @State private var status: String?
    @State private var canMail = MFMailComposeViewController.canSendMail()

    private var address: String { recipient.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filename: String {
        let day = end.formatted(.iso8601.year().month().day())
        return "Dose-history-\(day).pdf"
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if let file, let document {
                    DosePDFPreview(document: document)
                        .frame(minHeight: 120)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel("Dose history PDF, \(document.pageCount) pages")
                    HStack {
                        Button { saving = true } label: {
                            Label("Save to Files", systemImage: "folder")
                        }
                        Spacer()
                        ShareLink(item: file, preview: SharePreview(filename)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                    .buttonStyle(.bordered)
                    if canMail {
                        TextField("Recipient email (optional)", text: $recipient)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.emailAddress)
                            .textContentType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            if MFMailComposeViewController.canSendMail() { emailing = true }
                            else { canMail = false }
                        } label: {
                            Label("Review email", systemImage: "envelope")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(address.rangeOfCharacter(from: .controlCharacters) != nil)
                    } else {
                        Text("Use Share to open the PDF in your email app. Apple Mail isn’t configured.")
                            .font(.footnote)
                    }
                    Text("This PDF contains private records for \(pet.name). It’s created on this device. Check the recipient before sending.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if status == nil {
                    ProgressView("Preparing PDF…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let status { Text(status).font(.footnote.weight(.medium)) }
            }
            .padding()
            .navigationTitle("Export dose history")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .fileExporter(isPresented: $saving, document: file, contentType: .pdf,
                          defaultFilename: filename) { result in
                switch result {
                case .success: status = "PDF saved."
                case .failure: status = "Couldn’t save the PDF. Try another location."
                }
            }
            .sheet(isPresented: $emailing) {
                if let file {
                    DoseMailComposer(recipient: address, data: file.data, filename: filename) { result in
                        emailing = false
                        status = result
                    }
                    .ignoresSafeArea()
                }
            }
            .task {
                guard file == nil else { return }
                guard !doses.isEmpty else { status = "No recorded doses in this range."; return }
                let report = DoseReportPDF(pet: pet, doses: doses, allDoses: allDoses,
                                           start: start, end: end, fetchedAt: fetchedAt)
                let data = await Task.detached(priority: .userInitiated) { report.render() }.value
                guard !Task.isCancelled else { return }
                guard let preview = PDFDocument(data: data), preview.pageCount > 0 else {
                    status = "Couldn’t prepare the PDF. Try a shorter date range."
                    return
                }
                document = preview
                file = DosePDFFile(data: data, name: filename)
            }
        }
    }
}

private struct DosePDFFile: FileDocument, Transferable {
    let data: Data
    let name: String
    static var readableContentTypes: [UTType] { [.pdf] }
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { (file: Self) in file.data }
            .suggestedFileName { $0.name }
    }
    init(data: Data, name: String) { self.data = data; self.name = name }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
        name = configuration.file.preferredFilename ?? "Dose-history.pdf"
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct DosePDFPreview: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = document
        view.autoScales = true
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}

private struct DoseMailComposer: UIViewControllerRepresentable {
    let recipient: String
    let data: Data
    let filename: String
    let finished: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished) }
    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        if !recipient.isEmpty { mail.setToRecipients([recipient]) }
        mail.setSubject("Medication history")
        mail.setMessageBody("I’ve attached the dose history from KareySharey.", isHTML: false)
        mail.addAttachmentData(data, mimeType: "application/pdf", fileName: filename)
        return mail
    }
    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let finished: (String?) -> Void
        init(_ finished: @escaping (String?) -> Void) { self.finished = finished }
        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            switch result {
            case .sent: finished("Message submitted to Mail.")
            case .saved: finished("Draft saved in Mail.")
            case .cancelled: finished(nil)
            default: finished("Mail couldn’t send the message. Try Share.")
            }
        }
    }
}
