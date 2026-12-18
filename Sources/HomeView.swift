import SwiftUI
import UniformTypeIdentifiers

/// Use the window's available space, including in Split View and Stage Manager.
struct GalleryLayout {
    let columns: Int
    let maxWidth: CGFloat
    let previewHeight: CGFloat
    let spacing: CGFloat

    init(size: CGSize, accessibility: Bool) {
        let wide = size.width >= 840 && size.width > size.height
        columns = accessibility || size.width < 340 ? 1 : wide ? 4 : 2
        maxWidth = columns == 4 ? 1160 : columns == 2 ? 760 : 520
        spacing = size.width >= 700 ? 16 : 12
        let cardWidth = (min(size.width, maxWidth) - 40 - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        // Leave space for all four captions and the open panel on a tall tablet.
        let heightLimit = columns == 2 && size.width >= 700 ? max(150, size.height * 0.14) : 212
        previewHeight = min(212, heightLimit, max(112, cardWidth * 0.75))
    }
}

/// Preserve the native viewer for ordinary single-file models, including older Recents.
private struct SingleModelViewer: View {
    let source: ModelSource
    @Environment(Library.self) private var library
    @State private var draco: Bool?

    var body: some View {
        Group {
            if let draco {
                if draco {
                    ExtendedViewer(source: source)
                        .toolbar(.hidden, for: .navigationBar)
                        .onAppear { library.touch(source) }
                } else {
                    ViewerView(source: source)
                }
            } else {
                ProgressView()
            }
        }
        .task {
            let compressed = await ModelSource.usesDraco(source.url)
            if !Task.isCancelled { draco = compressed }
        }
    }
}

struct HomeView: View {
    @Environment(Library.self) private var library
    @Environment(Router.self) private var router

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    private static func image(_ name: String) -> UIImage? {
        UIImage(contentsOfFile: DemoModel.directory.appendingPathComponent(name).path)
    }

    private func sample(_ item: DemoModel, height: CGFloat) -> some View {
        Button { router.path.append(item.source) } label: {
            VStack(spacing: 0) {
                if let image = Self.image(item.thumbnail) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity).frame(height: height)
                        .background(Backdrop(dark: scheme == .dark))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.subheadline.weight(.semibold))
                    Text(item.detail).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(.rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.18)) }
        }
        .buttonStyle(.plain)
    }

    private func libraryList(_ layout: GalleryLayout) -> some View {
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
                            .frame(maxWidth: 520)
                            .padding(.horizontal, 20)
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
                // List already recycles its rows. A nested lazy grid can lose visible cells on resize.
                let items = DemoModel.all
                Grid(horizontalSpacing: layout.spacing, verticalSpacing: layout.spacing) {
                    ForEach(Array(stride(from: 0, to: items.count, by: layout.columns)), id: \.self) { start in
                        GridRow(alignment: .top) {
                            ForEach(items[start...].prefix(layout.columns)) { item in
                                sample(item, height: layout.previewHeight)
                            }
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .scrollContentBackground(.hidden)
    }

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.path) {
            GeometryReader { proxy in
                let layout = GalleryLayout(size: proxy.size, accessibility: typeSize.isAccessibilitySize)
                libraryList(layout)
                    .frame(maxWidth: layout.maxWidth)
                    .frame(maxWidth: .infinity)
            }
            .background(scheme == .dark ? Color(red: 0.055, green: 0.063, blue: 0.071) : Color(.systemGroupedBackground))
            .navigationTitle("Orbit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 7) {
                        if let mark = Self.image("icon.png") {
                            Image(uiImage: mark).resizable().frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 7))
                        }
                        Text("Orbit").font(.title3.bold())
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
                            #if !targetEnvironment(macCatalyst)
                            if ext == "usdz", ARPreviewButton.supported {
                                ARPreviewButton(url: source.url)
                                    .padding(.bottom, 16)
                            }
                            #endif
                        }
                        .onAppear { library.touch(source) }
                } else {
                    SingleModelViewer(source: source).id(source.id)
                }
            }
        }
        .onDrop(of: UTType.selection, isTargeted: nil) { router.open(dropped: $0, into: library) }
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
                let name = value == "sample" ? "Camera" : value
                if let item = DemoModel.all.first(where: { $0.name.lowercased() == name.lowercased() }) {
                    router.path = [item.source]
                } else { router.open(URL(fileURLWithPath: value), into: library) }
            }
        }
        #endif
        .onChange(of: library.persistenceError) {
            if let message = library.persistenceError, !router.showSettings {
                router.error = message
                library.persistenceError = nil
            }
        }
        .alert("Orbit", isPresented: Binding(get: { router.error != nil }, set: { if !$0 { router.error = nil } })) {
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
