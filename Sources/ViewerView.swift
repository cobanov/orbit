import SceneKit
import SwiftUI

struct ViewerView: View {
    let source: ModelSource
    @Environment(Library.self) private var library
    @Environment(\.colorScheme) private var colorScheme
    @State private var viewer = ViewerModel()
    @State private var showInfo = false

    var body: some View {
        @Bindable var viewer = viewer
        ZStack {
            Backdrop(dark: colorScheme == .dark).ignoresSafeArea()
            SceneCanvas(view: viewer.view).ignoresSafeArea()
            switch viewer.phase {
            case .loading(let fraction):
                VStack(spacing: 12) {
                    ProgressView()
                    Text(String(localized: "Loading") + (fraction > 0.01 ? " \(Int(fraction * 100))%" : ""))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            case .failed(let message):
                ContentUnavailableView {
                    Label("Couldn't Open the Model", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                }
            case .ready:
                EmptyView()
            }
        }
        .overlay(alignment: .top) {
            if viewer.phase == .ready, !viewer.chromeHidden {
                HStack(spacing: 8) {
                    Picker("Shading", selection: $viewer.mode) {
                        ForEach(ViewerModel.Surface.allCases, id: \.self) { surface in
                            Text(LocalizedStringKey(surface.rawValue)).tag(surface)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 300)
                    Menu("Camera angle", systemImage: "viewfinder") {
                        Button("Reset View", systemImage: "scope") { viewer.resetView() }
                        Divider()
                        ForEach(ViewerModel.Angle.allCases.dropFirst(), id: \.self) { angle in
                            Button(LocalizedStringKey(angle.rawValue)) { viewer.setAngle(angle) }
                        }
                    }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .background(.thinMaterial, in: .circle)
                }
                .padding(.horizontal, 12).padding(.top, 6)
            }
        }
        .overlay(alignment: .bottom) {
            if viewer.phase == .ready, !viewer.clips.isEmpty, !viewer.chromeHidden {
                AnimationBar(viewer: viewer)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(Chrome(hidden: viewer.chromeHidden))
        // The buttons appear once the model is ready rather than switching from disabled to enabled: on a Mac they
        // are AppKit toolbar items, and changing one while the window lays out its toolbar crashes AppKit.
        .toolbar {
            if viewer.phase == .ready {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Info", systemImage: "info.circle") { showInfo = true }
                    Menu("More", systemImage: "ellipsis") {
                        Button("Reset View", systemImage: "scope") { viewer.resetView() }
                        Toggle("Auto-Rotate", systemImage: "rotate.3d", isOn: $viewer.autoRotate)
                        if viewer.isSkinned {
                            Toggle("Show Skeleton", systemImage: "figure.walk", isOn: $viewer.skeleton)
                        }
                        Divider()
                        Button("Snapshot", systemImage: "camera") {
                            if let image = viewer.picture() { Share.present([image]) }
                        }
                        Button("Share File", systemImage: "square.and.arrow.up") { Share.present([source.url]) }
                    }
                }
            }
        }
        .sheet(isPresented: $showInfo) {
            if let stats = viewer.stats { InfoSheet(stats: stats) }
        }
        .task {
            viewer.dark = colorScheme == .dark
            viewer.onThumbnail = { [library, source] image in library.saveThumbnail(image, for: source) }
            library.touch(source)
            await viewer.load(source)
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            if let i = arguments.firstIndex(of: "-clip"), i + 1 < arguments.count, let clip = Int(arguments[i + 1]) {
                try? await Task.sleep(for: .seconds(1))
                viewer.select(clip)
            }
            if let i = arguments.firstIndex(of: "-clips"), i + 1 < arguments.count {
                try? await Task.sleep(for: .seconds(1))
                for clip in arguments[i + 1].split(separator: ",").compactMap({ Int($0) }) { viewer.toggle(clip) }
            }
            if arguments.contains("-skeleton") { viewer.skeleton = true }
            if arguments.contains("-wireframe") { viewer.wireframe = true }
            if arguments.contains("-hideChrome") {
                try? await Task.sleep(for: .seconds(1.5))
                viewer.chromeHidden = true
            }
            if ProcessInfo.processInfo.arguments.contains("-landscape") {
                try? await Task.sleep(for: .seconds(2))
                let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
                scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
            if ProcessInfo.processInfo.arguments.contains("-info") {
                try? await Task.sleep(for: .seconds(1))
                showInfo = true
            }
            #endif
        }
        .onChange(of: colorScheme) { viewer.dark = colorScheme == .dark }
        .onDisappear { viewer.stop() }
    }
}

struct SceneCanvas: UIViewRepresentable {
    let view: SCNView
    func makeUIView(context: Context) -> SCNView { view }
    func updateUIView(_ uiView: SCNView, context: Context) {}
}

/// The soft gradient the model floats in front of.
struct Backdrop: View {
    let dark: Bool

    static let tile = Color(red: 0.753, green: 0.969, blue: 0.412)

    static func colors(dark: Bool) -> [UIColor] {
        dark ? [UIColor(red: 0.16, green: 0.185, blue: 0.2, alpha: 1), UIColor(red: 0.05, green: 0.06, blue: 0.07, alpha: 1)]
             : [UIColor(white: 0.985, alpha: 1), UIColor(red: 0.886, green: 0.886, blue: 0.906, alpha: 1)]
    }

    var body: some View {
        LinearGradient(colors: Self.colors(dark: dark).map(Color.init), startPoint: .top, endPoint: .bottom)
    }
}

/// On iPhone and iPad the bars float over the model, and a tap on the model hides them. A Mac window keeps its own
/// toolbar as AppKit lays it out: changing it from here sends that layout round in circles.
private struct Chrome: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content
        #else
        content
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(hidden ? .hidden : .visible, for: .navigationBar)
            .statusBarHidden(hidden)
            .persistentSystemOverlays(hidden ? .hidden : .automatic)
        #endif
    }
}

/// A Mac draws buttons and menus as AppKit controls with borders and arrows. In the bar they should look as they do
/// on iPhone: tinted symbols and words that SwiftUI draws itself.
private struct MacControls: ViewModifier {
    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content
            .buttonStyle(.plain)
            .menuStyle(.button)
            .menuIndicator(.hidden)
        #else
        content
        #endif
    }
}

struct AnimationBar: View {
    @Bindable var viewer: ViewerModel
    private static let speeds: [Double] = [0.25, 0.5, 1, 1.5, 2]

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    viewer.playing.toggle()
                } label: {
                    Image(systemName: viewer.playing ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .frame(width: 44, height: 44)
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(viewer.playing ? "Pause" : "Play")
                .keyboardShortcut(.space, modifiers: [])
                ClipTimeline(viewer: viewer)
            }
            HStack(spacing: 12) {
                if viewer.clips.count > 1 {
                    // Tick several clips and they play one after another. The menu stays open so you can tick a few.
                    Menu {
                        Section {
                            Button("Select All", systemImage: "checklist.checked") { viewer.selectAll() }
                                .disabled(viewer.queue.count == viewer.clips.count)
                            Button("Clear All", systemImage: "checklist.unchecked") { viewer.clearAll() }
                                .disabled(viewer.queue.count == 1)
                        }
                        Section("Play in turn") {
                            ForEach(viewer.clips) { clip in
                                Toggle(isOn: Binding(get: { viewer.queue.contains(clip.id) },
                                                     set: { _ in viewer.toggle(clip.id) })) {
                                    Text(clip.name)
                                    Text("\(Format.seconds(clip.duration)) s")
                                }
                            }
                        }
                    } label: {
                        ClipLabel(viewer: viewer)
                    }
                    .menuActionDismissBehavior(.disabled)
                    .accessibilityLabel("Animations")
                } else {
                    Text(viewer.clipName).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                TimeLabel(viewer: viewer)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                Menu {
                    Picker("Speed", selection: $viewer.speed) {
                        ForEach(Self.speeds, id: \.self) { Text(Self.label($0)).tag($0) }
                    }
                } label: {
                    Text(Self.label(viewer.speed))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                        .monospacedDigit()
                        .frame(minWidth: 36)
                }
                .accessibilityLabel("Speed")
                Button {
                    viewer.loops.toggle()
                } label: {
                    Image(systemName: "repeat")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(viewer.loops ? Color.accentColor : Color.secondary)
                        .frame(width: 32, height: 28)
                }
                .accessibilityLabel(viewer.loops ? "Loop On" : "Loop Off")
            }
            .padding(.leading, 12)
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .frame(maxWidth: 560)
        .modifier(MacControls())
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }

    private static func label(_ speed: Double) -> String {
        speed.formatted(.number.locale(Format.locale).precision(.fractionLength(0...2))) + "×"
    }
}

// The time changes every frame while a clip plays, and the clip changes as chosen clips play in turn. Only these
// views read them, so the bar around them, with its menus, isn't rebuilt: a menu rebuilt while it is open can drop
// the tap on the item you chose.

private struct ClipLabel: View {
    let viewer: ViewerModel

    var body: some View {
        HStack(spacing: 4) {
            Text(viewer.clipName).lineLimit(1)
            if viewer.queue.count > 1, let place = viewer.queue.firstIndex(of: viewer.clipIndex) {
                Text("\(place + 1)/\(viewer.queue.count)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.tint)
    }
}

/// The run of chosen clips on one line, a segment for each, with a playhead you can drag or tap. Segments are as long
/// as their clips, but never too short to see.
private struct ClipTimeline: View {
    let viewer: ViewerModel
    private let gap: CGFloat = 4

    private struct Part: Identifiable {
        let id: Int        // place in the run
        let clip: Int
        let x: CGFloat
        let width: CGFloat
        let duration: Double
    }

    var body: some View {
        GeometryReader { geometry in
            let parts = layout(width: geometry.size.width)
            let place = viewer.queue.firstIndex(of: viewer.clipIndex) ?? 0
            let done = viewer.duration > 0 ? viewer.time / viewer.duration : 0
            let head = parts.indices.contains(place) ? parts[place].x + parts[place].width * done : 0
            let thickness: CGFloat = viewer.scrubbing ? 10 : 6
            ZStack(alignment: .leading) {
                ForEach(parts) { part in
                    let filled = part.id < place ? part.width : part.id == place ? part.width * done : 0
                    Capsule().fill(Color(uiColor: .systemFill))
                        .frame(width: part.width, height: thickness)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.accentColor).frame(width: filled, height: thickness)
                        }
                        .offset(x: part.x)
                }
                Capsule().fill(.white)
                    .frame(width: 6, height: viewer.scrubbing ? 28 : 22)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .offset(x: head - 3)
            }
            .frame(maxHeight: .infinity)
            .animation(.easeOut(duration: 0.15), value: viewer.scrubbing)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    viewer.scrubbing = true
                    let x = drag.location.x
                    guard let part = parts.first(where: { x <= $0.x + $0.width + gap / 2 }) ?? parts.last else { return }
                    viewer.seek(clip: part.clip, to: min(max((x - part.x) / part.width, 0), 1) * part.duration)
                }
                .onEnded { _ in viewer.scrubbing = false })
        }
        .frame(height: 44)
        .sensoryFeedback(.selection, trigger: viewer.clipIndex) { _, _ in viewer.scrubbing }
        .accessibilityElement()
        .accessibilityLabel("Time")
        .accessibilityValue("\(Format.seconds(viewer.runTime)) of \(Format.seconds(viewer.runDuration)) seconds, \(viewer.clipName)")
        .accessibilityAdjustableAction { direction in
            let step = viewer.runDuration / 10
            viewer.seekRun(viewer.runTime + (direction == .increment ? step : -step))
        }
    }

    private func layout(width: CGFloat) -> [Part] {
        let durations = viewer.queue.map { viewer.clips[$0].duration }
        guard !durations.isEmpty else { return [] }
        let count = CGFloat(durations.count)
        let room = max(width - gap * (count - 1), 0)
        let shortest = min(10, room / count)
        let total = durations.reduce(0, +)
        var x: CGFloat = 0
        return durations.enumerated().map { place, duration in
            let share = total > 0 ? duration / total : 1 / Double(count)
            let width = shortest + (room - shortest * count) * share
            defer { x += width + gap }
            return Part(id: place, clip: viewer.queue[place], x: x, width: width, duration: duration)
        }
    }
}

private struct TimeLabel: View {
    let viewer: ViewerModel

