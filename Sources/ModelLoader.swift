import Foundation
import GLTFKit2
import SceneKit

/// One animation the file carries, ready to attach to the scene.
nonisolated struct Clip: Identifiable, @unchecked Sendable {
    let id: Int
    let name: String
    let duration: Double
    let player: SCNAnimationPlayer
}

nonisolated struct ClipInfo: Hashable, Sendable {
    let name: String
    let duration: Double
}

/// What the Info sheet shows.
nonisolated struct ModelStats: Sendable {
    var fileName: String
    var fileSize: Int64
    /// "glTF Binary", "glTF", "OBJ", "STL Binary" or "STL Text".
    var format: String
    var generator: String?
    var copyright: String?
    /// The glTF version; STL has none.
    var version: String?
    var meshes: Int
    var triangles: Int
    var vertices: Int
    var materials: Int
    var textures: Int
    var skins: Int
    var joints: Int
    var morphTargets: Int
    var clips: [ClipInfo]
    var extensions: [String]
    /// Width, height and depth in the file's units (meters, by the glTF spec).
    var size: SIMD3<Float>
}

/// A loaded file: its scene, its clips and its numbers. Built off the main thread, then handed to the viewer.
nonisolated final class LoadedModel: @unchecked Sendable {
    let scene: SCNScene
    let clips: [Clip]
    let stats: ModelStats
    let extent: Extent

    init(scene: SCNScene, clips: [Clip], stats: ModelStats, extent: Extent) {
        self.scene = scene
        self.clips = clips
        self.stats = stats
        self.extent = extent
    }
}

nonisolated enum LoadError: LocalizedError {
    case unreadable(String)
    case empty

    var errorDescription: String? {
        switch self {
        case .unreadable(let reason): reason
        case .empty: "The file has no scene to show."
        }
    }
}

