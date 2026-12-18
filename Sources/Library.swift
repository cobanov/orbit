import Foundation
import UIKit
import UniformTypeIdentifiers

extension UTType {
    nonisolated static let glb = UTType(importedAs: "org.khronos.glb")
    nonisolated static let gltf = UTType(importedAs: "org.khronos.gltf")
    nonisolated static let obj = UTType("public.geometry-definition-format") ?? UTType(importedAs: "public.geometry-definition-format")
    nonisolated static let stl = UTType("public.standard-tesselated-geometry-format") ?? UTType(importedAs: "public.standard-tesselated-geometry-format")
    /// Everything orbit opens.
    nonisolated static let extensions = ["glb","gltf","obj","stl","3mf","ply","drc","usdz","step","stp","iges","igs","fbx","zip"]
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

    // Inspect only the glTF manifest. A binary payload, texture or user label
    // containing the extension name must not change the renderer.
    @concurrent nonisolated static func usesDraco(_ url: URL) async -> Bool {
        let ext = url.pathExtension.lowercased()
        guard ext == "glb" || ext == "gltf",
              let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return false }
        let manifest: Data
        if ext == "glb" {
            guard data.count >= 20 else { return false }
            func word(_ offset: Int) -> UInt32 {
                data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
            }
            let length = Int(word(12))
            guard word(0) == 0x46546C67, word(4) == 2, Int(word(8)) == data.count,
                  word(16) == 0x4E4F534A, length <= data.count - 20 else { return false }
            manifest = data[20..<(20 + length)]
        } else {
            manifest = data
        }
        guard let info = try? JSONDecoder().decode(Manifest.self, from: manifest) else { return false }
        let draco = "KHR_draco_mesh_compression"
        return info.extensionsUsed?.contains(draco) == true || info.extensionsRequired?.contains(draco) == true
    }

    private nonisolated struct Manifest: Decodable {
        let extensionsUsed: [String]?
        let extensionsRequired: [String]?
    }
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
    var persistenceError: String?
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
        var keepStaged = false
        defer { if !keepStaged { try? FileManager.default.removeItem(at: folder(staged.id)) } }

        let item: ModelItem
        if companions.isEmpty, let index = items.firstIndex(where: {
            ($0.companions ?? []).isEmpty && $0.fileName == staged.fileName && $0.size == staged.size
        }) {
            var updated = items
            updated[index].openedAt = .now
            item = updated[index]
            // Only the timestamp changes in the index. Keep the previous export if the write fails.
            try writeIndex(updated)
            let fresh = folder(staged.id).appendingPathComponent(staged.fileName)
            _ = try FileManager.default.replaceItemAt(fileURL(item), withItemAt: fresh)
            items = updated
            dropThumbnail(source(item))
        } else {
            let name = (staged.fileName as NSString).deletingPathExtension
            item = ModelItem(id: staged.id, name: name.isEmpty ? staged.fileName : name, fileName: staged.fileName,
                             size: staged.size, openedAt: .now, companions: companions.map(\.lastPathComponent))
            try writeIndex(items + [item])
            keepStaged = true
            items.append(item)
        }
        // Only the app's own Inbox copy can be discarded, and only after a successful import.
        let inbox = URL.documentsDirectory.appendingPathComponent("Inbox", isDirectory: true)
        if url.resolvingSymlinksInPath().path.hasPrefix(inbox.resolvingSymlinksInPath().path + "/") {
            try? FileManager.default.removeItem(at: url)
        }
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
        var updated = items
        updated[index].openedAt = .now
        do {
            try writeIndex(updated)
            items = updated
        } catch { persistenceError = error.localizedDescription }
    }

    func remove(_ item: ModelItem) { removeFiles([item]) }
    func removeAll() { removeFiles(items) }

    private func removeFiles(_ targets: [ModelItem]) {
        do {
            for item in targets {
                let dir = folder(item.id)
                if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
                dropThumbnail(source(item))
                items.removeAll { $0.id == item.id }
            }
            try writeIndex(items)
        } catch { persistenceError = error.localizedDescription }
    }

    private func writeIndex(_ updated: [ModelItem]) throws {
        try JSONEncoder().encode(updated).write(to: indexURL, options: .atomic)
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

    private var requestID = 0

    // Provider URLs expire when the callback returns. Keep all files together until import finishes.
    func open(dropped providers: [NSItemProvider], into library: Library) -> Bool {
        guard !providers.isEmpty else { return false }
        let files = providers.compactMap { provider -> (NSItemProvider, String)? in
            guard let type = UTType.selection.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) })
            else { return nil }
            return (provider, type.identifier)
        }
        guard !files.isEmpty else { return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        startImport(into: library, temporary: folder) {
            guard files.count <= 256 else { throw ImportError.selection }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            var urls: [URL] = []
            for (provider, type) in files {
                let copy: URL = try await withCheckedThrowingContinuation { continuation in
                    provider.loadFileRepresentation(forTypeIdentifier: type) { original, error in
                        do {
                            guard let original else { throw error ?? ImportError.selection }
                            let url = folder.appendingPathComponent(original.lastPathComponent)
                            try FileManager.default.copyItem(at: original, to: url)
                            continuation.resume(returning: url)
                        } catch { continuation.resume(throwing: error) }
                    }
                }
                urls.append(copy)
            }
            return urls
        }
        return true
    }

    func open(_ urls: [URL], into library: Library) {
        startImport(into: library) { urls }
    }

    func open(_ url: URL, into library: Library) {
        open([url], into: library)
    }

    @discardableResult
    func startImport(into library: Library, temporary: URL? = nil,
                     files: @escaping @MainActor () async throws -> [URL]) -> Task<Void, Never> {
        requestID += 1
        let request = requestID
        importing = true
        error = nil
        return Task {
            defer {
                if let temporary { try? FileManager.default.removeItem(at: temporary) }
                if request == requestID { importing = false }
            }
            do {
                let urls = try await files()
                guard request == requestID else { return }
                guard let model = urls.first(where: { UTType.extensions.contains($0.pathExtension.lowercased()) })
                else { throw ImportError.selection }
                let item = try await library.importFile(model, companions: urls.filter { $0 != model })
                if request == requestID { path = [library.source(item)] }
            } catch {
                if request == requestID { self.error = error.localizedDescription }
            }
        }
    }
}
