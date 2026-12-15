import Foundation
import UIKit
import UniformTypeIdentifiers

extension UTType {
    nonisolated static let glb = UTType(importedAs: "org.khronos.glb")
    nonisolated static let gltf = UTType(importedAs: "org.khronos.gltf")
    nonisolated static let obj = UTType(importedAs: "public.geometry-definition-format")
    nonisolated static let stl = UTType(importedAs: "public.standard-tesselated-geometry-format")
    /// Everything orbit opens.
    nonisolated static let extensions = ["glb","gltf","obj","stl","3mf","ply","usdz","step","stp","iges","igs","fbx","zip"]
    nonisolated static let extras = ["mtl","bin","png","jpg","jpeg","webp","ktx2","bmp"]
    nonisolated static let models: [UTType] = [.glb, .gltf, .obj, .stl, .zip, .usdz] + extensions.compactMap { UTType(filenameExtension: $0) }
    nonisolated static let selection = models + extras.compactMap { UTType(filenameExtension: $0) }
}

/// A local library file or a bundled sample.
struct ModelSource: Hashable, Identifiable {
    var id: URL { url }
    let url: URL
    let name: String
    let libraryID: UUID?
    var companions: [String] = []
}

/// The web and native galleries share a catalog and the same offline files.
struct DemoModel: Decodable, Identifiable {
    let name: String
    let file: String
    let thumbnail: String
    let detail: String
    var id: String { file }
    static let directory = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("dist", isDirectory: true)
    var source: ModelSource {
        ModelSource(url: Self.directory.appendingPathComponent(file), name: name, libraryID: nil)
    }

    static let all: [DemoModel] = {
        guard let url = Bundle.main.url(forResource: "samples", withExtension: "json", subdirectory: "dist"),
              let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([DemoModel].self, from: data) else { return [] }
        return items
    }()
}

struct ModelItem: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var fileName: String
    var size: Int64
    var openedAt: Date
    var companions: [String]?
}

nonisolated enum ImportError: LocalizedError {
    case separateFiles, selection

    var errorDescription: String? {
        switch self {
        case .separateFiles:
            String(localized: "Include the .bin and images with your glTF or open a ZIP.")
        case .selection:
            String(localized: "Select one model and its textures together, or open a ZIP.")
        }
    }
}

/// Every file opened in orbit is copied here, so it opens again in a tap even after the original moves.
@Observable final class Library {
    private(set) var items: [ModelItem] = []
    private var thumbnailVersion = 0

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let thumbnails: URL
    @ObservationIgnored private let indexURL: URL
    @ObservationIgnored private var decoded: [URL: UIImage] = [:]

