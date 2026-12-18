import UniformTypeIdentifiers
import SceneKit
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

    @Test func indexFailureLeavesNoInvisibleCopy() async throws {
        let root = base.appendingPathComponent("Models")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("index.json"), withIntermediateDirectories: true)
        let url = try write("payload", to: "source/test.glb")
        await #expect(throws: (any Error).self) { try await library.importFile(url) }
        #expect(library.items.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["index.json"])
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func delayedImportCannotStealFocus() async throws {
        let router = Router()
        let old = try write("slow", to: "source/old.glb")
        let new = try write("fast", to: "source/new.glb")
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let first = router.startImport(into: library) {
            for await _ in stream { break }
            return [old]
        }
        await router.startImport(into: library) { [new] }.value
        continuation.finish()
        await first.value
        #expect(router.path.last?.name == "new")
        #expect(!router.importing)
        #expect(router.error == nil)
    }

    @Test func dropIncludesMaterialsAndTextures() async throws {
        let model = try write("mtllib part.mtl", to: "source/part.obj")
        let paint = try write("map_Kd body.png", to: "source/part.mtl")
        let texture = try write("pixels", to: "source/body.png")
        for urls in [[model, paint, texture], [texture, paint, model]] {
            let router = Router()
            let providers = try urls.map { url in
                let type = try #require(UTType(filenameExtension: url.pathExtension))
                let provider = NSItemProvider()
                provider.suggestedName = url.lastPathComponent
                provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { completion in
                    completion(url, false, nil)
                    return nil
                }
                return provider
            }
            #expect(router.open(dropped: providers, into: library))
            for _ in 0..<500 where router.importing { try await Task.sleep(for: .milliseconds(10)) }
            #expect(router.error == nil)
            let source = try #require(router.path.last)
            #expect(source.name == "part")
            #expect(Set(source.companions) == ["part.mtl", "body.png"])
            library.removeAll()
        }
    }

    @Test func temporaryDropDirectoryIsRemovedAfterFailure() async throws {
        let file = try write("unrecognized", to: "drop/no-model.txt")
        let folder = file.deletingLastPathComponent()
        let router = Router()
        await router.startImport(into: library, temporary: folder) { [file] }.value
        #expect(router.error != nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func meshBudgetTracksDeviceMemory() {
        #expect(STLLoader.fitsMemory(triangles: 100_000, physicalMemory: 4_000_000_000))
        #expect(!STLLoader.fitsMemory(triangles: 12_000_000, physicalMemory: 4_000_000_000))
    }

    @Test func dracoSelectionAndManifestRouting() async throws {
        let drc = try await library.importFile(try write("DRACO", to: "in/scan.DRC"))
        #expect(library.source(drc).url.lastPathComponent == "scan.DRC")
        let marker = "KHR_draco_mesh_compression"
        let gltf = try write(#"{"extensionsUsed":["KHR_draco_mesh_compression"]}"#, to: "in/model.GLTF")
        #expect(await ModelSource.usesDraco(gltf))
        let glb = try write("", to: "in/model.glb")
        func binary(_ json: String, declared: UInt32? = nil) throws {
            var bytes = Data(json.utf8)
            while !bytes.count.isMultiple(of: 4) { bytes.append(32) }
            let header: [UInt32] = [0x46546C67, 2, UInt32(20 + bytes.count),
                                    declared ?? UInt32(bytes.count), 0x4E4F534A]
            let data = header.withUnsafeBytes { Data($0) } + bytes
            try data.write(to: glb)
        }
        try binary(#"{"extensionsRequired":["KHR_draco_mesh_compression"]}"#)
        #expect(await ModelSource.usesDraco(glb))
        try binary(#"{"extras":{"note":"\#(marker)"}}"#)
        #expect(await !ModelSource.usesDraco(glb))
        try binary("{}", declared: UInt32.max)
        #expect(await !ModelSource.usesDraco(glb))
        try Data([0,1,2]).write(to: glb)
        #expect(await !ModelSource.usesDraco(glb))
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

    @Test func companionFilesPersistAndDeleteTogether() async throws {
        let obj = try write("mtllib mug.mtl", to: "in/mug.obj")
        let mtl = try write("newmtl glaze", to: "in/mug.mtl")
        let item = try await library.importFile(obj, companions: [mtl])
        let reopened = Library(root: base.appendingPathComponent("Models"), thumbnails: base.appendingPathComponent("Thumbnails"))
        let source = reopened.source(try #require(reopened.recent.first))
        #expect(source.companions == ["mug.mtl"])
        let copy = source.url.deletingLastPathComponent().appendingPathComponent("mug.mtl")
        #expect(try String(contentsOf: copy, encoding: .utf8) == "newmtl glaze")
        reopened.remove(item)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
        #expect(FileManager.default.fileExists(atPath: mtl.path))
    }

    @Test func secondModelDoesNotBecomeATexture() async throws {
        let a = try write("model", to: "in/first.obj")
        let b = try write("model", to: "in/second.obj")
        await #expect(throws: ImportError.self) { try await library.importFile(a, companions: [b]) }
        #expect(library.items.isEmpty)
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
    await viewer.load(ModelSource(url: try #require(Bundle.main.url(forResource: "Robot", withExtension: "glb")), name: "Robot", libraryID: nil))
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

@Test func halfFloatsDecode() {
    #expect(Extent.half(0x3C00) == 1)
    #expect(Extent.half(0xC000) == -2)
    #expect(Extent.half(0x3555) == 0.333251953125)
    #expect(Extent.half(0x7BFF) == 65504)
    #expect(Extent.half(0x0001) == 0x1p-24)
    #expect(Extent.half(0x8000) == 0)
    #expect(Extent.half(0x7C00) == .infinity)
    #expect(Extent.half(0x7E00).isNaN)
}

/// STL comes in millimeters with Z up, as text or binary: both read the same, in meters with Y up.
@Test func stlTextAndBinaryReadTheSame() throws {
    let text = """
    solid bracket
      facet normal 0 0 1
        outer loop
          vertex 0 0 0
          vertex 10 0 0
          vertex 0 20 5e1
        endloop
      endfacet
    endsolid bracket
    """
    let fromText = try STLLoader.parse(Data(text.utf8))
    #expect(!fromText.isBinary)
    #expect(fromText.name == "bracket")
    #expect(fromText.triangles == 1)

    var binary = Data("solid but actually binary".utf8)
    binary.append(Data(count: 80 - binary.count))
    var count = UInt32(1).littleEndian
    binary.append(Data(bytes: &count, count: 4))
    for value: Float in [0, 0, 1, 0, 0, 0, 10, 0, 0, 0, 20, 50] {
        var bits = value.bitPattern.littleEndian
        binary.append(Data(bytes: &bits, count: 4))
    }
    binary.append(Data(count: 2))
    let fromBinary = try STLLoader.parse(binary)
    #expect(fromBinary.isBinary)
    #expect(fromBinary.positions == fromText.positions)
    // (0, 20, 50) mm, Z up → (0, 0.05, -0.02) m, Y up.
    let corner = fromText.positions[2]
    #expect(abs(corner.y - 0.05) < 1e-6 && abs(corner.z + 0.02) < 1e-6)
}

@Test func wavefrontPreview() async throws {
    let text = """
    # quad
    mtllib missing.mtl
    v 0 0 0
    v 1 0 0
    v 1 1 0
    v 0 1 0
    f 1/1/2 2//2 -2 -1 # mixed references
    """
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".OBJ")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8).write(to: url)
    let model = try await ModelLoader.load(url) { _ in }
    #expect(model.stats.format == "OBJ")
    #expect(model.stats.triangles == 2)
    #expect(model.stats.size == [1, 1, 0])
}

@Test func invalidWavefrontFiles() {
    for suffix in ["", "f 0 1 2", "f 1 2 4", "f -4 -1 -2", "f 1 2", "v nan 0 0\nf 1 2 4"] {
        let data = Data(("v 0 0 0\nv 1 0 0\nv 0 1 0\n" + suffix).utf8)
        #expect(throws: LoadError.self) { try OBJLoader.parse(data) }
    }
}


@MainActor
@Test func bundledCameraHasLensAndTurntable() async throws {
    let viewer = ViewerModel()
    await viewer.load(try #require(DemoModel.all.first { $0.name == "Camera" }).source)
    defer { viewer.stop() }
    #expect(Set(viewer.clips.map(\.name)) == ["Focus", "Spin"])
}

@MainActor
@Test func turbineModesPreserveMaterialsAndCamera() async throws {
    let viewer = ViewerModel()
    await viewer.load(try #require(DemoModel.all.first { $0.name == "Turbine" }).source)
    defer { viewer.stop() }
    #expect(viewer.stats?.triangles == 71_884)
    let scene = try #require(viewer.view.scene)
    var mesh: SCNGeometry?
    scene.rootNode.enumerateHierarchy { node, stop in
        if let geometry = node.geometry, !(geometry is SCNFloor), geometry.firstMaterial != nil {
            mesh = geometry
            stop.pointee = true
        }
    }
    let geometry = try #require(mesh)
    let original = geometry.materials
    viewer.mode = .clay
    #expect(geometry.firstMaterial !== original.first)
    viewer.mode = .wireframe
    #expect(geometry.firstMaterial?.fillMode == .lines)
    viewer.mode = .material
    #expect(geometry.materials == original)
    for angle in ViewerModel.Angle.allCases {
        viewer.autoRotate = true
        viewer.setAngle(angle)
        #expect(!viewer.autoRotate)
        let camera = try #require(viewer.view.pointOfView)
        #expect(simd_length(camera.simdWorldFront).isFinite)
    }
}

@MainActor
@Test func interfaceIsEnglishOnly() {
    #expect(Bundle.main.developmentLocalization == "en")
    #expect(!Bundle.main.localizations.contains("tr"))
    #expect(String(localized: "Open Model") == "Open Model")
    #expect(Format.dimensions([1.5, 2, 3]).hasPrefix("1.5"))
}

@MainActor
@Test func bundledGalleryIncludesModelsAndPreviews() async throws {
    #expect(Set(DemoModel.all.map(\.file)).count == 8)
    for demo in DemoModel.all {
        #expect(FileManager.default.isReadableFile(atPath: demo.source.url.path))
        #expect(FileManager.default.isReadableFile(atPath: DemoModel.directory.appendingPathComponent(demo.thumbnail).path))
    }
    let satellite = try #require(DemoModel.all.first { $0.name == "Satellite" })
    let viewer = ViewerModel()
    await viewer.load(satellite.source)
    defer { viewer.stop() }
    #expect(Set(viewer.clips.map(\.name)) == ["Deploy", "Track"])
}

@MainActor
@Test func galleryTracksWindowSize() {
    for (width, height, count) in [(1600, 1000, 4), (1366, 1024, 4), (1024, 768, 4),
                                   (1024, 1366, 2), (768, 1024, 2), (393, 852, 2), (320, 700, 1)] {
        let size = CGSize(width: width, height: height)
        let layout = GalleryLayout(size: size, accessibility: false)
        #expect(layout.columns == count)
        #expect(layout.maxWidth <= 1160)
        if width == 1024 && height == 1366 { #expect(layout.previewHeight < 192) }
        #expect(GalleryLayout(size: size, accessibility: true).columns == 1)
    }
}
