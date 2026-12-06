import CoreGraphics
import Foundation
import GLTFViewer
import Observation

/// The browser's state: the models, what each is made of, and a rendered thumbnail of each.
@MainActor
@Observable
final class Library {
    private(set) var samples = Sample.bundled
    private(set) var opened: [Sample] = []
    private(set) var stats: [URL: ModelStats] = [:]
    private(set) var thumbnails: [URL: CGImage] = [:]

    /// The list's sections, in order.
    var sections: [(title: String, samples: [Sample])] {
        var out: [(String, [Sample])] = []
        for sample in samples {
            if let index = out.firstIndex(where: { $0.0 == sample.group }) {
                out[index].1.append(sample)
            } else {
                out.append((sample.group, [sample]))
            }
        }
        if !opened.isEmpty { out.append(("Opened", opened)) }
        return out
    }

    /// Measure and render every model, off the main actor for the measuring.
    func prepare() async {
        for sample in samples + opened { await prepare(sample) }
    }

    private func prepare(_ sample: Sample) async {
        if stats[sample.url] == nil {
            let (url, baseline) = (sample.url, sample.baseline)
            stats[sample.url] = await Task.detached(priority: .userInitiated) {
                ModelStats(url: url, baseline: baseline)
            }.value
        }
        if thumbnails[sample.url] == nil, let data = try? Data(contentsOf: sample.url) {
            var style = ModelViewerStyle.dark
            style.showsFloor = false
            thumbnails[sample.url] = try? ModelSnapshot.image(
                glb: data, size: CGSize(width: 64, height: 64), scale: 3, style: style, time: 0.5)
        }
    }

    /// Add files the person picked or dropped; returns the first one added.
    @discardableResult
    func open(_ urls: [URL]) async -> Sample? {
        var first: Sample?
        for url in urls where url.pathExtension.lowercased() == "glb" {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            // A private copy, so the viewer can still read it once access ends.
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
            let copy = folder.appending(path: url.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: copy)
            } catch { continue }
            let sample = Sample(url: copy)
            opened.append(sample)
            first = first ?? sample
            await prepare(sample)
        }
        return first
    }
}
