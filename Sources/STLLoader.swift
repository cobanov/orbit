import Foundation
import SceneKit

/// STL, the 3D-printing format: a bare list of triangles, binary or text, with no materials, units or "up".
/// By convention it is in millimeters with Z up; orbit turns it into meters with Y up, like glTF, so the
/// dimensions read right and the model stands on the floor.
nonisolated enum STLLoader {
    /// An absolute limit, further constrained by the device memory budget below.
    static let maxTriangles = 12_000_000

    struct Mesh {
        /// Three corners per triangle, already in meters and Y up.
        var positions: [SIMD3<Float>]
        var isBinary: Bool
        var name: String?
        var triangles: Int { positions.count / 3 }
    }

    static func load(_ url: URL, isOBJ: Bool, progress: @escaping @Sendable (Double) -> Void) throws -> LoadedModel {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let mesh = try isOBJ ? OBJLoader.parse(data, progress: progress) : parse(data, progress: progress)
        guard mesh.triangles > 0 else { throw LoadError.empty }
        guard fitsMemory(triangles: mesh.triangles, physicalMemory: ProcessInfo.processInfo.physicalMemory) else {
            throw LoadError.unreadable("This mesh needs more memory than the device can spare. Try a decimated copy.")
        }
        guard mesh.positions.allSatisfy({ abs($0.x) <= 1e9 && abs($0.y) <= 1e9 && abs($0.z) <= 1e9 }) else {
            throw LoadError.unreadable("The model contains invalid or out-of-range coordinates.")
        }

        let scene = SCNScene()
        let node = SCNNode(geometry: geometry(mesh))
        node.name = mesh.name ?? url.deletingPathExtension().lastPathComponent
        scene.rootNode.addChildNode(node)

        let extent = Extent.of(scene.rootNode, posed: false) ?? Extent(min: [-0.5, -0.5, -0.5], max: [0.5, 0.5, 0.5], points: [])
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? Int64(data.count)
        let stats = ModelStats(
            fileName: url.lastPathComponent, fileSize: fileSize,
            format: isOBJ ? "OBJ" : mesh.isBinary ? "STL Binary" : "STL Text", generator: nil, copyright: nil, version: nil,
            meshes: 1, triangles: mesh.triangles, vertices: mesh.positions.count, materials: 0, textures: 0,
            skins: 0, joints: 0, morphTargets: 0, clips: [], extensions: [], size: extent.max - extent.min)
        return LoadedModel(scene: scene, clips: [], stats: stats, extent: extent)
    }

    /// Binary when the size matches the triangle count in the header; a binary file may still begin with "solid".
    static func parse(_ data: Data, progress: (Double) -> Void = { _ in }) throws -> Mesh {
        if data.count >= 84 {
            let count = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 80, as: UInt32.self).littleEndian) }
            if data.count == 84 + count * 50 { return try parseBinary(data, count: count, progress: progress) }
        }
        let start = data.prefix(512)
        if let head = String(data: start, encoding: .ascii) ?? String(data: start, encoding: .utf8),
           head.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("solid") {
            return try parseText(data, progress: progress)
        }
        // Some exporters pad or truncate binary files; read as many whole triangles as there are.
        if data.count >= 84 {
            let count = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 80, as: UInt32.self).littleEndian) }
            let whole = (data.count - 84) / 50
            if count > 0, whole > 0 { return try parseBinary(data, count: min(count, whole), progress: progress) }
        }
        throw LoadError.unreadable("This doesn't look like an STL file.")
    }

    /// File millimeters, Z up → meters, Y up.
    @inline(__always) private static func convert(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
        SIMD3<Float>(x, z, -y) * 0.001
    }

    private static func parseBinary(_ data: Data, count: Int, progress: (Double) -> Void) throws -> Mesh {
        guard count <= maxTriangles else { throw tooLarge(count) }
        var positions: [SIMD3<Float>] = []
        positions.reserveCapacity(count * 3)
        data.withUnsafeBytes { bytes in
            func float(_ at: Int) -> Float { Float(bitPattern: bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self).littleEndian) }
            let report = max(count / 50, 1)
            for triangle in 0..<count {
                // 12 bytes of normal (recomputed instead: exporters often leave it zero), three corners, 2 spare bytes.
                let base = 84 + triangle * 50 + 12
                for corner in 0..<3 {
                    let at = base + corner * 12
                    positions.append(convert(float(at), float(at + 4), float(at + 8)))
                }
                if triangle % report == 0 { progress(Double(triangle) / Double(count)) }
            }
        }
        // The 80-byte header is free text (often the exporter's name), not the part's name.
        return Mesh(positions: positions, isBinary: true, name: nil)
    }

    /// Text STL: `solid name`, then `facet normal … outer loop vertex x y z (×3) endloop endfacet`, `endsolid`.
    /// Only the vertex lines matter; every three make a triangle.
    private static func parseText(_ data: Data, progress: (Double) -> Void) throws -> Mesh {
        var positions: [SIMD3<Float>] = []
        var name: String?
        let ok: Bool = data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
            let end = raw.count
            var i = 0
            let report = max(end / 50, 1)
            var nextReport = report

            func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }
            func skipSpace() { while i < end, isSpace(base[i]) { i += 1 } }
            func word() -> (Int, Int) {
                skipSpace()
                let from = i
                while i < end, !isSpace(base[i]) { i += 1 }
                return (from, i)
            }
            func matches(_ range: (Int, Int), _ text: StaticString) -> Bool {
                let length = range.1 - range.0
                guard length == text.utf8CodeUnitCount else { return false }
                let t = text.utf8Start
                for k in 0..<length where base[range.0 + k] | 0x20 != t[k] { return false }
                return true
            }
            // strtof wants a terminated string: copy each number into a small buffer.
            var buffer = [CChar](repeating: 0, count: 64)
            func number(_ range: (Int, Int)) -> Float? {
                let length = range.1 - range.0
                guard length > 0, length < 63 else { return nil }
                for k in 0..<length { buffer[k] = CChar(bitPattern: base[range.0 + k]) }
                buffer[length] = 0
                return buffer.withUnsafeBufferPointer { b -> Float? in
                    var stop: UnsafeMutablePointer<CChar>?
                    let value = strtof(b.baseAddress!, &stop)
                    return stop == UnsafeMutablePointer(mutating: b.baseAddress! + length) ? value : nil
                }
            }

            let first = word()
            if matches(first, "solid") {
                // The rest of the line is the name.
                while i < end, base[i] == 32 || base[i] == 9 { i += 1 }
                let from = i
                while i < end, base[i] != 10, base[i] != 13 { i += 1 }
                if i > from, let text = String(bytes: UnsafeBufferPointer(start: base + from, count: i - from), encoding: .utf8) {
                    let trimmed = text.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty { name = trimmed }
                }
            }
            while i < end {
                let token = word()
                guard token.1 > token.0 else { break }
                guard matches(token, "vertex") else { continue }
                guard let x = number(word()), let y = number(word()), let z = number(word()) else { return false }
                positions.append(convert(x, y, z))
                if positions.count > maxTriangles * 3 { return false }
                if i >= nextReport { progress(Double(i) / Double(end)); nextReport += report }
            }
            return true
        }
        if positions.count > maxTriangles * 3 { throw tooLarge(positions.count / 3) }
        guard ok else { throw LoadError.unreadable("The STL file has a line orbit can't read.") }
        positions.removeLast(positions.count % 3)
        return Mesh(positions: positions, isBinary: false, name: name)
    }

    private static func tooLarge(_ count: Int) -> LoadError {
        .unreadable("This STL has \(count.formatted()) triangles, more than orbit can show on this device "
            + "(\(maxTriangles.formatted())). Try a decimated copy.")
    }

    static func fitsMemory(triangles: Int, physicalMemory: UInt64) -> Bool {
        // Three expanded corners, each with a position, six packed floats and an index.
        let bytesPerTriangle = 3 * (MemoryLayout<SIMD3<Float>>.stride + 6 * MemoryLayout<Float>.stride + 4)
        return triangles >= 0 && UInt64(triangles) <= physicalMemory / 4 / UInt64(bytesPerTriangle)
    }

    /// Flat-shaded triangles, each with its own face normal: STL has no smoothing, and CAD parts look right flat.
    /// Grey clay, both sides drawn, since many STL files have triangles facing the wrong way.
    private static func geometry(_ mesh: Mesh) -> SCNGeometry {
        let count = mesh.positions.count
        var data = Data(count: count * 6 * MemoryLayout<Float>.stride)
        mesh.positions.withUnsafeBufferPointer { p in
            data.withUnsafeMutableBytes { raw in
                let out = raw.bindMemory(to: Float.self)
                var t = 0
                while t + 2 < count {
                    let a = p[t], b = p[t + 1], c = p[t + 2]
                    let cross = simd_cross(b - a, c - a)
                    let length = simd_length(cross)
                    let n = length > 0 ? cross / length : SIMD3<Float>(0, 1, 0)
                    for (k, v) in [a, b, c].enumerated() {
                        let o = (t + k) * 6
                        out[o] = v.x; out[o + 1] = v.y; out[o + 2] = v.z
                        out[o + 3] = n.x; out[o + 4] = n.y; out[o + 5] = n.z
                    }
                    t += 3
                }
            }
        }
        let stride = 6 * MemoryLayout<Float>.size
        let vertices = SCNGeometrySource(data: data, semantic: .vertex, vectorCount: count, usesFloatComponents: true,
                                         componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: stride)
        let normals = SCNGeometrySource(data: data, semantic: .normal, vectorCount: count, usesFloatComponents: true,
                                        componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 12, dataStride: stride)
        let indices = (0..<UInt32(count)).map { $0 }
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [vertices, normals], elements: [element])

        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = UIColor(white: 0.78, alpha: 1)
        material.metalness.contents = 0.0
        material.roughness.contents = 0.5
        material.isDoubleSided = true
        geometry.materials = [material]
        return geometry
    }
}
