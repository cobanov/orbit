import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @State private var showingAR = false
    @Environment(Library.self) private var library
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            List {
                Section {
                    Button { router.picking = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "cube.transparent")
                                .font(.system(size: 24, weight: .medium))
                                .foregroundStyle(.white)
                                .frame(width: 52, height: 52)
                                .background(Backdrop.tile, in: .rect(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Open Model")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Color.primary)
                                Text("GLB, glTF, OBJ + MTL, STL, USDZ, 3MF, PLY, FBX, STEP, IGES, ZIP")
                                    .font(.subheadline)
                                    .foregroundStyle(Color.secondary)
                            }
                            Spacer()
                            if router.importing { ProgressView() }
                        }
                        .padding(.vertical, 4)
                    }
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

                Section {
                    NavigationLink(value: ModelSource.sample) {
                        ModelRow(title: "Camera", detail: String(localized: "Sample · 2 animations"),
                                 thumbnail: library.thumbnail(for: .sample))
                    }
                } header: {
                    Text("Sample")
                } footer: {
                    Text("Select one model and its textures together, or open a ZIP.")
                }
            }
            .navigationTitle("orbit")
            .toolbar {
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
                if value == "sample" { router.path = [.sample] } else { router.open(URL(fileURLWithPath: value), into: library) }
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
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: .now)).day ?? 0
        if days < 7 { return date.formatted(.dateTime.weekday(.wide)) }
        if calendar.isDate(date, equalTo: .now, toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    static func seconds(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    static func dimensions(_ size: SIMD3<Float>) -> String {
        let largest = max(size.x, size.y, size.z)
        let (scale, unit): (Float, String) = largest >= 1 ? (1, "m") : largest >= 0.01 ? (100, "cm") : (1000, "mm")
        func number(_ value: Float) -> String {
            Double(value * scale).formatted(.number.precision(.fractionLength(0...2)))
        }
        return "\(number(size.x)) × \(number(size.y)) × \(number(size.z)) \(unit)"
    }
}
