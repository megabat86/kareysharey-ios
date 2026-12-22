import SwiftUI
import ImageIO
import UIKit

@MainActor
struct NativeFactoryView: View {
    @EnvironmentObject private var session: Session

    var body: some View {
        Screen("Factory") {
            if let token = session.token {
                FactoryGallery(token: token)
                    .id(session.screenID)
            }
        }
    }
}

@MainActor
struct FactoryGallery: View {
    var onPick: ((FactoryPhoto) -> Void)? = nil
    let token: String
    @EnvironmentObject private var session: Session
    @State private var archive = FactoryArchive()
    @State private var photos: [FactoryPhoto]?
    @State private var results: [FactoryPhoto] = []
    @State private var filter = FactoryFilter()
    @State private var viewing: FactorySelection?
    @State private var message: String?
    @State private var loading = false
    @State private var revision = UUID()

    var body: some View {
        VStack(spacing: 8) {
            if photos != nil {
                HStack {
                    Text("\(results.count.formatted()) photos")
                        .font(.subheadline.bold()).foregroundStyle(Theme.ink)
                    Spacer()
                    Button { filter.favorites.toggle() } label: {
                        Image(systemName: filter.favorites ? "heart.fill" : "heart")
                            .foregroundStyle(filter.favorites ? Theme.alert : Theme.blue)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(filter.favorites ? "Show all photos" : "Show favorites")
                    Menu {
                        Picker("Sort photos", selection: $filter.sort) {
                            ForEach(FactoryFilter.Sort.allCases, id: \.self) { sort in
                                Text(sort.rawValue).tag(sort)
                            }
                        }
                    } label: {
                        Label(filter.sort.rawValue, systemImage: "arrow.up.arrow.down")
                            .font(.subheadline)
                    }
                }
                .padding(.horizontal)
            }

            if let message {
                ContentUnavailableView {
                    Label("Photos unavailable", systemImage: "photo.on.rectangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try again") { Task { await reload() } }
                }
            } else if photos == nil {
                ProgressView("Loading photos…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                tiles
            }
        }
        .accessibilityIdentifier("kareysharey.factory.photo.gallery")
        .searchable(text: $filter.query, prompt: "Date, place, scene or notes")
        .task { if photos == nil { await reload() } }
        .task(id: filter) {
            let current = filter, generation = revision
            guard let photos else { return }
            if !current.query.isEmpty { try? await Task.sleep(nanoseconds: 160_000_000) }
            guard !Task.isCancelled else { return }
            let matches = await current.apply(to: photos)
            guard !Task.isCancelled, revision == generation else { return }
            results = matches
        }
        .fullScreenCover(item: $viewing) { choice in
            FactoryViewer(archive: archive, photos: choice.photos, start: choice.index, pet: session.petName ?? "")
        }
    }

    private var tiles: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 3)], spacing: 3) {
                ForEach(results) { photo in
                    Button {
                        if let onPick {
                            onPick(photo)
                        } else if let index = results.firstIndex(where: { $0.id == photo.id }) {
                            viewing = FactorySelection(photos: results, index: index)
                        }
                    } label: {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { FactoryImage(archive: archive, photo: photo, tile: true) }
                            .clipped()
                            .overlay(alignment: .bottomTrailing) {
                                if photo.favorite {
                                    Image(systemName: "heart.fill").foregroundStyle(.white)
                                        .shadow(radius: 3).padding(6)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(photo.caption.isEmpty ? photo.filename : photo.caption)
                }
            }
            .padding(.horizontal, 6)
        }
        .id(revision)
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if results.isEmpty {
                if photos?.isEmpty == true {
                    ContentUnavailableView("No photos yet", systemImage: "photo")
                } else {
                    ContentUnavailableView {
                        Label("No matching photos", systemImage: "magnifyingglass")
                    } description: {
                        Text("Try another date, place or keyword.")
                    } actions: {
                        Button("Clear filters") { filter = FactoryFilter() }
                    }
                }
            }
        }
        .refreshable { await reload() }
    }

    private func reload() async {
        guard !loading, session.token == token else { return }
        loading = true
        defer { loading = false }
        message = nil
        do {
            let list = try await archive.photos(token: token)
            try Task.checkCancellation()
            guard session.token == token else { return }
            var requested = filter
            var next = await requested.apply(to: list)
            while requested != filter {
                try Task.checkCancellation()
                requested = filter
                next = await requested.apply(to: list)
            }
            try Task.checkCancellation()
            guard session.token == token else { return }
            revision = UUID()
            photos = list
            results = next
        } catch {
            guard !Task.isCancelled, session.token == token else { return }
            photos = nil
            results = []
            viewing = nil
            switch error {
            case KareyAPIError.unauthorized:
                session.forget()
            case FactoryError.noArchive:
                message = "This pet doesn’t have a linked Factory archive."
            default:
                message = "Couldn’t load the photo archive. Check your connection and try again."
            }
        }
    }
}

private struct FactorySelection: Identifiable {
    let id = UUID()
    let photos: [FactoryPhoto]
    let index: Int
}