nonisolated enum ModelLoader {
    @concurrent static func load(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> LoadedModel {
        let ext = url.pathExtension.lowercased()
        if ext == "stl" || ext == "obj" {
            return try STLLoader.load(url, isOBJ: ext == "obj", progress: progress)
        }
        let asset = try await loadAsset(url, progress: progress)
        let source = GLTFSCNSceneSource(asset: asset)
        guard let scene = source.defaultScene ?? source.scenes.first else { throw LoadError.empty }

        var clips: [Clip] = []
        for (index, animation) in source.animations.enumerated() {
            let player = animation.animationPlayer
            let clip = player.animation
            // The viewer drives time itself (play, pause, scrub, speed, loop) through the view's scene time.
            clip.usesSceneTimeBase = true
            clip.repeatCount = 1
            clip.isRemovedOnCompletion = false
            clip.fillsForward = true
            clip.fillsBackward = true
            clip.blendInDuration = 0
            clip.blendOutDuration = 0
            let name = animation.name.trimmingCharacters(in: .whitespaces)
            clips.append(Clip(id: index, name: name.isEmpty ? "Animation \(index + 1)" : name,
                              duration: max(clip.duration, 0), player: player))
        }

        Textures.normalize(scene)
        let extent = Extent.of(scene.rootNode, posed: false) ?? Extent(min: [-0.5, -0.5, -0.5], max: [0.5, 0.5, 0.5], points: [])

        let stats = makeStats(asset, url: url, size: extent.max - extent.min,
                              clips: clips.map { ClipInfo(name: $0.name, duration: $0.duration) })
        return LoadedModel(scene: scene, clips: clips, stats: stats, extent: extent)
    }

    private final class Once: @unchecked Sendable {
        var done = false
    }

    /// GLTFKit2 hands the asset over on its own queue and never touches it again.
    private struct Handoff: @unchecked Sendable {
        let asset: GLTFAsset
    }

    private static func loadAsset(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> GLTFAsset {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Handoff, Error>) in
            let once = Once()
            GLTFAsset.load(with: url, options: [:]) { fraction, status, asset, error, _ in
                guard !once.done else { return }
                switch status {
                case .complete:
                    once.done = true
                    if let asset {
                        continuation.resume(returning: Handoff(asset: asset))
                    } else {
                        continuation.resume(throwing: LoadError.unreadable("The file could not be read."))
                    }
                case .error:
                    once.done = true
                    let reason = error?.localizedDescription ?? "The file could not be read."
                    continuation.resume(throwing: LoadError.unreadable(reason))
                default:
                    progress(Double(fraction))
                }
            }
        }.asset
    }

    private static func makeStats(_ asset: GLTFAsset, url: URL, size: SIMD3<Float>, clips: [ClipInfo]) -> ModelStats {
        var triangles = 0
        var vertices = 0
        // Count what the scene draws: a mesh placed by three nodes counts three times.
        let placed = asset.nodes.compactMap(\.mesh)
        for mesh in placed.isEmpty ? asset.meshes : placed {
            for primitive in mesh.primitives {
                let count = primitive.attribute(forName: "POSITION")?.accessor.count ?? 0
                vertices += count
                let elements = primitive.indices?.count ?? count
                switch primitive.primitiveType {
                case .triangles: triangles += elements / 3
                case .triangleStrip, .triangleFan: triangles += max(elements - 2, 0)
                default: break
                }
            }
        }
        let morphTargets = asset.meshes.map { $0.primitives.first?.targets.count ?? 0 }.reduce(0, +)
        let joints = Set(asset.skins.flatMap { $0.joints.map(ObjectIdentifier.init) }).count
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let generator = asset.generator?.trimmingCharacters(in: .whitespacesAndNewlines)
        let copyright = asset.copyright?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ModelStats(
            fileName: url.lastPathComponent,
            fileSize: fileSize,
            format: url.pathExtension.lowercased() == "glb" ? "glTF Binary" : "glTF",
            generator: generator?.isEmpty == false ? generator : nil,
            copyright: copyright?.isEmpty == false ? copyright : nil,
            version: asset.version,
            meshes: asset.meshes.count,
            triangles: triangles,
            vertices: vertices,
            materials: asset.materials.count,
            textures: asset.textures.count,
            skins: asset.skins.count,
            joints: joints,
            morphTargets: morphTargets,
            clips: clips,
            extensions: asset.extensionsUsed.sorted(),
            size: size
        )
    }
}

