import Foundation
import GLTFKit
import SceneKit

/// A model the browser can show: a bundled sample or a file you opened.
public struct Sample: Identifiable, Hashable, Sendable {
    public let url: URL
    /// Which list section it belongs to.
    public let group: String
    /// What the row says: the codec for a sample, the file name for a file you opened.
    public let title: String
    public var id: URL { url }
    public var fileName: String { url.lastPathComponent }
    /// The uncompressed file of the same model, for the "smaller by" figure.
    public let baseline: URL?

    public init(url: URL, group: String = "Opened", title: String? = nil, baseline: URL? = nil) {
        self.url = url
        self.group = group
        self.title = title ?? url.deletingPathExtension().lastPathComponent
        self.baseline = baseline
    }

    /// The sample models: the repository's test fixtures, bundled as a folder by the Xcode app
    /// and read in place when run with `swift run`.
    public static var bundled: [Sample] {
        let directory = Bundle.main.url(forResource: "Fixtures", withExtension: nil)
            ?? URL(filePath: #filePath)   // …/Examples/GLTFKitDemo/Sources/DemoUI/Sample.swift
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appending(path: "Tests/GLTFKitTests/Fixtures")
        let catalog: [(file: String, group: String, title: String)] = [
            ("shapes", "Materials", "Uncompressed"),
            ("shapes.draco", "Materials", "Draco"),
            ("shapes.meshopt", "Materials", "meshopt"),
            ("shapes.webp", "Materials", "WebP textures"),
            ("shapes.ktx2", "Materials", "KTX2 + Draco"),
            ("rig", "Skinned & animated", "Uncompressed"),
            ("rig.draco", "Skinned & animated", "Draco"),
            ("rig.meshopt", "Skinned & animated", "meshopt, quantized"),
        ]
        return catalog.compactMap { entry in
            let url = directory.appending(path: entry.file + ".glb")
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let base = directory.appending(path: (entry.file.split(separator: ".").first ?? "") + ".glb")
            return Sample(url: url, group: entry.group, title: entry.title,
                          baseline: base == url ? nil : base)
        }
    }
}

/// What a model is made of and what loading it cost.
public struct ModelStats: Sendable {
    public var bytes = 0
    public var baselineBytes: Int?
    public var loadMilliseconds = 0.0
    public var vertices = 0
    public var triangles = 0
    public var materials = 0
    public var images = 0
    public var skinned = false
    public var clips = 0
    public var extensions: [String] = []
    public var failure: String?

    /// The compression this file uses, in a word or two each.
    public var codecs: [String] {
        let names = ["KHR_draco_mesh_compression": "Draco", "EXT_meshopt_compression": "meshopt",
                     "KHR_mesh_quantization": "Quantized", "KHR_texture_basisu": "KTX2",
                     "EXT_texture_webp": "WebP"]
        let found = extensions.compactMap { names[$0] }
        return found.isEmpty ? ["Uncompressed"] : found
    }

    public var size: String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

    /// "82% smaller" against the uncompressed file of the same model, when there is one.
    public var saving: String? {
        guard let baselineBytes, baselineBytes > bytes else { return nil }
        let percent = Int((1 - Double(bytes) / Double(baselineBytes)) * 100)
        return percent > 0 ? "\(percent)% smaller" : nil
    }

    public init() {}

    /// Load the file once, timing it, and count what the scene holds. Safe off the main actor:
    /// the scene is built and dropped here, never shown.
    public init(url: URL, baseline: URL?) {
        guard let data = try? Data(contentsOf: url) else {
            failure = "Couldn't read this file."
            return
        }
        bytes = data.count
        if let baseline, let attributes = try? FileManager.default.attributesOfItem(atPath: baseline.path) {
            baselineBytes = (attributes[.size] as? NSNumber)?.intValue
        }
        if let (json, _) = try? GLBContainer.parse(data),
           let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any] {
            extensions = object["extensionsUsed"] as? [String] ?? []
        }
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let scene = try GLTFSceneLoader.makeScene(fromGLB: data)
            let elapsed = clock.now - start
            loadMilliseconds = Double(elapsed.components.seconds) * 1000
                + Double(elapsed.components.attoseconds) / 1e15
            var clipNames = Set<String>()
            scene.rootNode.enumerateHierarchy { node, _ in
                if node.skinner != nil { skinned = true }
                for key in node.animationKeys {
                    clipNames.insert(String(key.split(separator: "-").first ?? ""))
                }
                guard let geometry = node.geometry else { return }
                vertices += geometry.sources(for: .vertex).reduce(0) { $0 + $1.vectorCount }
                triangles += geometry.elements.reduce(0) { $0 + $1.primitiveCount }
                materials += geometry.materials.count
                images += geometry.materials.filter {
                    guard let contents = $0.diffuse.contents else { return false }
                    return CFGetTypeID(contents as CFTypeRef) == CGImage.typeID
                }.count
            }
            clips = clipNames.count
        } catch let error as GLTFError {
            failure = error.userMessage
        } catch {
            failure = error.localizedDescription
        }
    }
}
