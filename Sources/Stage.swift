import Foundation
import SceneKit
import UIKit

/// The studio a model stands in: image-based light from a soft studio, one key light that drops a soft shadow on an
/// invisible floor, and the camera. Everything is sized from the model's bounds, so a ring and a building look alike.
enum Stage {
    struct Nodes {
        let floor: SCNNode
        let key: SCNNode
    }

    static func dress(_ scene: SCNScene, camera: SCNNode, center: SIMD3<Float>, radius: Float, floorY: Float) -> Nodes {
        scene.lightingEnvironment.contents = StudioLight.url
        scene.lightingEnvironment.intensity = 1.25
        scene.background.contents = nil

        let lens = SCNCamera()
        lens.fieldOfView = 32
        lens.automaticallyAdjustsZRange = true
        lens.wantsHDR = true
        lens.wantsExposureAdaptation = false
        lens.exposureOffset = 0
        lens.whitePoint = 1.6
        lens.bloomIntensity = 0
        lens.vignettingIntensity = 0
        lens.screenSpaceAmbientOcclusionIntensity = 0.7
        lens.screenSpaceAmbientOcclusionNormalThreshold = 0.3
        camera.camera = lens
        camera.name = "orbit.camera"
        scene.rootNode.addChildNode(camera)

        // Key light, high and a little to the front left; its shadow grounds the model.
        let light = SCNLight()
        light.type = .directional
        light.intensity = 450
        light.color = UIColor(white: 1, alpha: 1)
        light.castsShadow = true
        light.shadowMode = .forward   // deferred shadows never reach a shadow-only floor here
        light.shadowColor = UIColor(white: 0, alpha: 0.3)
        light.shadowRadius = 18
        light.shadowSampleCount = 32
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.automaticallyAdjustsShadowProjection = false
        light.shadowBias = 2
        let key = SCNNode()
        key.name = "orbit.key"
        key.light = light
        scene.rootNode.addChildNode(key)

        let plane = SCNFloor()
        plane.reflectivity = 0
        let material = SCNMaterial()
        material.lightingModel = .shadowOnly
        material.writesToDepthBuffer = true
        plane.materials = [material]
        let floor = SCNNode(geometry: plane)
        floor.name = "orbit.floor"
        floor.castsShadow = false
        scene.rootNode.addChildNode(floor)

        let nodes = Nodes(floor: floor, key: key)
        fit(nodes, lens: lens, center: center, radius: radius, floorY: floorY)
        return nodes
    }

    /// Sizes the light, its shadow, the floor and the ambient occlusion to the model.
    static func fit(_ nodes: Nodes, lens: SCNCamera, center: SIMD3<Float>, radius: Float, floorY: Float) {
        lens.screenSpaceAmbientOcclusionRadius = CGFloat(radius * 0.06)
        lens.screenSpaceAmbientOcclusionDepthThreshold = CGFloat(radius * 0.05)
        if let light = nodes.key.light {
            light.orthographicScale = CGFloat(radius * 1.6)
            light.zNear = CGFloat(radius * 0.05)
            light.zFar = CGFloat(radius * 14)
        }
        nodes.key.simdPosition = center + simd_normalize(SIMD3<Float>(-0.12, 1, 0.16)) * radius * 6
        nodes.key.simdLook(at: center)
        nodes.floor.simdPosition = SIMD3<Float>(center.x, floorY, center.z)
    }
}

/// A neutral photo studio as a small Radiance HDR file, drawn once on first use: a soft grey sweep with a large key
/// softbox, a fill and a rim, so metals and glossy paint have something to reflect.
nonisolated enum StudioLight {
    static let url: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = caches.appendingPathComponent("orbit-studio-v1.hdr")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? encode(width: 512, height: 256).write(to: url, options: .atomic)
        }
        return url
    }()

    private struct Softbox {
        let azimuth: Float     // degrees, 0 = in front of the model
        let elevation: Float   // degrees above the horizon
        let width: Float       // degrees
        let height: Float
        let intensity: Float
    }

    private static let boxes = [
        Softbox(azimuth: -40, elevation: 38, width: 56, height: 38, intensity: 5.5),   // key
        Softbox(azimuth: 65, elevation: 18, width: 44, height: 30, intensity: 1.6),    // fill
        Softbox(azimuth: 165, elevation: 32, width: 40, height: 46, intensity: 3.2),   // rim
        Softbox(azimuth: 0, elevation: 84, width: 360, height: 14, intensity: 1.4),    // ceiling
    ]

    private static func smooth(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private static func radiance(azimuth: Float, elevation: Float) -> Float {
        // The sweep: bright above, mid grey at the horizon, darker below.
        var value: Float
        if elevation >= 0 {
            value = 0.5 + 0.32 * (elevation / 90)
        } else {
            value = 0.5 - 0.36 * min(-elevation / 50, 1)
        }
        for box in boxes {
            var da = abs(azimuth - box.azimuth).truncatingRemainder(dividingBy: 360)
            if da > 180 { da = 360 - da }
            let de = abs(elevation - box.elevation)
            let w = box.width / 2, h = box.height / 2
            let inside = smooth(w, w * 0.7, da) * smooth(h, h * 0.7, de)
            value += inside * box.intensity
        }
        return value
    }

    /// RGBE with run-length scanlines (dump packets only), which every Radiance reader accepts.
    static func encode(width: Int, height: Int) -> Data {
        var data = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(height) +X \(width)\n".utf8)
        var channels = [[UInt8]](repeating: [UInt8](repeating: 0, count: width), count: 4)
        for y in 0..<height {
            let elevation = 90 - (Float(y) + 0.5) / Float(height) * 180
            for x in 0..<width {
                let azimuth = (Float(x) + 0.5) / Float(width) * 360 - 180
                let v = radiance(azimuth: azimuth, elevation: elevation)
                let rgb = SIMD3<Float>(v * 0.995, v, v * 1.01)
                let m = max(rgb.x, rgb.y, rgb.z)
                if m < 1e-32 {
                    for c in 0..<4 { channels[c][x] = 0 }
                } else {
                    let e = frexp(m)
                    let scale = Float(e.0) * 256 / m
                    channels[0][x] = UInt8(min(rgb.x * scale, 255))
                    channels[1][x] = UInt8(min(rgb.y * scale, 255))
                    channels[2][x] = UInt8(min(rgb.z * scale, 255))
                    channels[3][x] = UInt8(e.1 + 128)
                }
            }
            data.append(contentsOf: [2, 2, UInt8(width >> 8), UInt8(width & 0xff)])
            for channel in channels {
                var start = 0
                while start < width {
                    let count = min(128, width - start)
                    data.append(UInt8(count))
                    data.append(contentsOf: channel[start..<start + count])
                    start += count
                }
            }
        }
        return data
    }
}
