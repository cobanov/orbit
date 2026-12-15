import Foundation

/// Wavefront polygon meshes. Only positions and faces are needed for the clay preview.
/// Never follow mtllib paths from an imported file.
nonisolated enum OBJLoader {
    static func parse(_ data: Data, progress: (Double) -> Void = { _ in }) throws -> STLLoader.Mesh {
        var vertices = [SIMD3<Float>]()
        var corners = [SIMD3<Float>]()
        let invalid = LoadError.unreadable("This OBJ has an invalid vertex or face.")
        var nextReport = 0
        for line in data.splitLines() {
            if line.startIndex >= nextReport {
                progress(Double(line.startIndex) / Double(data.count))
                nextReport = line.startIndex + max(1, data.count / 50)
            }
            let fields = line.prefix { $0 != 35 }.split { $0 == 32 || $0 == 9 }
            guard let kind = fields.first, kind.count == 1 else { continue }
            switch kind.first {
            case 118: // v
                guard fields.count >= 4, vertices.count < STLLoader.maxTriangles,
                      let x = Float(String(decoding: fields[1], as: UTF8.self)),
                      let y = Float(String(decoding: fields[2], as: UTF8.self)),
                      let z = Float(String(decoding: fields[3], as: UTF8.self)),
                      x.isFinite, y.isFinite, z.isFinite else { throw invalid }
                vertices.append([x, y, z])
            case 102: // f v, v/vt, v//vn or v/vt/vn. Fan triangulation for convex polygons.
                guard fields.count >= 4,
                      fields.count - 3 <= STLLoader.maxTriangles - corners.count / 3 else { throw invalid }
                var first = SIMD3<Float>.zero, previous = first
                for (i, field) in fields.dropFirst().enumerated() {
                    let token = field.prefix { $0 != 47 }
                    guard let index = Int(String(decoding: token, as: UTF8.self)), index != 0 else { throw invalid }
                    let offset = index < 0 ? vertices.count + index : index - 1
                    guard vertices.indices.contains(offset) else { throw invalid }
                    let vertex = vertices[offset]
                    if i == 0 { first = vertex }
                    if i >= 2 {
                        corners.append(first)
                        corners.append(previous)
                        corners.append(vertex)
                    }
                    previous = vertex
                }
            default: continue
            }
        }
        guard !corners.isEmpty else { throw LoadError.unreadable("This OBJ has no polygon faces to show.") }
        return .init(positions: corners, isBinary: false, name: nil)
    }
}

private extension Data {
    /// Stream lines without allocating a slice for every line of a large mesh at once.
    nonisolated func splitLines() -> AnyIterator<Data> {
        var start = startIndex
        return AnyIterator {
            guard start < endIndex else { return nil }
            let end = self[start...].firstIndex { $0 == 10 || $0 == 13 } ?? endIndex
            defer { start = end + 1 }
            return self[start..<end]
        }
    }
}
