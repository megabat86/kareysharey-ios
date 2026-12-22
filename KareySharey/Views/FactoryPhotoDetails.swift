import SwiftUI
import ImageIO
import Photos
import UniformTypeIdentifiers
import UIKit

/// The visible image can be a thumbnail or a JPEG display copy. Export only
/// the selected resource's bytes, independent of zoom, cropping and paging.
private struct FactoryFile: FileDocument {
    static var readableContentTypes: [UTType] { [.image] }
    let bytes: Data
    let type: UTType
    let info: [String: String]

    init(_ bytes: Data) throws {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source),
              let kind = UTType(identifier as String), kind.conforms(to: .image),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { throw FactoryError.unavailable }
        self.bytes = bytes
        type = kind
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        var fields: [String: String] = [:]
        if let taken = exif[kCGImagePropertyExifDateTimeOriginal] as? String, taken.count >= 10 {
            fields["Captured"] = taken.prefix(10).replacingOccurrences(of: ":", with: "-") + String(taken.dropFirst(10))
        }
        fields["Camera"] = tiff[kCGImagePropertyTIFFModel] as? String
        fields["Lens"] = exif[kCGImagePropertyExifLensModel] as? String
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first {
            fields["ISO"] = iso.stringValue
        }
        if let aperture = exif[kCGImagePropertyExifFNumber] as? NSNumber { fields["Aperture"] = "ƒ/" + aperture.stringValue }
        if let value = exif[kCGImagePropertyExifFocalLength] as? NSNumber { fields["Focal length"] = value.stringValue + " mm" }
        if let w = properties[kCGImagePropertyPixelWidth] as? Int, let h = properties[kCGImagePropertyPixelHeight] as? Int {
            fields["Pixels"] = "\(w) × \(h) px"
        }
        info = fields
    }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        try self.init(bytes)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

/// Scope each operation to one photo. Changing photos cancels pending work.
@MainActor
struct FactoryPhotoActions: View {
    let archive: FactoryArchive
    let photo: FactoryPhoto
    @EnvironmentObject private var session: Session
    @State private var action: Action?
    @State private var file: FactoryFile?
    @State private var exporting = false
    @State private var message: String?
    @State private var showDetails = false

    private enum Action: Equatable { case photos, files, inspect }
    private var previewOnly: Bool { photo.original == nil }
    private var target: URL { photo.directURL }
    private var name: String { previewOnly ? "Preview-\(photo.id).jpg" : target.lastPathComponent }
    private var canSave: Bool { previewOnly || photo.isStill }

