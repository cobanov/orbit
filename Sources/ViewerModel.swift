import QuartzCore
import SceneKit
import SwiftUI
import UIKit

/// Owns the 3D view for one file: loading, the camera and its gestures, animation time, and display options.
/// It only draws while something moves, so a still model costs no battery.
@Observable final class ViewerModel {
    enum Phase: Equatable {
        case loading(Double)
        case failed(String)
        case ready
    }

    private(set) var phase: Phase = .loading(0)
    private(set) var stats: ModelStats?
    private(set) var clips: [Clip] = []
    private(set) var clipIndex = 0
    var playing = false {
        didSet {
            if playing, !oldValue, duration > 0, time >= duration - 0.0001 { seek(0) }
            wake()
        }
    }
    private(set) var time: Double = 0
    var speed: Double = 1
    var loops = true
    var autoRotate = false { didSet { wake() } }
    var wireframe = false { didSet { updateDebug() } }
    var skeleton = false { didSet { updateDebug() } }
    var scrubbing = false { didSet { wake() } }

    var isSkinned: Bool { (stats?.skins ?? 0) > 0 }
    var duration: Double { clips.indices.contains(clipIndex) ? clips[clipIndex].duration : 0 }
    var clipName: String { clips.indices.contains(clipIndex) ? clips[clipIndex].name : "" }

    /// Called with a framed picture of the model shortly after it appears; the library keeps it as the thumbnail.
    @ObservationIgnored var onThumbnail: ((UIImage) -> Void)?
    @ObservationIgnored var dark = false

    @ObservationIgnored let view: SCNView
    @ObservationIgnored private let cameraNode = SCNNode()
    @ObservationIgnored private var stage: Stage.Nodes?
    @ObservationIgnored private var revealed = false
    @ObservationIgnored private var orbit = OrbitCamera()
    @ObservationIgnored private var extent = Extent(min: -.one, max: .one, points: [])
    @ObservationIgnored private let driver = Driver()
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval = 0
    @ObservationIgnored private var stillSince: CFTimeInterval?
    @ObservationIgnored private var touches = 0
    @ObservationIgnored private var pinchStart: Float = 1
    @ObservationIgnored private var framedSize: CGSize = .zero
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var stopped = false

    init() {
        view = SCNView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 120
        view.rendersContinuously = false
        view.isPlaying = false
        view.allowsCameraControl = false
        view.isJitteringEnabled = false
        driver.owner = self
        driver.install(on: view)
        view.delegate = driver
    }

    // MARK: Loading

    func load(_ source: ModelSource) async {
        guard !loaded else { return }
        loaded = true
        phase = .loading(0)
        do {
            let model = try await ModelLoader.load(source.url) { [weak self] fraction in
                Task { @MainActor in
                    guard let self, case .loading = self.phase else { return }
                    self.phase = .loading(fraction)
                }
            }
            present(model)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func present(_ model: LoadedModel) {
        let scene = model.scene
        extent = model.extent
        stage = Stage.dress(scene, camera: cameraNode, center: extent.center, radius: extent.radius, floorY: extent.min.y)
        // Hidden until it is framed in the pose it first shows, then faded in.
        scene.rootNode.opacity = 0
        view.scene = scene
        view.pointOfView = cameraNode
        stats = model.stats
        clips = model.clips
        frameModel()
        applyCamera()
        phase = .ready
        if clips.isEmpty {
            reveal()
        } else {
            select(0)
            playing = true
            // A rigged or animated model can stand quite differently in its first frame than at rest: measure it
            // once SceneKit has applied that frame. If no frame comes, show it as framed at rest.
            driver.measurePose(of: scene.rootNode)
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                self?.reveal()
            }
        }
        wake()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard let self, let image = self.picture() else { return }
            self.onThumbnail?(image)
        }
    }

    fileprivate func fitPose(_ posed: Extent) {
        guard !revealed, !stopped else { return }
        extent = posed
        if let stage, let lens = cameraNode.camera {
            Stage.fit(stage, lens: lens, center: posed.center, radius: posed.radius, floorY: posed.min.y)
        }
        frameModel()
        applyCamera()
        reveal()
    }

    private func reveal() {
        guard !revealed, let root = view.scene?.rootNode else { return }
        revealed = true
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.35
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
        root.opacity = 1
        SCNTransaction.commit()
        wake()
    }