struct FactoryImage: View {
    let archive: FactoryArchive
    let photo: FactoryPhoto
    let tile: Bool
    var fillFrame = false
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if tile { Theme.line }
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: (tile || fillFrame) ? .fill : .fit)
            } else if failed {
                if tile {
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Theme.sub)
                } else {
                    Button("Retry photo") { attempt += 1 }.buttonStyle(.bordered)
                }
            } else {
                ProgressView().tint(tile ? Theme.sub : Color.white)
            }
        }
        .task(id: attempt) {
            failed = false
            if let preview = try? await decoded(photo.preview, preview: true), !Task.isCancelled {
                image = preview
            }
            if !tile, !Task.isCancelled, let url = photo.detail,
               let large = try? await decoded(url, preview: false), !Task.isCancelled {
                image = large
            }
            if !Task.isCancelled { failed = image == nil }
        }
        .onDisappear { image = nil }
    }

    private func decoded(_ url: URL, preview: Bool) async throws -> UIImage {
        let bytes = try await archive.imageData(url, preview: preview)
        let bound = tile ? 420 : 2560
        let result = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
            let settings: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: bound,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, settings as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        guard let result else { throw FactoryError.unavailable }
        return result
    }
}

@MainActor
struct FactoryViewer: View {
    let archive: FactoryArchive
    let photos: [FactoryPhoto]
    let pet: String
    @State private var index: Int
    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var anchor = CGSize.zero
    @Environment(\.dismiss) private var dismiss

    init(archive: FactoryArchive, photos: [FactoryPhoto], start: Int, pet: String) {
        self.pet = pet
        self.archive = archive
        self.photos = photos
        _index = State(initialValue: start)
    }

    private var photo: FactoryPhoto { photos[index] }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("\(index + 1) of \(photos.count)").font(.subheadline.monospacedDigit())
                Spacer()
                Button("Done") { dismiss() }.fontWeight(.bold)
            }
            .padding(.horizontal)
            GeometryReader { frame in
                FactoryImage(archive: archive, photo: photo, tile: false)
                    .id(photo.id)
                    .frame(width: frame.size.width, height: frame.size.height)
                    .scaleEffect(zoom).offset(offset)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        zoom = zoom == 1 ? 2.5 : 1
                        anchor = .zero
                        offset = .zero
                    }
                    .gesture(drag(in: frame.size))
            }
            .clipped()
            if !photo.note.isEmpty {
                FactoryCaptionLine(photo: photo, pet: pet).id(photo.id)
            }
            HStack {
                Button { move(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Previous photo").disabled(index == 0)
                VStack(spacing: 3) {
                    Text(photo.displayName).font(.subheadline.weight(.semibold))
                        .lineLimit(1).truncationMode(.middle)
                    Text([photo.date.isEmpty ? "Date unavailable" : photo.date, photo.place, photo.scene]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote).lineLimit(2)
                    let specs = [photo.dimensions, photo.fileSize].compactMap { $0 }
                    if !specs.isEmpty { Text(specs.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                Button { move(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Next photo").disabled(index + 1 == photos.count)
            }
            .padding(.horizontal, 8)
            FactoryPhotoActions(archive: archive, photo: photo).id(photo.id)
        }
        .foregroundStyle(Color.white)
        .tint(.white)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private func move(_ delta: Int) {
        guard photos.indices.contains(index + delta) else { return }
        zoom = 1
        offset = .zero
        anchor = .zero
        index += delta
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                guard zoom > 1 else { return }
                let x = size.width * (zoom - 1) / 2
                let y = size.height * (zoom - 1) / 2
                offset = CGSize(width: min(x, max(-x, anchor.width + value.translation.width)),
                                height: min(y, max(-y, anchor.height + value.translation.height)))
            }
            .onEnded { value in
                anchor = offset
                guard zoom == 1, abs(value.translation.width) > 45,
                      abs(value.translation.width) > abs(value.translation.height) else { return }
                move(value.translation.width < 0 ? 1 : -1)
            }
    }
}

/// Separate identity per photo prevents late captions from following a swipe.
private struct FactoryCaptionLine: View {
    let photo: FactoryPhoto
    let pet: String
    @State private var line: String?
    @State private var showNotes = false

    var body: some View {
        Button { showNotes = true } label: {
            HStack(spacing: 12) {
                Text(line ?? photo.note)
                    .font(.callout).multilineTextAlignment(.leading)
                    .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "text.quote").font(.title3).accessibilityHidden(true)
            }
            .padding(.horizontal).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Show the full original photo notes")
        .task(id: photo.id) {
            // Do not start the on-device model while paging through photographs.
            line = FactoryCaption.sentence(photo.note, pet: pet)
            do { try await Task.sleep(nanoseconds: 400_000_000) } catch { return }
            let result = await FactoryCaption.describe(photo.note, pet: pet)
            if !Task.isCancelled { line = result }
        }
        .sheet(isPresented: $showNotes) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let line { Text(line).font(.headline) }
                        Text("Original notes").font(.subheadline.bold()).foregroundStyle(.secondary)
                        Text(photo.note)
                        Text(photo.caption).font(.footnote).foregroundStyle(.secondary)
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .navigationTitle("Photo notes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showNotes = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}
