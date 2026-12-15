import SwiftUI
import UniformTypeIdentifiers

struct CreatorLink: View {
    enum Placement { case byline, about }
    let placement: Placement
    static let name = "Mert Cobanov"
    private static let website = URL(string: "https://cobanov.dev/")!

    var body: some View {
        Link(destination: Self.website) {
            switch placement {
            case .byline:
                Text("by \(Self.name)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            case .about:
                LabeledContent {
                    HStack(spacing: 5) {
                        Text(Self.name).fontWeight(.semibold)
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.tint)
                } label: {
                    Text("Made by").foregroundStyle(Color.primary)
                }
            }
        }
        .accessibilityLabel("Made by \(Self.name)")
        .accessibilityHint("Opens cobanov.dev")
    }
}

struct HomeView: View {
    @State private var showingAR = false
    @Environment(Library.self) private var library
    @Environment(Router.self) private var router

    @Environment(\.colorScheme) private var scheme

    private static func image(_ name: String) -> UIImage? {
        Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "dist")
            .flatMap { UIImage(contentsOfFile: $0.path) }
    }

    private func sample(_ model: ModelSource, preview: String) -> some View {
        Button { router.path.append(model) } label: {
            VStack(spacing: 0) {
                if let image = Self.image(preview) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity).frame(height: 154)
                        .background(Backdrop(dark: scheme == .dark))
                }
                HStack {
                    Text(model.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 2)
                    Text("GLB").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                .padding(12)
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(.rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.18)) }
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            List {
                Section {
                    Button { router.picking = true } label: {
                        VStack(spacing: 14) {
                            if router.importing {
                                ProgressView()
                            } else {
                                Label("Open Model", systemImage: "folder.badge.plus")
                                    .font(.headline).foregroundStyle(.black)
                                    .padding(.horizontal, 22).frame(minHeight: 48)
                                    .background(Backdrop.tile, in: .rect(cornerRadius: 10))
                            }
                            Text("Select one model and its textures together, or open a ZIP.")
                                .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.secondary)
                                .frame(maxWidth: 320)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 26)
                        .background {
                            Canvas { context, size in
                                var dots = Path()
                                for x in stride(from: 4.0, to: size.width, by: 16) {
                                    for y in stride(from: 4.0, to: size.height, by: 16) {
                                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5))
                                    }
                                }
                                context.fill(dots, with: .color(.secondary.opacity(0.25)))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets())
                    .disabled(router.importing)
                }

                if !library.items.isEmpty {
                    Section("Recent") {
                        ForEach(library.recent) { item in
                            let source = library.source(item)
                            NavigationLink(value: source) {
                                ModelRow(title: item.name,
                                         detail: "\(Format.bytes(item.size)) · \(Format.day(item.openedAt))",
                                         thumbnail: library.thumbnail(for: source))
                            }
                            .swipeActions {
                                Button("Delete", role: .destructive) { library.remove(item) }
                            }
                            .contextMenu {
                                Button("Share File", systemImage: "square.and.arrow.up") { Share.present([source.url]) }
                                Button("Delete", systemImage: "trash", role: .destructive) { library.remove(item) }
                            }
                        }
                    }
                }

                Section("Sample models") {
                    HStack(spacing: 12) {
                        sample(.turbine, preview: "turbine-thumb.webp")
                        sample(.sample, preview: "camera-thumb.png")
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .scrollContentBackground(.hidden)
            .background(scheme == .dark ? Color(red: 0.055, green: 0.063, blue: 0.071) : Color(.systemGroupedBackground))
            // Catalyst uses the native window title instead of the principal toolbar view.
            .navigationTitle(Platform.isMac ? "Orbit by \(CreatorLink.name)" : "Orbit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 7) {
                        if let mark = Self.image("icon.png") {
                            Image(uiImage: mark).resizable().frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 7))
                        }
                        Text("Orbit").font(.title3.bold())
                        CreatorLink(placement: .byline)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { router.showSettings = true }
                }
            }
            .navigationDestination(for: ModelSource.self) { source in
                let ext = source.url.pathExtension.lowercased()
                if !source.companions.isEmpty || !["glb","gltf","stl","obj"].contains(ext) {
                    ExtendedViewer(source: source)
                        .toolbar(.hidden, for: .navigationBar)
                        .overlay(alignment: .bottom) {
                            #if !targetEnvironment(macCatalyst) && !targetEnvironment(simulator)
                            if ext == "usdz", USDPreview.supported {
                                Button("View in AR", systemImage: "arkit") { showingAR = true }
                                    .buttonStyle(.borderedProminent).padding(.bottom, 16)
                            }
                            #endif
                        }
                        .sheet(isPresented: $showingAR) { USDPreview(url: source.url) }
                        .onAppear { library.touch(source) }
                } else {
                    ViewerView(source: source)
                }
            }
        }
        .onDrop(of: UTType.models, isTargeted: nil) { router.open(dropped: $0, into: library) }
        .fileImporter(isPresented: $router.picking, allowedContentTypes: UTType.selection, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let url): router.open(url, into: library)
            case .failure(let error): router.error = error.localizedDescription
            }
        }
        .sheet(isPresented: $router.showSettings) { SettingsView() }
        #if DEBUG
        .task {
            // Simulator checks: `-open sample` or `-open /path/to/file.glb`.
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-settings") { router.showSettings = true }
            if let index = args.firstIndex(of: "-open"), index + 1 < args.count {
                let value = args[index + 1]
                if value == "sample" || value == "turbine" { router.path = [value == "sample" ? .sample : .turbine] } else { router.open(URL(fileURLWithPath: value), into: library) }
            }
        }
        #endif
        .alert("Couldn't Open the File", isPresented: Binding(get: { router.error != nil }, set: { if !$0 { router.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(router.error ?? "")
        }
    }
}

struct ModelRow: View {
    let title: String
    let detail: String
    let thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else {
                    Image(systemName: "cube")
                        .font(.system(size: 20))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(.tertiarySystemFill))
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(.rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).lineLimit(2)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

enum Format {
    static let locale = Locale(identifier: "en_US")

    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file).locale(locale))
    }

    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: .now)).day ?? 0
        if days < 7 { return date.formatted(.dateTime.locale(locale).weekday(.wide)) }
        if calendar.isDate(date, equalTo: .now, toGranularity: .year) {
            return date.formatted(.dateTime.locale(locale).weekday(.abbreviated).month(.abbreviated).day())
        }
        return date.formatted(.dateTime.locale(locale).month(.abbreviated).day().year())
    }

    static func seconds(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    static func dimensions(_ size: SIMD3<Float>) -> String {
        let largest = max(size.x, size.y, size.z)
        let (scale, unit): (Float, String) = largest >= 1 ? (1, "m") : largest >= 0.01 ? (100, "cm") : (1000, "mm")
        func number(_ value: Float) -> String {
            Double(value * scale).formatted(.number.locale(locale).precision(.fractionLength(0...2)))
        }
        return "\(number(size.x)) × \(number(size.y)) × \(number(size.z)) \(unit)"
    }
}
