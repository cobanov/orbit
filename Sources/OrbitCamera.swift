import Foundation
import simd

/// A camera that circles a target: yaw and pitch at a distance, with inertia after a flick, a slow auto-rotate and an
/// eased glide back to the starting view.
struct OrbitCamera {
    struct Pose {
        var target: SIMD3<Float>
        var yaw: Float
        var pitch: Float
        var distance: Float
    }

    static let pitchRange: ClosedRange<Float> = -0.25...1.45
    static let autoRotateSpeed: Float = 0.4   // radians a second

    var pose = Pose(target: .zero, yaw: 0, pitch: 0, distance: 1)
    var home = Pose(target: .zero, yaw: 0, pitch: 0, distance: 1)
    var distanceRange: ClosedRange<Float> = 0.1...10
    var yawVelocity: Float = 0
    var pitchVelocity: Float = 0
    private var glide: (from: Pose, progress: Float)?

    var position: SIMD3<Float> {
        let p = pose
        return p.target + p.distance * SIMD3<Float>(cos(p.pitch) * sin(p.yaw), sin(p.pitch), cos(p.pitch) * cos(p.yaw))
    }

    /// Frames the model from the starting angle so all of it fits the free part of the view and sits in its middle:
    /// `aspect` is width / height, `band` the share of the height left between the bars, `lift` how far (as a share
    /// of the half-height) the middle of that band sits above the view's middle.
    /// With `keepView`, the user's own angle, zoom and pan carry over to the new fit (after a rotation, say).
    mutating func frame(_ extent: Extent, aspect: Float, fovY: Float, band: Float = 1, lift: Float = 0,
                        keepView: Bool = false) {
        let yaw: Float = 0.45, pitch: Float = 0.2
        let radius = extent.radius
        let back = SIMD3<Float>(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
        let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), back))
        let up = simd_cross(back, right)
        let half = tan(fovY / 2)
        let tanY = half * band * 0.9
        let tanX = half * aspect * 0.88
        var points = extent.points
        if points.isEmpty {
            let (low, high) = (extent.min, extent.max)
            for x in [low.x, high.x] { for y in [low.y, high.y] { for z in [low.z, high.z] { points.append([x, y, z]) } } }
        }
        var target = extent.center
        // The distance at which every point is inside both edges of the view, from the current target.
        func fit() -> Float {
            var distance = radius * 0.6
            for point in points {
                let p = point - target
                let depth = simd_dot(p, back)
                distance = max(distance, abs(simd_dot(p, right)) / tanX + depth, abs(simd_dot(p, up)) / tanY + depth)
            }
            return distance
        }
        var distance = fit()
        // Perspective and odd shapes leave the box's middle off the middle of what the camera sees: move the target
        // until what it sees is centred in the band, then fit again.
        for _ in 0..<4 {
            var x = (low: Float.infinity, high: -Float.infinity), y = x
            for point in points {
                let p = point - target
                let z = max(distance - simd_dot(p, back), 1e-4)
                let u = simd_dot(p, right) / z, v = simd_dot(p, up) / z
                x = (min(x.low, u), max(x.high, u))
                y = (min(y.low, v), max(y.high, v))
            }
            target += right * ((x.low + x.high) / 2) * distance + up * ((y.low + y.high) / 2 - lift * half) * distance
            distance = fit()
        }
        let previous = home
        home = Pose(target: target, yaw: yaw, pitch: pitch, distance: distance)
        distanceRange = (radius * 0.12)...(distance * 6)
        if keepView {
            pose.target += home.target - previous.target
            pose.distance = min(max(pose.distance * home.distance / previous.distance, distanceRange.lowerBound),
                                distanceRange.upperBound)
        } else {
            pose = home
            stop()
        }
    }

    mutating func stop() {
        yawVelocity = 0
        pitchVelocity = 0
        glide = nil
    }

    mutating func goHome() {
        yawVelocity = 0
        pitchVelocity = 0
        // Come back the short way round.
        var from = pose
        let turns = ((from.yaw - home.yaw) / (2 * .pi)).rounded()
        from.yaw -= turns * 2 * .pi
        pose = from
        glide = (from, 0)
    }

    mutating func orbit(dx: Float, dy: Float) {
        glide = nil
        pose.yaw -= dx
        pose.pitch = min(max(pose.pitch + dy, Self.pitchRange.lowerBound), Self.pitchRange.upperBound)
    }

    mutating func zoom(to distance: Float) {
        glide = nil
        pose.distance = min(max(distance, distanceRange.lowerBound), distanceRange.upperBound)
    }

    mutating func pan(by offset: SIMD3<Float>) {
        glide = nil
        pose.target += offset
    }

    /// Advances inertia, auto-rotate and the glide home. Returns whether the camera is still moving.
    mutating func step(_ dt: Float, autoRotate: Bool, touching: Bool) -> Bool {
        if let current = glide {
            let progress = min(current.progress + dt / 0.5, 1)
            let t = progress < 0.5 ? 4 * progress * progress * progress : 1 - pow(-2 * progress + 2, 3) / 2
            let a = current.from
            pose = Pose(target: a.target + (home.target - a.target) * t,
                        yaw: a.yaw + (home.yaw - a.yaw) * t,
                        pitch: a.pitch + (home.pitch - a.pitch) * t,
                        distance: a.distance + (home.distance - a.distance) * t)
            glide = progress >= 1 ? nil : (current.from, progress)
            return true
        }
        guard !touching else { return true }
        var moving = false
        if abs(yawVelocity) > 0.002 || abs(pitchVelocity) > 0.002 {
            orbit(dx: yawVelocity * dt, dy: pitchVelocity * dt)
            let decay = exp(-dt * 4.5)
            yawVelocity *= decay
            pitchVelocity *= decay
            moving = true
        } else {
            yawVelocity = 0
            pitchVelocity = 0
        }
        if autoRotate {
            pose.yaw += Self.autoRotateSpeed * dt
            moving = true
        }
        return moving
    }
}
