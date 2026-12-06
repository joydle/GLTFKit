// Renders the README's pictures into docs/images with GLTFKit's own offscreen snapshot:
//
//   swift run --package-path Examples/GLTFKitDemo render-screenshots
//
// Every image is the sample models staged exactly as `ModelViewer` stages them.
import CoreGraphics
import CoreText
import DemoUI
import Foundation
import GLTFViewer
import ImageIO
import UniformTypeIdentifiers

let repo = URL(filePath: #filePath)   // …/Examples/GLTFKitDemo/Sources/render-screenshots/main.swift
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let out = repo.appending(path: "docs/images")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func sample(_ name: String) throws -> Data {
    try Data(contentsOf: repo.appending(path: "Tests/GLTFKitTests/Fixtures/\(name).glb"))
}

func write(_ image: CGImage, _ name: String) throws {
    let url = out.appending(path: name)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    print("wrote docs/images/\(name)")
}

@MainActor
func render(_ name: String, size: CGSize, style: ModelViewerStyle = .dark, time: TimeInterval = 0.4) throws -> CGImage {
    guard let image = try ModelSnapshot.image(glb: sample(name), size: size, scale: 2, style: style, time: time)
    else { throw CocoaError(.featureUnsupported) }
    return image
}

/// Draw `text` at `point` (bottom-left origin) in `context`.
func label(_ text: String, at point: CGPoint, size: CGFloat, weight: CGFloat = 0,
           color: CGColor, in context: CGContext) {
    let font = CTFontCreateWithName("SF Pro Text" as CFString, size, nil)
    let traits = [kCTFontWeightTrait: weight] as CFDictionary
    let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontTraitsAttribute: traits] as CFDictionary)
    let weighted = CTFontCreateCopyWithAttributes(font, size, nil, descriptor)
    let attributes = [kCTFontAttributeName: weighted, kCTForegroundColorAttributeName: color] as CFDictionary
    let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes))
    context.textPosition = point
    CTLineDraw(line, context)
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

@MainActor
func main() throws {
    // The hero: the showcase scene on the dark and the light stage.
    try write(render("shapes", size: CGSize(width: 800, height: 450)), "hero-dark.png")
    try write(render("shapes", size: CGSize(width: 800, height: 450), style: .light), "hero-light.png")

    // The codec strip: one scene, five files, one picture.
    let tile = CGSize(width: 300, height: 220), scale: CGFloat = 2, caption: CGFloat = 54
    let names = ["shapes", "shapes.draco", "shapes.meshopt", "shapes.webp", "shapes.ktx2"]
    let titles = ["Uncompressed", "Draco", "meshopt + quantized", "WebP textures", "KTX2 / Basis + Draco"]
    let width = Int(tile.width * scale) * names.count, height = Int((tile.height + caption) * scale)
    guard let strip = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return }
    strip.setFillColor(ModelViewerStyle.dark.ground)
    strip.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for (index, name) in names.enumerated() {
        let x = CGFloat(index) * tile.width * scale
        let image = try render(name, size: tile)
        strip.draw(image, in: CGRect(x: x, y: caption * scale, width: tile.width * scale, height: tile.height * scale))
        let bytes = try sample(name).count
        label(titles[index], at: CGPoint(x: x + 20, y: 30 * scale), size: 15 * scale, weight: 0.4,
              color: CGColor(gray: 0.95, alpha: 1), in: strip)
        label("\(name).glb · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))",
              at: CGPoint(x: x + 20, y: 12 * scale), size: 12 * scale,
              color: CGColor(gray: 0.62, alpha: 1), in: strip)
    }
    if let image = strip.makeImage() { try write(image, "codecs.png") }

    // The rig, posed: a still and a looping GIF of its idle clip.
    try write(render("rig.meshopt", size: CGSize(width: 400, height: 450), time: 0.5), "rig.png")
    let gif = out.appending(path: "rig.gif")
    let frames = 30
    guard let destination = CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, frames, nil)
    else { return }
    CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [
        kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    for frame in 0..<frames {
        let time = 2.0 * Double(frame) / Double(frames)
        guard let image = try ModelSnapshot.image(glb: sample("rig.meshopt"), size: CGSize(width: 320, height: 360),
                                                  scale: 1, time: time) else { continue }
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFDelayTime: 2.0 / Double(frames)]] as CFDictionary)
    }
    if CGImageDestinationFinalize(destination) { print("wrote docs/images/rig.gif") }
}

try MainActor.assumeIsolated { try main() }
