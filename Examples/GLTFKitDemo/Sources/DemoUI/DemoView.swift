import GLTFViewer
import SwiftUI
import UniformTypeIdentifiers

/// A model browser: the samples and any GLB you open or drop, on GLTFKit's viewer, with what
/// each file is made of in the inspector. One view for iPhone, iPad and Mac.
public struct DemoView: View {
    @State private var library = Library()
    @State private var selection: Sample?
    @State private var isImporting = false
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    public init() {}

    static let glb = UTType(filenameExtension: "glb") ?? .data

    public var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(library.sections, id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.samples) { sample in
                            SampleRow(sample: sample, stats: library.stats[sample.url],
                                      thumbnail: library.thumbnails[sample.url])
                                .tag(sample)
                        }
                    }
                }
            }
            .navigationTitle("GLTFKit")
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Open…", systemImage: "plus") { isImporting = true }
                        .keyboardShortcut("o")
                        .help("Open a .glb file (⌘O)")
                }
            }
        } detail: {
            if let selection {
                ModelDetail(sample: selection, stats: library.stats[selection.url],
                            thumbnail: library.thumbnails[selection.url])
                    .id(selection.url)
            } else {
                ContentUnavailableView {
                    Label("No Model Selected", systemImage: "cube")
                } description: {
                    Text("Choose a sample, or open or drop a .glb file.")
                } actions: {
                    Button("Open…") { isImporting = true }
                }
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [Self.glb],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { if let added = await library.open(urls) { selection = added } }
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task { if let added = await library.open(urls) { selection = added } }
            return urls.contains { $0.pathExtension.lowercased() == "glb" }
        }
        .task {
            // Beside a list, open on the first model; on an iPhone the list comes first.
            if selection == nil, showsDetailBesideList { selection = library.samples.first }
            await library.prepare()
        }
    }

    private var showsDetailBesideList: Bool {
        #if os(iOS)
        sizeClass == .regular
        #else
        true
        #endif
    }
}

/// One model in the list: its thumbnail, what it is, and what it weighs.
struct SampleRow: View {
    let sample: Sample
    let stats: ModelStats?
    let thumbnail: CGImage?

    var body: some View {
        HStack(spacing: 12) {
            Thumbnail(image: thumbnail, side: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(sample.title)
                    .lineLimit(1)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        guard let stats else { return sample.fileName }
        if stats.failure != nil { return "Can't read this file" }
        return [stats.size, stats.saving].compactMap { $0 }.joined(separator: " · ")
    }
}

struct Thumbnail: View {
    let image: CGImage?
    let side: CGFloat

    var body: some View {
        ZStack {
            Color(cgColor: ModelViewerStyle.dark.ground)
            if let image {
                // The snapshot frames the whole model with a margin for the stage; a list
                // thumbnail wants it to fill the tile.
                Image(decorative: image, scale: 3).resizable().scaledToFill().scaleEffect(1.15)
            } else {
                Image(systemName: "cube").foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side * 0.22, style: .continuous))
    }
}

/// The model on the stage, with its stage options and details.
struct ModelDetail: View {
    let sample: Sample
    let stats: ModelStats?
    let thumbnail: CGImage?

    enum Stage: String, CaseIterable, Identifiable {
        case automatic = "Automatic", dark = "Dark", light = "Light"
        var id: Self { self }
    }

    @AppStorage("stage") private var stage: Stage = .automatic
    @AppStorage("showsFloor") private var showsFloor = true
    @AppStorage("showsGizmo") private var showsGizmo = true
    @State private var showsInspector = ModelDetail.inspectorOpensBesideModel
    @Environment(\.colorScheme) private var colorScheme

    private var style: ModelViewerStyle {
        let dark = stage == .dark || (stage == .automatic && colorScheme == .dark)
        var style: ModelViewerStyle = dark ? .dark : .light
        style.showsFloor = showsFloor
        style.showsAxisGizmo = showsGizmo
        return style
    }

    var body: some View {
        ModelViewer(url: sample.url, style: style)
            .id("\(stage)-\(colorScheme)-\(showsFloor)-\(showsGizmo)")
            .navigationTitle(sample.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(style.isDark ? .dark : .light, for: .navigationBar)
            #endif
            .navigationSubtitle(sample.fileName)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Picker("Stage", selection: $stage) {
                            ForEach(Stage.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.inline)
                        Toggle("Floor", isOn: $showsFloor)
                        Toggle("Axis Gizmo", isOn: $showsGizmo)
                    } label: {
                        Label("Stage", systemImage: "circle.lefthalf.filled")
                    }
                    .help("Stage options")
                    Button { showsInspector.toggle() } label: {
                        Label("Details", systemImage: "info.circle")
                    }
                    .help("Show what this file is made of")
                }
            }
            .inspector(isPresented: $showsInspector) {
                StatsPanel(sample: sample, stats: stats, thumbnail: thumbnail)
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 400)
                    .presentationDetents([.medium, .large])
            }
    }

    /// Beside the model on a Mac; on iOS a tap away (a sheet on iPhone, a column on iPad).
    static var inspectorOpensBesideModel: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }
}

/// What the file holds and what loading it took.
struct StatsPanel: View {
    let sample: Sample
    let stats: ModelStats?
    let thumbnail: CGImage?

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Thumbnail(image: thumbnail, side: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(sample.title).font(.headline)
                        Text(sample.fileName).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            if let stats {
                Section("File") {
                    LabeledContent("Size", value: stats.size)
                    if let saving = stats.saving { LabeledContent("Against uncompressed", value: saving) }
                    LabeledContent("Compression", value: stats.codecs.joined(separator: ", "))
                    LabeledContent("Parse and decode", value: stats.loadMilliseconds.formatted(
                        .number.precision(.fractionLength(1))) + " ms")
                }
                if let failure = stats.failure {
                    Section("Error") { Text(failure).foregroundStyle(.red) }
                } else {
                    Section("Scene") {
                        LabeledContent("Vertices", value: stats.vertices.formatted())
                        LabeledContent("Triangles", value: stats.triangles.formatted())
                        LabeledContent("Materials", value: stats.materials.formatted())
                        LabeledContent("Decoded textures", value: stats.images.formatted())
                        LabeledContent("Skinned", value: stats.skinned ? "Yes" : "No")
                        LabeledContent("Animation", value: stats.clips == 0 ? "None" : "Looping idle clip")
                    }
                }
                if !stats.extensions.isEmpty {
                    Section("Extensions") {
                        ForEach(stats.extensions, id: \.self) {
                            Text($0).font(.callout.monospaced()).textSelection(.enabled)
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .formStyle(.grouped)
    }
}
