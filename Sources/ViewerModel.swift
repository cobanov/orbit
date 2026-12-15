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
    /// The clips chosen to play, one after another, in the order the file lists them. Never empty while there are clips.
    private(set) var queue: [Int] = []
    var playing = false {
        didSet {
            if playing, !oldValue, duration > 0, time >= duration - 0.0001 {
                // Ended on the last chosen clip: start the run again from the first.
                if let first = queue.first, first != clipIndex { show(first) } else { seek(0) }
            }
            keepAwake()
            wake()
        }
    }
    private(set) var time: Double = 0
    var speed: Double = 1
    var loops = true
    var autoRotate = false { didSet { keepAwake(); wake() } }
    /// Bars and status bar hidden by a tap, for a clean look at the model.
    var chromeHidden = false
    enum Surface: String, CaseIterable {
        case material = "Material", clay = "Clay", wireframe = "Wireframe"
    }

    enum Angle: String, CaseIterable {
        case home = "Home", front = "Front", rear = "Rear", right = "Right", left = "Left", top = "Top", bottom = "Bottom"

        var pose: (yaw: Float, pitch: Float) {
            switch self {
            case .home: (0.62, 0.32)
            case .front: (0, 0)
            case .rear: (.pi, 0)
            case .left: (-.pi / 2, 0)
            case .right: (.pi / 2, 0)
            case .top: (0, OrbitCamera.pitchRange.upperBound)
            case .bottom: (0, OrbitCamera.pitchRange.lowerBound)
            }
        }
    }

    @ObservationIgnored private var surfaces: [(SCNGeometry, [SCNMaterial])] = []
    @ObservationIgnored private var angle = Angle.home
    var mode = Surface.material { didSet { applySurface() } }
    var wireframe: Bool {
        get { mode == .wireframe }
        set { mode = newValue ? .wireframe : .material }
    }
    var skeleton = false { didSet { updateDebug() } }
    var scrubbing = false { didSet { wake() } }

    var isSkinned: Bool { (stats?.skins ?? 0) > 0 }
    var duration: Double { clips.indices.contains(clipIndex) ? clips[clipIndex].duration : 0 }
    var clipName: String { clips.indices.contains(clipIndex) ? clips[clipIndex].name : "" }

    /// Called with a framed picture of the model shortly after it appears; the library keeps it as the thumbnail.
    @ObservationIgnored var onThumbnail: ((UIImage) -> Void)?
    @ObservationIgnored var dark = false

    @ObservationIgnored let view: CanvasView
    @ObservationIgnored private let cameraNode = SCNNode()
    @ObservationIgnored private var stage: Stage.Nodes?
    @ObservationIgnored private var revealed = false
    @ObservationIgnored private var orbit = OrbitCamera()
    @ObservationIgnored private var extent = Extent(min: -.one, max: .one, points: [])
    /// The safe area the model was last framed for with the bars showing. Hiding them changes the safe area, but the
    /// model should stay where it is.
    @ObservationIgnored private var framedInsets = UIEdgeInsets.zero
    /// Moments of the first clip still to be measured before the model is shown, and what they have measured so far.
    @ObservationIgnored private var samples: [Double] = []
    @ObservationIgnored private var sampled: Extent?
    @ObservationIgnored private let driver = Driver()
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval = 0
    @ObservationIgnored private var stillSince: CFTimeInterval?
    @ObservationIgnored private var touches = 0
    @ObservationIgnored private var pinchStart: Float = 1
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var stopped = false

    init() {
        #if targetEnvironment(macCatalyst)
        view = CanvasView(frame: .zero)   // Metal is the only renderer there
        #else
        view = CanvasView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        #endif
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
        view.onLayout = { [weak self] in self?.viewResized() }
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
        // Capture only the model, before Stage adds the shadow receiver.
        var seen = Set<ObjectIdentifier>()
        scene.rootNode.enumerateHierarchy { node, _ in
            if let geometry = node.geometry, seen.insert(ObjectIdentifier(geometry)).inserted {
                self.surfaces.append((geometry, geometry.materials))
            }
        }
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
            // An animated model can move far outside the shape it has at rest, and its first frame alone doesn't
            // show how far (a turning head, a swinging tail). While it is hidden, measure it at a few moments across
            // the first clip and frame them all. If SceneKit draws no frames, it is shown as framed at rest.
            let count = duration > 0 ? 8 : 1
            samples = (0..<count).map { duration * Double($0) / Double(count) }
            measureNextSample()
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                self?.finishSampling()
            }
        }
        wake()
    }

    private func measureNextSample() {
        guard let root = view.scene?.rootNode, let next = samples.first else { return }
        view.sceneTime = next
        driver.measurePose(of: root)
        wake()
    }

    fileprivate func measured(_ posed: Extent) {
        guard !revealed, !stopped, !samples.isEmpty else { return }
        samples.removeFirst()
        sampled = sampled.map { $0.union(posed) } ?? posed
        if samples.isEmpty { finishSampling() } else { measureNextSample() }
    }

    private func finishSampling() {
        guard !revealed, !stopped else { return }
        samples = []
        if let sampled {
            extent = sampled
            if let stage, let lens = cameraNode.camera {
                Stage.fit(stage, lens: lens, center: sampled.center, radius: sampled.radius, floorY: sampled.min.y)
            }
            frameModel()
            applyCamera()
        }
        seek(0)
        playing = true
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
        driver.reportNextFrame()
        wake()
    }

    /// The first frame drawn after the reveal: the model is on screen, so once the fade has run the picture is the
    /// thumbnail. A heavy model may take a while to reach this point; a fixed delay would catch an empty view.
    fileprivate func frameDrawn() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !self.stopped, let image = self.picture() else { return }
            self.onThumbnail?(image)
        }
    }

    /// Rotation, Split View or a new safe area: frame again for the new shape, keeping the user's own view.
    private func viewResized() {
        guard stage != nil, !stopped else { return }
        frameModel(keepView: true)
        applyCamera()
        wake()
    }

    private func frameModel(keepView: Bool = false) {
        let size = view.bounds.size
        let aspect = size.width > 0 && size.height > 0 ? Float(size.width / size.height) : 0.5
        let fov = Float(cameraNode.camera?.fieldOfView ?? 32) * .pi / 180
        // Keep the model clear of the navigation bar above and the animation bar below.
        if !chromeHidden { framedInsets = view.safeAreaInsets }
        let height = Float(max(size.height, 1))
        let top = Float(framedInsets.top) + 76
        let bottom = Float(framedInsets.bottom) + (clips.isEmpty ? 24 : 120)
        let band = size.height > 0 ? max((height - top - bottom) / height, 0.4) : 0.7
        let lift = size.height > 0 ? (bottom - top) / height : 0
        orbit.frame(extent, aspect: aspect, fovY: fov, band: band, lift: lift, keepView: keepView,
                    yaw: angle.pose.yaw, pitch: angle.pose.pitch)
    }

    func stop() {
        stopped = true
        playing = false
        keepAwake()
        link?.invalidate()
        link = nil
    }

    // MARK: Animation

    /// Plays only this clip, from its start.
    func select(_ index: Int) {
        guard clips.indices.contains(index) else { return }
        queue = [index]
        show(index)
    }

    /// Adds the clip to the ones that play in turn, or takes it out. The last one stays. Taking out the clip that is
    /// playing moves on to the next one.
    func toggle(_ index: Int) {
        guard clips.indices.contains(index) else { return }
        if let at = queue.firstIndex(of: index) {
            guard queue.count > 1 else { return }
            queue.remove(at: at)
            if index == clipIndex, let next = queue.first(where: { $0 > index }) ?? queue.first { show(next) }
        } else {
            queue.append(index)
            queue.sort()
        }
    }

    /// Chooses every clip; the one playing carries on.
    func selectAll() { queue = Array(clips.indices) }

    /// Keeps only the clip that is playing, since one always stays.
    func clearAll() { if !clips.isEmpty { queue = [clipIndex] } }

    /// Where the run of chosen clips stands, in seconds, and how long it is.
    var runTime: Double { queue.prefix(while: { $0 != clipIndex }).reduce(0) { $0 + clips[$1].duration } + time }
    var runDuration: Double { queue.reduce(0) { $0 + clips[$1].duration } }

    /// Goes to a moment of one of the chosen clips.
    func seek(clip index: Int, to seconds: Double) {
        guard queue.contains(index) else { return }
        if index != clipIndex { show(index) }
        seek(seconds)
    }

    /// Goes to a moment of the whole run.
    func seekRun(_ seconds: Double) {
        var rest = min(max(seconds, 0), runDuration)
        for index in queue {
            if rest <= clips[index].duration || index == queue.last { return seek(clip: index, to: rest) }
            rest -= clips[index].duration
        }
    }

    /// The chosen clip after the one playing, back to the first when looping; nil at the end of the run.
    private var nextClip: Int? {
        queue.first(where: { $0 > clipIndex }) ?? (loops ? queue.first : nil)
    }

    /// Puts the clip on the model and goes to its start.
    private func show(_ index: Int) {
        guard let root = view.scene?.rootNode else { return }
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

    /// The screen stays on while something plays or turns, so a looping clip isn't cut off by auto-lock.
    private func keepAwake() {
        UIApplication.shared.isIdleTimerDisabled = !stopped && (playing || autoRotate)
    }

    func setAngle(_ next: Angle) {
        angle = next
        autoRotate = false
        frameModel()
        applyCamera()
        wake()
    }

    func resetView() {
        angle = .home
        autoRotate = false
        frameModel(keepView: true)
        orbit.goHome()
        wake()
    }

    private func applySurface() {
        let material = SCNMaterial()
        material.isDoubleSided = true
        material.lightingModel = wireframe ? .constant : .physicallyBased
        material.fillMode = wireframe ? .lines : .fill
        material.diffuse.contents = wireframe ? UIColor(Backdrop.tile) : UIColor(red: 0.59, green: 0.63, blue: 0.69, alpha: 1)
        material.roughness.contents = 0.68
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        for (geometry, original) in surfaces {
            geometry.materials = mode == .material ? original : [material]
        }
        SCNTransaction.commit()
        updateDebug()
    }

    private func updateDebug() {
        var options: SCNDebugOptions = []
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

        var moving = orbit.step(Float(dt), autoRotate: autoRotate, touching: touches > 0)
        if playing, !scrubbing, duration > 0 {
            var next = time + dt * speed
            if next >= duration {
                if let following = nextClip {
                    let carry = next - duration
                    if following != clipIndex { show(following) }
                    next = min(carry, duration)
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
            if Self.moves(gesture) { move(by: d) } else { orbit.orbit(dx: Float(d.x) * k, dy: Float(d.y) * k) }
        case .ended, .cancelled, .failed:
            touches = max(touches - 1, 0)
            if gesture.state == .ended, !Self.moves(gesture) {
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
            move(by: d)
        case .ended, .cancelled, .failed:
            touches = max(touches - 1, 0)
            wake()
        default: break
        }
    }

    /// With a mouse or trackpad, a drag holding ⌥ or ⇧ moves the model instead of turning it.
    private static func moves(_ gesture: UIGestureRecognizer) -> Bool {
        !gesture.modifierFlags.intersection([.alternate, .shift]).isEmpty
    }

    private func move(by d: CGPoint) {
        let fov = Float(cameraNode.camera?.fieldOfView ?? 32) * .pi / 180
        let perPoint = 2 * orbit.pose.distance * tan(fov / 2) / Float(max(view.bounds.height, 1))
        let right = cameraNode.simdWorldRight
        let up = cameraNode.simdWorldUp
        orbit.pan(by: (-Float(d.x) * right + Float(d.y) * up) * perPoint)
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

    /// A mouse wheel or two fingers on a trackpad zoom: away from you closer, toward you farther.
    fileprivate func scrollZoom(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            touches += 1
            orbit.stop()
            wake()
        case .changed:
            let dy = Float(gesture.translation(in: view).y)
            gesture.setTranslation(.zero, in: view)
            orbit.zoom(to: orbit.pose.distance * exp(-dy * 0.005))
        case .ended, .cancelled, .failed:
            touches = max(touches - 1, 0)
            wake()
        default: break
        }
    }

    fileprivate func doubleTap() {
        resetView()
    }

    fileprivate func singleTap() {
        guard phase == .ready else { return }
        withAnimation(.easeInOut(duration: 0.25)) { chromeHidden.toggle() }
    }
}

/// Target for the gestures and the display link, so neither keeps the model alive.
private final class Driver: NSObject, UIGestureRecognizerDelegate, SCNSceneRendererDelegate {
    weak var owner: ViewerModel?
    private let pose = OneShot<SCNNode>()
    private let frame = OneShot<Bool>()

    /// The first frame after the ask is skipped: it may have been prepared before the new time was set.
    func measurePose(of root: SCNNode) { pose.arm(root, skipping: 1) }
    func reportNextFrame() { frame.arm(true) }

    /// Runs on SceneKit's render thread, where the presentation tree holds the pose just applied.
    nonisolated func renderer(_ renderer: any SCNSceneRenderer, didApplyAnimationsAtTime time: TimeInterval) {
        guard let root = pose.take(), let extent = Extent.of(root, posed: true) else { return }
        Task { @MainActor [weak self] in self?.owner?.measured(extent) }
    }

    nonisolated func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        guard frame.take() != nil else { return }
        Task { @MainActor [weak self] in self?.owner?.frameDrawn() }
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
        // With a mouse or trackpad (a Mac, an iPad with a keyboard): drag to turn, ⌥-drag to move, scroll to zoom.
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrollZoom(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.maximumNumberOfTouches = 0
        var gestures: [UIGestureRecognizer] = [orbit, move, pinch, tap, scroll]
        // A tap hides the bars on iPhone and iPad. A Mac window keeps its toolbar: a click there is just a click.
        if !Platform.isMac {
            let single = UITapGestureRecognizer(target: self, action: #selector(singleTap(_:)))
            single.require(toFail: tap)
            gestures.append(single)
        }
        for gesture in gestures {
            gesture.delegate = self
            view.addGestureRecognizer(gesture)
        }
    }

    @objc func tick(_ link: CADisplayLink) { owner?.tick(link) }
    @objc func orbitPan(_ gesture: UIPanGestureRecognizer) { owner?.orbitPan(gesture) }
    @objc func movePan(_ gesture: UIPanGestureRecognizer) { owner?.movePan(gesture) }
    @objc func pinch(_ gesture: UIPinchGestureRecognizer) { owner?.pinch(gesture) }
    @objc func doubleTap(_ gesture: UITapGestureRecognizer) { owner?.doubleTap() }
    @objc func singleTap(_ gesture: UITapGestureRecognizer) { owner?.singleTap() }
    @objc func scrollZoom(_ gesture: UIPanGestureRecognizer) { owner?.scrollZoom(gesture) }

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

/// A value handed to SceneKit's render thread once, after it has drawn `skipping` frames.
nonisolated private final class OneShot<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?
    private var skip = 0

    func arm(_ value: Value, skipping frames: Int = 0) {
        lock.withLock {
            self.value = value
            skip = frames
        }
    }

    func take() -> Value? {
        lock.withLock {
            guard let pending = value else { return nil }
            if skip > 0 {
                skip -= 1
                return nil
            }
            value = nil
            return pending
        }
    }
}

/// The 3D view. Tells its owner when its size or safe area changes, so the model can be framed again.
final class CanvasView: SCNView {
    var onLayout: (() -> Void)?
    private var laidOut: (size: CGSize, insets: UIEdgeInsets)?

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if let last = laidOut, last.size == bounds.size, last.insets == safeAreaInsets { return }
        laidOut = (bounds.size, safeAreaInsets)
        onLayout?()
    }
}