    private func frameModel() {
        let size = view.bounds.size
        let aspect = size.width > 0 && size.height > 0 ? Float(size.width / size.height) : 0.5
        framedSize = size
        let fov = Float(cameraNode.camera?.fieldOfView ?? 32) * .pi / 180
        // Keep the model clear of the navigation bar above and the animation bar below.
        let height = Float(max(size.height, 1))
        let top = Float(view.safeAreaInsets.top) + 56
        let bottom = Float(view.safeAreaInsets.bottom) + (clips.isEmpty ? 24 : 120)
        let band = size.height > 0 ? max((height - top - bottom) / height, 0.4) : 0.7
        let lift = size.height > 0 ? (bottom - top) / height : 0
        orbit.frame(extent, aspect: aspect, fovY: fov, band: band, lift: lift)
    }

    func stop() {
        stopped = true
        playing = false
        link?.invalidate()
        link = nil
    }

    // MARK: Animation

    func select(_ index: Int) {
        guard clips.indices.contains(index), let root = view.scene?.rootNode else { return }
        root.removeAnimation(forKey: "orbit.clip")
        clipIndex = index
        let player = clips[index].player
        root.addAnimationPlayer(player, forKey: "orbit.clip")
        player.play()
        seek(0)
    }

    func seek(_ seconds: Double) {
        time = min(max(seconds, 0), duration)
        view.sceneTime = time
        wake()
    }

    // MARK: Display options

    func resetView() {
        orbit.goHome()
        wake()
    }

    private func updateDebug() {
        var options: SCNDebugOptions = []
        if wireframe { options.insert(.renderAsWireframe) }
        if skeleton { options.insert(.showSkeletons) }
        view.debugOptions = options
        stage?.floor.isHidden = wireframe
        wake()
    }

    /// The current view over the backdrop, as the eye sees it.
    func picture() -> UIImage? {
        guard case .ready = phase, view.bounds.width > 0 else { return nil }
        let shot = view.snapshot()
        let size = view.bounds.size
        let colors = Backdrop.colors(dark: dark).map(\.cgColor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = shot.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            shot.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: The loop

    /// Starts drawing; the loop stops itself once nothing has moved for a moment.
    func wake() {
        guard !stopped else { return }
        stillSince = nil
        if link == nil {
            let link = CADisplayLink(target: driver, selector: #selector(Driver.tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        if link?.isPaused == true || !view.rendersContinuously {
            lastTimestamp = 0
            link?.isPaused = false
            view.rendersContinuously = true
        }
    }

    private func rest() {
        link?.isPaused = true
        view.rendersContinuously = false
        lastTimestamp = 0
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTimestamp == 0 ? 1.0 / 60 : min(now - lastTimestamp, 1.0 / 15)
        lastTimestamp = now

        if view.bounds.size != framedSize, view.bounds.width > 0, framedSize.width == 0 {
            frameModel()   // the view had no size yet when the model arrived
        }

        var moving = orbit.step(Float(dt), autoRotate: autoRotate, touching: touches > 0)
        if playing, !scrubbing, duration > 0 {
            var next = time + dt * speed
            if next >= duration {
                if loops {
                    next = next.truncatingRemainder(dividingBy: duration)
                } else {
                    next = duration
                    playing = false
                }
            }
            time = next
            view.sceneTime = next
            moving = true
        }
        if scrubbing || touches > 0 { moving = true }
        applyCamera()

        if moving {
            stillSince = nil
        } else if let since = stillSince {
            if now - since > 0.4 { rest() }
        } else {
            stillSince = now
        }
    }

    private func applyCamera() {
        cameraNode.simdPosition = orbit.position
        cameraNode.simdLook(at: orbit.pose.target, up: SIMD3<Float>(0, 1, 0), localFront: SIMD3<Float>(0, 0, -1))
    }

    // MARK: Gestures

    fileprivate func orbitPan(_ gesture: UIPanGestureRecognizer) {
        let k = Float.pi / Float(max(view.bounds.width, 1)) * 1.15
        switch gesture.state {
        case .began:
            touches += 1
            orbit.stop()
            wake()
        case .changed:
            let d = gesture.translation(in: view)
            gesture.setTranslation(.zero, in: view)
            orbit.orbit(dx: Float(d.x) * k, dy: Float(d.y) * k)
        case .ended, .cancelled, .failed:
            touches = max(touches - 1, 0)
            if gesture.state == .ended {
                let v = gesture.velocity(in: view)
                orbit.yawVelocity = Float(v.x) * k
                orbit.pitchVelocity = Float(v.y) * k
            }
            wake()
        default: break
        }
    }

    fileprivate func movePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            touches += 1
            orbit.stop()
            wake()
        case .changed:
            let d = gesture.translation(in: view)
            gesture.setTranslation(.zero, in: view)
            let fov = Float(cameraNode.camera?.fieldOfView ?? 32) * .pi / 180
            let perPoint = 2 * orbit.pose.distance * tan(fov / 2) / Float(max(view.bounds.height, 1))
            let right = cameraNode.simdWorldRight
            let up = cameraNode.simdWorldUp
            orbit.pan(by: (-Float(d.x) * right + Float(d.y) * up) * perPoint)
        case .ended, .cancelled, .failed:
            touches = max(touches - 1, 0)
            wake()
        default: break
        }
    }

    fileprivate func pinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            touches += 1
            pinchStart = orbit.pose.distance
            orbit.stop()
            wake()
        case .changed:
            orbit.zoom(to: pinchStart / Float(max(gesture.scale, 0.01)))
        case .ended, .cancelled, .failed:
            touches = max(touches - 1, 0)
            wake()
        default: break
        }
    }

    fileprivate func doubleTap() {
        resetView()
    }
}