    /// `root` and `thumbnails` are only passed by tests.
    init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("Models", isDirectory: true),
         thumbnails: URL = URL.cachesDirectory.appendingPathComponent("Thumbnails", isDirectory: true)) {
        self.root = root
        self.thumbnails = thumbnails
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
        ModelSource(url: fileURL(item), name: item.name, libraryID: item.id, companions: item.companions ?? [])
    }

    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func fileURL(_ item: ModelItem) -> URL { folder(item.id).appendingPathComponent(item.fileName) }

    // MARK: Importing

    private struct Staged: Sendable {
        let id: UUID
        let fileName: String
        let size: Int64
    }

    /// Copies a file the user picked or shared into the library and returns its entry. A file with the same name and
    /// size as one already there takes its place in the list: it may be a new export whose size didn't change, so the
    /// fresh copy replaces the old one rather than being thrown away.
    func importFile(_ url: URL, companions: [URL] = []) async throws -> ModelItem {
        guard UTType.extensions.contains(url.pathExtension.lowercased()),
              companions.count <= 255,
              companions.allSatisfy({ UTType.extras.contains($0.pathExtension.lowercased()) }) else { throw ImportError.selection }
        let staged = try await Self.stage(url, root: root, companions: companions)
        if companions.isEmpty, let index = items.firstIndex(where: { ($0.companions ?? []).isEmpty && $0.fileName == staged.fileName && $0.size == staged.size }) {
            let fresh = folder(staged.id).appendingPathComponent(staged.fileName)
            defer { try? FileManager.default.removeItem(at: folder(staged.id)) }
            _ = try FileManager.default.replaceItemAt(fileURL(items[index]), withItemAt: fresh)
            dropThumbnail(source(items[index]))
            items[index].openedAt = .now
            save()
            return items[index]
        }
        let name = (staged.fileName as NSString).deletingPathExtension
        let item = ModelItem(id: staged.id, name: name.isEmpty ? staged.fileName : name, fileName: staged.fileName,
                             size: staged.size, openedAt: .now, companions: companions.map(\.lastPathComponent))
        items.append(item)
        save()
        return item
    }

    @concurrent private nonisolated static func stage(_ url: URL, root: URL, companions: [URL]) async throws -> Staged {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let folder = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(url.lastPathComponent)
        do {
            for selected in [url] + companions {
                let extraAccess = selected != url && selected.startAccessingSecurityScopedResource()
                defer { if extraAccess { selected.stopAccessingSecurityScopedResource() } }
                var coordinationError: NSError?
                var copyError: Error?
                NSFileCoordinator().coordinate(readingItemAt: selected, options: .withoutChanges, error: &coordinationError) { readable in
                    do {
                        guard try readable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw ImportError.selection }
                        try FileManager.default.copyItem(at: readable, to: folder.appendingPathComponent(selected.lastPathComponent))
                    } catch { copyError = error }
                }
                if let failure = coordinationError ?? copyError { throw failure }
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        if companions.isEmpty, destination.pathExtension.lowercased() == "gltf", needsSeparateFiles(destination) {
            try? FileManager.default.removeItem(at: folder)
            throw ImportError.separateFiles
        }
        // "Open in…" from Mail and others drops a copy in our own Inbox; that copy is ours to tidy away. Only ours:
        // an Inbox folder elsewhere (iCloud Drive/Documents/Inbox, another app's) holds the user's files.
        let inbox = URL.documentsDirectory.appendingPathComponent("Inbox", isDirectory: true)
        if url.resolvingSymlinksInPath().path.hasPrefix(inbox.resolvingSymlinksInPath().path + "/") {
            try? FileManager.default.removeItem(at: url)
        }
        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return Staged(id: id, fileName: url.lastPathComponent, size: size)
    }

    /// Whether a .gltf points to buffers or images outside itself, which the copy doesn't bring along.
    private nonisolated static func needsSeparateFiles(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        let entries = ((json["buffers"] as? [[String: Any]]) ?? []) + ((json["images"] as? [[String: Any]]) ?? [])
        return entries.contains { entry in
            guard let uri = entry["uri"] as? String else { return false }
            return !uri.hasPrefix("data:")
        }
    }

    func touch(_ source: ModelSource) {
        guard let index = items.firstIndex(where: { $0.id == source.libraryID }) else { return }
        items[index].openedAt = .now
        save()
    }

    func remove(_ item: ModelItem) {
        deleteFiles(item)
        items.removeAll { $0.id == item.id }
        save()
    }

    func removeAll() {
        items.forEach(deleteFiles)
        items = []
        save()
    }

    private func deleteFiles(_ item: ModelItem) {
        try? FileManager.default.removeItem(at: folder(item.id))
        dropThumbnail(source(item))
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

    /// Decoded once and kept: the list asks for every visible row on every redraw.
    func thumbnail(for source: ModelSource) -> UIImage? {
        _ = thumbnailVersion
        let url = thumbnailURL(source)
        if let image = decoded[url] { return image }
        let image = UIImage(contentsOfFile: url.path)
        decoded[url] = image
        return image
    }

    private func dropThumbnail(_ source: ModelSource) {
        let url = thumbnailURL(source)
        try? FileManager.default.removeItem(at: url)
        decoded[url] = nil
        thumbnailVersion += 1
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
        let url = thumbnailURL(source)
        try? data.write(to: url, options: .atomic)
        decoded[url] = square
        thumbnailVersion += 1
    }
}

/// Where the app is: the home list, or one model open over it.
@Observable final class Router {
    var path: [ModelSource] = []
    var error: String?
    var importing = false
    /// The file picker and Settings, also asked for from the menu bar (⌘O, ⌘,) on a Mac or an iPad keyboard.
    var picking = false
    var showSettings = false

    /// A .glb, .gltf, .obj or .stl dragged onto the window. The system's copy lasts only while it is handed over, so it is
    /// copied first and imported from there.
    func open(dropped providers: [NSItemProvider], into library: Library) -> Bool {
        guard let provider = providers.first,
              let type = UTType.models.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) })
        else { return false }
        provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
            guard let url else { return }
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
                .appendingPathComponent(url.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: copy)
            } catch { return }
            Task { @MainActor in self.open(copy, into: library) }
        }
        return true
    }

    func open(_ urls: [URL], into library: Library) {
        guard let model = urls.first(where: { UTType.extensions.contains($0.pathExtension.lowercased()) }) else {
            error = ImportError.selection.localizedDescription
            return
        }
        open(model, into: library, companions: urls.filter { $0 != model })
    }

    func open(_ url: URL, into library: Library, companions: [URL] = []) {
        importing = true
        Task {
            defer { importing = false }
            do {
                let item = try await library.importFile(url, companions: companions)
                path = [library.source(item)]
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