    var body: some View {
        Text("\(Format.seconds(viewer.runTime)) / \(Format.seconds(viewer.runDuration)) s")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }
}

struct InfoSheet: View {
    let stats: ModelStats
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("File") {
                    LabeledContent("Name", value: stats.fileName)
                    LabeledContent("Size", value: Format.bytes(stats.fileSize))
                    LabeledContent("Format", value: stats.format)
                    if let version = stats.version { LabeledContent("glTF Version", value: version) }
                    if let generator = stats.generator { LabeledContent("Made With", value: generator) }
                    if let copyright = stats.copyright { LabeledContent("Copyright", value: copyright) }
                }
                Section("Geometry") {
                    LabeledContent("Triangles", value: stats.triangles.formatted(.number.locale(Format.locale)))
                    LabeledContent("Vertices", value: stats.vertices.formatted(.number.locale(Format.locale)))
                    LabeledContent("Meshes", value: stats.meshes.formatted(.number.locale(Format.locale)))
                    LabeledContent("Materials", value: stats.materials.formatted(.number.locale(Format.locale)))
                    LabeledContent("Textures", value: stats.textures.formatted(.number.locale(Format.locale)))
                    LabeledContent("Dimensions", value: Format.dimensions(stats.size))
                }
                if !stats.clips.isEmpty || stats.skins > 0 || stats.morphTargets > 0 {
                    Section("Animation") {
                        ForEach(stats.clips, id: \.self) { clip in
                            LabeledContent(clip.name, value: "\(Format.seconds(clip.duration)) s")
                        }
                        if stats.skins > 0 {
                            LabeledContent("Skeletons", value: stats.skins.formatted(.number.locale(Format.locale)))
                            LabeledContent("Bones", value: stats.joints.formatted(.number.locale(Format.locale)))
                        }
                        if stats.morphTargets > 0 {
                            LabeledContent("Morph Targets", value: stats.morphTargets.formatted(.number.locale(Format.locale)))
                        }
                    }
                }
                if !stats.extensions.isEmpty {
                    Section("Extensions") {
                        ForEach(stats.extensions, id: \.self) { name in
                            Text(name).font(.subheadline.monospaced())
                        }
                    }
                }
            }
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct SettingsView: View {
    @AppStorage("darkTheme") private var darkTheme = true
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Dark Theme", isOn: $darkTheme)
                }
                Section {
                    Button("Clear Recents", role: .destructive) { confirmClear = true }
                        .disabled(library.items.isEmpty)
                } footer: {
                    Text("Files you open are kept in orbit so they open again in a tap. They never leave this device.")
                }
                Section("About") {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text("Mert Cobanov").fontWeight(.semibold).fixedSize()
                            Spacer()
                            CreatorContacts()
                        }
                        VStack(alignment: .leading) {
                            Text("Mert Cobanov").fontWeight(.semibold)
                            CreatorContacts()
                        }
                    }
                    LabeledContent("Version", value: version)
                    Link("Privacy Policy", destination: URL(string: "https://orbit.cobanov.dev/privacy")!)
                    Link("Support", destination: URL(string: "https://orbit.cobanov.dev/support")!)
                    Link("License and credits", destination: URL(string: "https://orbit.cobanov.dev/license")!)
                    Text("Free for noncommercial use.")
                    Text("PolyForm Noncommercial 1.0.0 · GLTFKit2 (MIT) · Open CASCADE (LGPL 2.1)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Couldn’t Update Recents", isPresented: Binding(
                get: { library.persistenceError != nil },
                set: { if !$0 { library.persistenceError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(library.persistenceError ?? "")
            }
            .confirmationDialog("Remove every recent model from orbit?", isPresented: $confirmClear,
                                titleVisibility: .visible) {
                Button("Clear Recents", role: .destructive) { library.removeAll() }
            }
        }
    }
}

enum Share {
    static func present(_ items: [Any]) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              var top = scene.keyWindow?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.maxX - 44, y: top.view.safeAreaInsets.top + 22, width: 1, height: 1)
        }
        top.present(sheet, animated: true)
    }
}

private struct CreatorContacts: View {
    var body: some View {
        HStack(spacing: 12) {
            Link("X", destination: URL(string: "https://x.com/mertcobanov")!)
                .accessibilityLabel("X, @mertcobanov")
            Link("GitHub", destination: URL(string: "https://github.com/cobanov")!)
                .accessibilityLabel("GitHub, cobanov")
            Link("Email", destination: URL(string: "mailto:mertcobanov@gmail.com")!)
                .accessibilityLabel("Email mertcobanov@gmail.com")
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.borderless)
        .fixedSize()
    }
}