/// Target for the gestures and the display link, so neither keeps the model alive.
private final class Driver: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
    weak var owner: ViewerModel?
    private let pose = PoseRequest()

    func measurePose(of root: SCNNode) { pose.request(root) }

    /// Runs on SceneKit's render thread, where the presentation tree holds the pose just applied.
    nonisolated func renderer(_ renderer: any SCNSceneRenderer, didApplyAnimationsAtTime time: TimeInterval) {
        guard let root = pose.take(), let extent = Extent.of(root, posed: true) else { return }
        Task { @MainActor [weak self] in self?.owner?.fitPose(extent) }
    }

    func install(on view: UIView) {
        let orbit = UIPanGestureRecognizer(target: self, action: #selector(orbitPan(_:)))
        orbit.maximumNumberOfTouches = 1
        let move = UIPanGestureRecognizer(target: self, action: #selector(movePan(_:)))
        move.minimumNumberOfTouches = 2
        move.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        for gesture in [orbit, move, pinch, tap] as [UIGestureRecognizer] {
            gesture.delegate = self
            view.addGestureRecognizer(gesture)
        }
    }

    @objc func tick(_ link: CADisplayLink) { owner?.tick(link) }
    @objc func orbitPan(_ gesture: UIPanGestureRecognizer) { owner?.orbitPan(gesture) }
    @objc func movePan(_ gesture: UIPanGestureRecognizer) { owner?.movePan(gesture) }
    @objc func pinch(_ gesture: UIPinchGestureRecognizer) { owner?.pinch(gesture) }
    @objc func doubleTap(_ gesture: UITapGestureRecognizer) { owner?.doubleTap() }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // Two fingers move and pinch at once; one finger only orbits.
        let pair: Set<ObjectIdentifier> = [ObjectIdentifier(UIPinchGestureRecognizer.self), ObjectIdentifier(UIPanGestureRecognizer.self)]
        let kinds: Set<ObjectIdentifier> = [ObjectIdentifier(type(of: gestureRecognizer)), ObjectIdentifier(type(of: other))]
        guard kinds == pair else { return false }
        let pan = (gestureRecognizer as? UIPanGestureRecognizer) ?? (other as? UIPanGestureRecognizer)
        return (pan?.minimumNumberOfTouches ?? 1) == 2
    }
}

/// Asks the render thread to measure the model once. The first frame after the ask is skipped: it may have been
/// prepared before the clip was attached.
nonisolated private final class PoseRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var root: SCNNode?
    private var skip = 0

    func request(_ root: SCNNode) {
        lock.withLock {
            self.root = root
            skip = 1
        }
    }

    func take() -> SCNNode? {
        lock.withLock {
            guard let pending = root else { return nil }
            if skip > 0 {
                skip -= 1
                return nil
            }
            root = nil
            return pending
        }
    }
}
