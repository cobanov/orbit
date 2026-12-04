import Foundation
import simd
import Testing
@testable import Orbit

/// Importing copies and deletes files, so its mistakes cost the user data.
@MainActor
struct LibraryTests {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let library: Library

    init() {
        library = Library(root: base.appendingPathComponent("Models"), thumbnails: base.appendingPathComponent("Thumbnails"))
    }

    private func write(_ text: String, to path: String) throws -> URL {
        let url = base.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func reopeningAnEditedExportShowsTheNewFile() async throws {
        // Same name, same number of bytes, new content: a re-export after moving one vertex.
        let item = try await library.importFile(try write("version-A", to: "export/chair.glb"))
        let again = try await library.importFile(try write("version-B", to: "export/chair.glb"))
        #expect(again.id == item.id)
        #expect(library.items.count == 1)
        #expect(try String(contentsOf: library.source(again).url, encoding: .utf8) == "version-B")
    }

    @Test func aFileInAnotherInboxIsNotDeleted() async throws {
        // iCloud Drive/Documents/Inbox on a Mac that syncs its Documents folder.
        let original = try write("model", to: "iCloud/Documents/Inbox/robot.glb")
        _ = try await library.importFile(original)
        #expect(FileManager.default.fileExists(atPath: original.path))
    }

    @Test func aGltfWithSeparateFilesIsRefused() async throws {
        let gltf = try write(#"{"asset":{"version":"2.0"},"buffers":[{"uri":"scene.bin","byteLength":4}]}"#,
                             to: "sketchfab/scene.gltf")
        await #expect(throws: ImportError.self) { try await library.importFile(gltf) }
        #expect(library.items.isEmpty)
    }
}

/// The bundled robot, framed for an iPhone in portrait with the animation bar showing: all of it must land inside the
/// free band of the view.
@MainActor
@Test func sampleFitsTheFreePartOfTheView() async throws {
    let url = try #require(Bundle.main.url(forResource: "Robot", withExtension: "glb"))
    let model = try await ModelLoader.load(url) { _ in }
    let fov: Float = 32 * .pi / 180, aspect: Float = 440.0 / 956.0, band: Float = 0.7, lift: Float = 0.1
    var camera = OrbitCamera()
    camera.frame(model.extent, aspect: aspect, fovY: fov, band: band, lift: lift)

    let back = simd_normalize(camera.position - camera.pose.target)
    let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), back))
    let up = simd_cross(back, right)
    let half = tan(fov / 2)
    var widest: Float = 0, highest: Float = -.infinity, lowest: Float = .infinity
    for point in model.extent.points {
        let q = point - camera.position
        let depth = -simd_dot(q, back)
        widest = max(widest, abs(simd_dot(q, right) / depth / (half * aspect)))   // 1 = the view's side edge
        let y = simd_dot(q, up) / depth / half                                       // 1 = the view's top edge
        highest = max(highest, y)
        lowest = min(lowest, y)
    }
    #expect(!model.extent.points.isEmpty)
    #expect(widest <= 1)
    #expect(highest <= lift + band)
    #expect(lowest >= lift - band)
}

/// Ticking clips builds the run in file order; taking out the one playing moves on, and the last one stays.
@MainActor
@Test func chosenClipsPlayInFileOrder() async throws {
    let viewer = ViewerModel()
    await viewer.load(.sample)
    defer { viewer.stop() }
    try #require(viewer.clips.count == 3)
    #expect(viewer.queue == [0])

    viewer.toggle(2)
    viewer.toggle(1)
    #expect(viewer.queue == [0, 1, 2])
    #expect(viewer.clipIndex == 0)

    // The timeline runs across all three: half a second into the second clip.
    let first = viewer.clips[0].duration
    #expect(abs(viewer.runDuration - viewer.clips.reduce(0) { $0 + $1.duration }) < 1e-9)
    viewer.seekRun(first + 0.5)
    #expect(viewer.clipIndex == 1)
    #expect(abs(viewer.time - 0.5) < 1e-9)
    #expect(abs(viewer.runTime - (first + 0.5)) < 1e-9)
    viewer.seekRun(0)

    viewer.toggle(0)
    #expect(viewer.queue == [1, 2])
    #expect(viewer.clipIndex == 1)

    viewer.toggle(2)
    viewer.toggle(1)
    #expect(viewer.queue == [1])

    viewer.select(2)
    #expect(viewer.queue == [2])
    #expect(viewer.clipIndex == 2)

    viewer.selectAll()
    #expect(viewer.queue == [0, 1, 2])
    viewer.clearAll()
    #expect(viewer.queue == [2])
    #expect(viewer.clipIndex == 2)
}