/// Where a model is: its box, and a few thousand points on its surface (or its parts' box corners) that the camera
/// frames, so a long or lopsided shape still sits in the middle of the view.
nonisolated struct Extent: Sendable {
    /// An IEEE 754 half-precision float, decoded by hand: Swift's Float16 doesn't exist on Intel Macs.
    static func half(_ bits: UInt16) -> Float {
        let sign: Float = bits & 0x8000 == 0 ? 1 : -1
        let exponent = Int(bits >> 10 & 0x1F), fraction = Float(bits & 0x3FF)
        switch exponent {
        case 0: return sign * fraction * 0x1p-24
        case 31: return fraction == 0 ? sign * .infinity : .nan
        default: return sign * (1 + fraction / 1024) * Float(sign: .plus, exponent: exponent - 15, significand: 1)
        }
    }

    var min: SIMD3<Float>
    var max: SIMD3<Float>
    var points: [SIMD3<Float>]

    var center: SIMD3<Float> { (min + max) / 2 }
    var radius: Float { Swift.max(simd_length(max - min) / 2, 1e-4) }

    /// The space both take. Points are kept whole: a union is only made of a few measures, each already thinned.
    func union(_ other: Extent) -> Extent {
        Extent(min: simd_min(min, other.min), max: simd_max(max, other.max), points: points + other.points)
    }

    /// Measures everything the model draws, either at rest or, with `posed`, as the last frame showed it (read from
    /// the presentation tree, so only right after animations were applied). A skinned mesh is placed by its bones,
    /// not by its node, so its vertices are skinned here on the CPU; SceneKit's own bounding box would leave them in
    /// the bind pose. The stage's own nodes are left out. Nil when nothing measurable is drawn.
    static func of(_ root: SCNNode, posed: Bool) -> Extent? {
        var low = SIMD3<Float>(repeating: .infinity)
        var high = SIMD3<Float>(repeating: -.infinity)
        var points: [SIMD3<Float>] = []
        // Thinned as they come, so a file with thousands of parts never holds millions of points.
        var every = 1, seen = 0
        func add(_ point: SIMD3<Float>) {
            low = simd_min(low, point)
            high = simd_max(high, point)
            seen += 1
            guard seen % every == 0 else { return }
            points.append(point)
            if points.count >= 40_000 {
                points = Swift.stride(from: 0, to: points.count, by: 2).map { points[$0] }
                every *= 2
            }
        }
        root.enumerateHierarchy { node, _ in
            if node.name?.hasPrefix("orbit.") == true { return }
            guard let geometry = node.geometry, !(geometry is SCNFloor) else { return }
            if let skinner = node.skinner, skinSamples(skinner, geometry: geometry, posed: posed, add: add) { return }
            let transform = posed ? node.presentation.simdWorldTransform : node.simdWorldTransform
            if let positions = geometry.sources(for: .vertex).first, positions.usesFloatComponents,
               positions.bytesPerComponent == 4, positions.componentsPerVector >= 3, positions.vectorCount > 0 {
                let count = positions.vectorCount
                let step = Swift.max(1, count / 5_000)
                var read = true
                positions.data.withUnsafeBytes { bytes in
                    var vertex = 0
                    while vertex < count {
                        let at = positions.dataOffset + vertex * positions.dataStride
                        guard at + 12 <= bytes.count else { read = false; return }
                        let v = SIMD4<Float>(bytes.loadUnaligned(fromByteOffset: at, as: Float.self),
                                             bytes.loadUnaligned(fromByteOffset: at + 4, as: Float.self),
                                             bytes.loadUnaligned(fromByteOffset: at + 8, as: Float.self), 1)
                        let p = transform * v
                        add(SIMD3<Float>(p.x, p.y, p.z))
                        vertex += step
                    }
                }
                if read { return }
            }
            let (l, h) = geometry.boundingBox
            for x in [l.x, h.x] {
                for y in [l.y, h.y] {
                    for z in [l.z, h.z] {
                        let p = transform * SIMD4<Float>(Float(x), Float(y), Float(z), 1)
                        add(SIMD3<Float>(p.x, p.y, p.z))
                    }
                }
            }
        }
        let size = high - low
        guard size.x >= 0, size.y >= 0, size.z >= 0, simd_length(size) > 1e-6, simd_length(size).isFinite else { return nil }
        let keep = 4_000
        if points.count > keep {
            let step = Double(points.count) / Double(keep)
            points = (0..<keep).map { points[Int(Double($0) * step)] }
        }
        return Extent(min: low, max: high, points: points)
    }

    /// Skins up to about 20,000 of the mesh's vertices with the bones at rest. Returns false when the data is in a
    /// layout this doesn't read, so the caller falls back to the plain box.
    fileprivate static func skinSamples(_ skinner: SCNSkinner, geometry: SCNGeometry, posed: Bool,
                                    add: (SIMD3<Float>) -> Void) -> Bool {
        let base = skinner.baseGeometry ?? geometry
        guard let positions = base.sources(for: .vertex).first, positions.usesFloatComponents,
              positions.bytesPerComponent == 4, positions.componentsPerVector >= 3,
              let inverseBinds = skinner.boneInverseBindTransforms,
              inverseBinds.count == skinner.bones.count, !skinner.bones.isEmpty
        else { return false }
        let indices = skinner.boneIndices, weights = skinner.boneWeights
        guard indices.vectorCount >= positions.vectorCount, weights.vectorCount >= positions.vectorCount else { return false }
        let bind = simd_float4x4(skinner.baseGeometryBindTransform)
        let matrices = zip(skinner.bones, inverseBinds).map { bone, inverse in
            (posed ? bone.presentation.simdWorldTransform : bone.simdWorldTransform)
                * simd_float4x4(inverse.scnMatrix4Value) * bind
        }
        let influences = Swift.min(indices.componentsPerVector, weights.componentsPerVector)
        let count = positions.vectorCount
        let step = Swift.max(1, count / 20_000)

        func component(_ source: SCNGeometrySource, _ bytes: UnsafeRawBufferPointer, _ vertex: Int, _ index: Int) -> Float? {
            let at = source.dataOffset + vertex * source.dataStride + index * source.bytesPerComponent
            guard at + source.bytesPerComponent <= bytes.count else { return nil }
            switch (source.usesFloatComponents, source.bytesPerComponent) {
            case (true, 4): return bytes.loadUnaligned(fromByteOffset: at, as: Float.self)
            case (true, 2): return Extent.half(bytes.loadUnaligned(fromByteOffset: at, as: UInt16.self))
            case (false, 1): return Float(bytes.load(fromByteOffset: at, as: UInt8.self))
            case (false, 2): return Float(bytes.loadUnaligned(fromByteOffset: at, as: UInt16.self))
            case (false, 4): return Float(bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self))
            default: return nil
            }
        }

        var ok = true
        positions.data.withUnsafeBytes { p in
            indices.data.withUnsafeBytes { i in
                weights.data.withUnsafeBytes { w in
                    // Integer weights are normalized: 255 or 65535 is a full weight.
                    let weightScale: Float = weights.usesFloatComponents ? 1
                        : weights.bytesPerComponent == 1 ? 1 / 255 : 1 / 65535
                    var vertex = 0
                    while vertex < count && ok {
                        guard let x = component(positions, p, vertex, 0), let y = component(positions, p, vertex, 1),
                              let z = component(positions, p, vertex, 2) else { ok = false; break }
                        let v = SIMD4<Float>(x, y, z, 1)
                        var skinned = SIMD4<Float>.zero
                        var total: Float = 0
                        for k in 0..<influences {
                            guard let weight = component(weights, w, vertex, k).map({ $0 * weightScale }),
                                  let index = component(indices, i, vertex, k) else { ok = false; break }
                            let bone = Int(index)
                            guard weight > 0, bone < matrices.count else { continue }
                            skinned += weight * (matrices[bone] * v)
                            total += weight
                        }
                        if total > 1e-4 { add(SIMD3<Float>(skinned.x, skinned.y, skinned.z) / total) }
                        vertex += step
                    }
                }
            }
        }
        return ok
    }
}

