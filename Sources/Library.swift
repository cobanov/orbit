import Foundation
import UIKit
import UniformTypeIdentifiers

extension UTType {
    nonisolated static let glb = UTType(importedAs: "org.khronos.glb")
    nonisolated static let gltf = UTType(importedAs: "org.khronos.gltf")
}

/// A file the viewer can show: a copy in the library, or the bundled sample.
struct ModelSource: Hashable, Identifiable {
    var id: URL { url }
    let url: URL
    let name: String
    let libraryID: UUID?

    static let sample = ModelSource(
        url: Bundle.main.url(forResource: "Fox", withExtension: "glb") ?? URL(fileURLWithPath: "/"),
        name: "Fox", libraryID: nil)
}

struct ModelItem: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var fileName: String
    var size: Int64
    var addedAt: Date
    var openedAt: Date
}

/// Every file opened in orbit is copied here, so it opens again in a tap even after the original moves.
@Observable final class Library {
    private(set) var items: [ModelItem] = []
    private var thumbnailVersion = 0

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let thumbnails: URL
    @ObservationIgnored private let indexURL: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("Models", isDirectory: true)
        thumbnails = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Thumbnails", isDirectory: true)
        indexURL = root.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: thumbnails, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let saved = try? JSONDecoder().decode([ModelItem].self, from: data) {
            items = saved.filter { FileManager.default.fileExists(atPath: fileURL($0).path) }
        }
    }

    var recent: [ModelItem] { items.sorted { $0.openedAt > $1.openedAt } }

    func source(_ item: ModelItem) -> ModelSource {
        ModelSource(url: fileURL(item), name: item.name, libraryID: item.id)
    }

    func item(for source: ModelSource) -> ModelItem? {
        items.first { $0.id == source.libraryID }
    }

    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func fileURL(_ item: ModelItem) -> URL { folder(item.id).appendingPathComponent(item.fileName) }

    // MARK: Importing

    private struct Staged: Sendable {
        let id: UUID
        let fileName: String
        let size: Int64
    }

    /// Copies a file the user picked or shared into the library and returns its entry; opening the same file again
    /// returns the copy made the first time.
    func importFile(_ url: URL) async throws -> ModelItem {
        let staged = try await Self.stage(url, root: root)
        if let index = items.firstIndex(where: { $0.fileName == staged.fileName && $0.size == staged.size }) {
            try? FileManager.default.removeItem(at: folder(staged.id))
            items[index].openedAt = .now
            save()
            return items[index]
        }
        let name = (staged.fileName as NSString).deletingPathExtension
        let item = ModelItem(id: staged.id, name: name.isEmpty ? staged.fileName : name, fileName: staged.fileName,
                             size: staged.size, addedAt: .now, openedAt: .now)
        items.append(item)
        save()
        return item
    }

    @concurrent private nonisolated static func stage(_ url: URL, root: URL) async throws -> Staged {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(url.lastPathComponent)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readable in
            do {
                try FileManager.default.copyItem(at: readable, to: destination)
            } catch {
                copyError = error
            }
        }
        if let failure = coordinationError ?? copyError {
            try? FileManager.default.removeItem(at: folder)
            throw failure
        }
        // "Open in…" from Mail and others drops a copy in our Inbox; it is ours to tidy away.
        if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return Staged(id: id, fileName: url.lastPathComponent, size: size)
    }

    func touch(_ source: ModelSource) {
        guard let index = items.firstIndex(where: { $0.id == source.libraryID }) else { return }
        items[index].openedAt = .now
        save()
    }

    func remove(_ item: ModelItem) {
        try? FileManager.default.removeItem(at: folder(item.id))
        try? FileManager.default.removeItem(at: thumbnailURL(source(item)))
        items.removeAll { $0.id == item.id }
        save()
    }

    func removeAll() {
        for item in items { remove(item) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    // MARK: Thumbnails

    private func thumbnailURL(_ source: ModelSource) -> URL {
        let key = source.libraryID?.uuidString ?? "sample-\(source.name)"
        return thumbnails.appendingPathComponent("\(key).jpg")
    }

    func thumbnail(for source: ModelSource) -> UIImage? {
        _ = thumbnailVersion
        return UIImage(contentsOfFile: thumbnailURL(source).path)
    }

    func saveThumbnail(_ image: UIImage, for source: ModelSource) {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return }
        let crop = CGRect(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2 - side * 0.04,
                          width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let square = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240), format: format).image { _ in
            image.draw(in: CGRect(x: -crop.minX * 240 / side, y: -crop.minY * 240 / side,
                                  width: image.size.width * 240 / side, height: image.size.height * 240 / side))
        }
        guard let data = square.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: thumbnailURL(source), options: .atomic)
        thumbnailVersion += 1
    }
}

/// Where the app is: the home list, or one model open over it.
@Observable final class Router {
    var path: [ModelSource] = []
    var error: String?
    var importing = false

    func open(_ url: URL, into library: Library) {
        importing = true
        Task {
            defer { importing = false }
            do {
                let item = try await library.importFile(url)
                path = [library.source(item)]
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