    var body: some View {
        HStack(spacing: 16) {
            Button { showDetails = true } label: {
                Label("Info", systemImage: "info.circle")
            }
            Spacer()
            Link(destination: photo.browserURL) {
                Label("Web", systemImage: "safari")
            }
            .accessibilityLabel("Open this photo on the web")
            Spacer()
            if action != nil || exporting {
                ProgressView().tint(.white)
            } else {
                Menu {
                    if canSave {
                        Button { action = .photos } label: {
                            Label(previewOnly ? "Save preview to Photos" : "Save original to Photos", systemImage: "photo")
                        }
                        Button { action = .files } label: {
                            Label(previewOnly ? "Save preview to Files" : "Save original to Files", systemImage: "folder")
                        }
                    }
                    Button {
                        UIPasteboard.general.url = target
                        message = "Link copied."
                    } label: {
                        Label(previewOnly ? "Copy preview link" : "Copy original link", systemImage: "link")
                    }
                    ShareLink(item: target) { Label("Share link", systemImage: "square.and.arrow.up") }
                } label: {
                    Label(canSave ? "Save" : "Share", systemImage: "square.and.arrow.down")
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 44)
        .padding(.horizontal, 22)
        .sheet(isPresented: $showDetails) { details }
        .fileExporter(isPresented: $exporting, document: file, contentType: file?.type ?? .image,
                      defaultFilename: name) { result in
            switch result {
            case .success: message = "Saved to Files."
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled { message = "Couldn’t save this file." }
            }
        }
        .alert("Factory", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
        .task(id: action) {
            guard let action, !session.locked, session.signedIn else { return }
            let screen = session.screenID
            defer { self.action = nil }
            do {
                let item: FactoryFile
                if let file { item = file }
                else {
                    let bytes = try await archive.imageData(target, preview: previewOnly)
                    try Task.checkCancellation()
                    if !previewOnly, let size = photo.byteCount, Int64(bytes.count) != size {
                        throw FactoryError.unavailable
                    }
                    item = try await Task.detached(priority: .userInitiated) { try FactoryFile(bytes) }.value
                }
                guard screen == session.screenID, !session.locked, !Task.isCancelled else { return }
                file = item
                switch action {
                case .inspect: break
                case .files: exporting = true
                case .photos:
                    let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    guard screen == session.screenID, !session.locked, !Task.isCancelled else { return }
                    guard permission == .authorized || permission == .limited else {
                        message = "Allow KareySharey to add photos in Settings or choose Save to Files."
                        return
                    }
                    let filename = name
                    try await PHPhotoLibrary.shared().performChanges {
                        let creation = PHAssetCreationRequest.forAsset()
                        let options = PHAssetResourceCreationOptions()
                        options.originalFilename = filename
                        creation.addResource(with: .photo, data: item.bytes, options: options)
                    }
                    message = previewOnly ? "Preview saved to Photos." : "Original saved to Photos."
                }
            } catch {
                guard !Task.isCancelled else { return }
                if action == .inspect { inspectionFailed = true }
                else { message = "Couldn’t save this photo. Open the web link to check the file or try again." }
            }
        }
    }

    @State private var inspectionFailed = false

    private var details: some View {
        NavigationStack {
            List {
                Section("Photo") {
                    Text(photo.displayName).font(.headline).textSelection(.enabled)
                    LabeledContent("Factory ID", value: String(photo.id))
                    LabeledContent("Taken", value: photo.date.isEmpty ? file?.info["Captured"] ?? "Date unavailable" : photo.date)
                    LabeledContent("Dimensions", value: photo.dimensions ?? file?.info["Pixels"] ?? "Unknown")
                    LabeledContent("File size", value: photo.fileSize ?? file.map {
                        ByteCountFormatter.string(fromByteCount: Int64($0.bytes.count), countStyle: .file)
                    } ?? "Unknown")
                    if let count = photo.byteCount { LabeledContent("Bytes", value: count.formatted()) }
                    LabeledContent("Favorite", value: photo.favorite ? "Yes" : "No")
                    if previewOnly { Text("Only a preview is available.").foregroundStyle(.secondary) }
                }
                Section("Links") {
                    Link("Open this photo on the web", destination: photo.browserURL)
                    if target != photo.browserURL { Link("Open original file", destination: target) }
                    ShareLink(item: target) { Label("Share direct link", systemImage: "square.and.arrow.up") }
                    Text(target.absoluteString).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    Link("Browse The Factory", destination: URL(string: "https://feralpete.stinky-pete.com/#browse")!)
                }
                if !photo.note.isEmpty {
                    Section("Original notes") { Text(photo.note).textSelection(.enabled) }
                }
                Section("Archive") {
                    if !photo.place.isEmpty {
                        LabeledContent(photo.place == photo.approximateCity && photo.coordinates == nil ? "Estimated city" : "Place",
                                       value: photo.place)
                    }
                    if let coords = photo.coordinates {
                        LabeledContent("Coordinates", value: coords).textSelection(.enabled)
                    }
                    if !photo.people.isEmpty { LabeledContent("People", value: photo.people) }
                    if !photo.genre.isEmpty { LabeledContent("Category", value: photo.genre) }
                    if !photo.scene.isEmpty { LabeledContent("Scene", value: photo.scene) }
                    if let sun = photo.sunElevation { LabeledContent("Estimated sun elevation", value: "\(Int(sun))°") }
                }
                if photo.isStill {
                    Section("Original file") {
                        if let file {
                            ForEach(file.info.keys.sorted(), id: \.self) { key in
                                LabeledContent(key, value: file.info[key] ?? "")
                            }
                            if file.info["Captured"] == nil { Text("No capture date embedded in this file.").foregroundStyle(.secondary) }
                        } else if action != nil {
                            ProgressView("Reading metadata…")
                        } else {
                            if inspectionFailed { Text("The original file couldn’t be read.").foregroundStyle(.secondary) }
                            Button("Read camera metadata") { action = .inspect }
                        }
                    }
                }
                if !photo.ratings.isEmpty {
                    Section("Factory scores") {
                        ForEach(photo.ratings.keys.sorted(), id: \.self) { key in
                            if let score = photo.ratings[key] { LabeledContent(key, value: score.formatted()) }
                        }
                    }
                }
            }
            .navigationTitle("Photo details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showDetails = false } } }
            .onAppear {
                if photo.isStill, file == nil, action == nil, let size = photo.byteCount,
                   size <= 18_000_000, !inspectionFailed { action = .inspect }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