/// SceneKit uploads a one-channel texture (a grey clear-coat or occlusion map) as an sRGB single-channel Metal
/// format that not every GPU has; on those it stops the app. Every image that isn't 8-bit RGBA is redrawn as one.
nonisolated enum Textures {
    static func normalize(_ scene: SCNScene) {
        var done: [ObjectIdentifier: CGImage] = [:]
        scene.rootNode.enumerateHierarchy { node, _ in
            for material in node.geometry?.materials ?? [] {
                for property in [material.diffuse, material.ambient, material.specular, material.emission,
                                 material.transparent, material.reflective, material.multiply, material.normal,
                                 material.displacement, material.ambientOcclusion, material.selfIllumination,
                                 material.metalness, material.roughness, material.clearCoat,
                                 material.clearCoatRoughness, material.clearCoatNormal] {
                    guard let contents = property.contents,
                          CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { continue }
                    let image = contents as! CGImage
                    if let converted = done[ObjectIdentifier(image)] {
                        property.contents = converted
                    } else if needsRedraw(image), let converted = rgba(image) {
                        done[ObjectIdentifier(image)] = converted
                        property.contents = converted
                    }
                }
            }
        }
    }

    private static func needsRedraw(_ image: CGImage) -> Bool {
        image.bitsPerComponent != 8 || image.bitsPerPixel != 32 || image.colorSpace?.model != .rgb
    }

    private static func rgba(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}
