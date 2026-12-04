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
                    Text(fraction > 0.01 ? "Loading \(Int(fraction * 100))%" : "Loading")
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
        .overlay(alignment: .bottom) {
            if viewer.phase == .ready, !viewer.clips.isEmpty {
                AnimationBar(viewer: viewer)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Info", systemImage: "info.circle") { showInfo = true }
                    .disabled(viewer.stats == nil)
                Menu("More", systemImage: "ellipsis") {
                    Button("Reset View", systemImage: "scope") { viewer.resetView() }
                    Toggle("Auto-Rotate", systemImage: "rotate.3d", isOn: $viewer.autoRotate)
                    Toggle("Wireframe", systemImage: "cube.transparent", isOn: $viewer.wireframe)
                    if viewer.isSkinned {
                        Toggle("Show Skeleton", systemImage: "figure.walk", isOn: $viewer.skeleton)
                    }
                    Divider()
                    Button("Snapshot", systemImage: "camera") {
                        if let image = viewer.picture() { Share.present([image]) }
                    }
                    Button("Share File", systemImage: "square.and.arrow.up") { Share.present([source.url]) }
                }
                .disabled(viewer.phase != .ready)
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
            if arguments.contains("-skeleton") { viewer.skeleton = true }
            if arguments.contains("-wireframe") { viewer.wireframe = true }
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

    static let tile = Color(red: 0.761, green: 0.255, blue: 0.047)

    static func colors(dark: Bool) -> [UIColor] {
        dark ? [UIColor(white: 0.17, alpha: 1), UIColor(white: 0.05, alpha: 1)]
             : [UIColor(white: 0.985, alpha: 1), UIColor(red: 0.886, green: 0.886, blue: 0.906, alpha: 1)]
    }

    var body: some View {
        LinearGradient(colors: Self.colors(dark: dark).map(Color.init), startPoint: .top, endPoint: .bottom)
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
                        .frame(width: 44, height: 44)
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(viewer.playing ? "Pause" : "Play")
                Slider(value: Binding(get: { viewer.time }, set: { viewer.seek($0) }),
                       in: 0...max(viewer.duration, 0.001)) { editing in
                    viewer.scrubbing = editing
                }
                .accessibilityLabel("Time")
            }
            HStack(spacing: 12) {
                if viewer.clips.count > 1 {
                    Menu {
                        Picker("Animation", selection: Binding(get: { viewer.clipIndex }, set: { viewer.select($0) })) {
                            ForEach(viewer.clips) { clip in Text(clip.name).tag(clip.id) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(viewer.clipName).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                } else {
                    Text(viewer.clipName).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                Text("\(Format.seconds(viewer.time)) / \(Format.seconds(viewer.duration)) s")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .layoutPriority(1)
                Spacer(minLength: 0)
                Menu {
                    Picker("Speed", selection: $viewer.speed) {
                        ForEach(Self.speeds, id: \.self) { Text(Self.label($0)).tag($0) }
                    }
                } label: {
                    Text(Self.label(viewer.speed))
                        .font(.subheadline.weight(.semibold))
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
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }

    private static func label(_ speed: Double) -> String {
        speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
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
                    LabeledContent("Format", value: stats.isBinary ? "glTF Binary" : "glTF")
                    LabeledContent("glTF Version", value: stats.version)
                    if let generator = stats.generator { LabeledContent("Made With", value: generator) }
                    if let copyright = stats.copyright { LabeledContent("Copyright", value: copyright) }
                }
                Section("Geometry") {
                    LabeledContent("Triangles", value: stats.triangles.formatted())
                    LabeledContent("Vertices", value: stats.vertices.formatted())
                    LabeledContent("Meshes", value: stats.meshes.formatted())
                    LabeledContent("Materials", value: stats.materials.formatted())
                    LabeledContent("Textures", value: stats.textures.formatted())
                    LabeledContent("Dimensions", value: Format.dimensions(stats.size))
                }
                if !stats.clips.isEmpty || stats.skins > 0 || stats.morphTargets > 0 {
                    Section("Animation") {
                        ForEach(stats.clips, id: \.self) { clip in
                            LabeledContent(clip.name, value: "\(Format.seconds(clip.duration)) s")
                        }
                        if stats.skins > 0 {
                            LabeledContent("Skeletons", value: stats.skins.formatted())
                            LabeledContent("Bones", value: stats.joints.formatted())
                        }
                        if stats.morphTargets > 0 {
                            LabeledContent("Morph Targets", value: stats.morphTargets.formatted())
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
    @AppStorage("darkTheme") private var darkTheme = false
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
                    LabeledContent("Version", value: version)
                    Link("Privacy Policy", destination: URL(string: "https://orbit.cobanov.dev/privacy")!)
                    Link("Support", destination: URL(string: "https://orbit.cobanov.dev/support")!)
                    Text("glTF loading by GLTFKit2 (MIT License).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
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
