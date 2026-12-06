import Foundation

/// Typed failure vocabulary for the GLB → SceneKit pipeline. Every fallible step throws one of
/// these instead of force-unwrapping external (untrusted) bytes, so a malformed or as-yet-unsupported
/// model surfaces a legible message in the viewer rather than crashing the app.
public enum GLTFError: Error, Equatable, Sendable {
    /// The GLB magic word (`glTF`) was missing — not a binary glTF container.
    case badMagic
    /// GLB container version other than 2.
    case unsupportedVersion(UInt32)
    /// The container was truncated / a declared chunk ran past the buffer.
    case malformedContainer(String)
    /// The JSON chunk failed to decode as a glTF 2.0 document.
    case malformedJSON(String)
    /// A referenced index (accessor/bufferView/buffer/material/…) was out of range.
    case indexOutOfRange(String)
    /// An accessor/bufferView used a component type, type, or layout we don't decode.
    case unsupportedAccessor(String)
    /// A buffer pointed at an external file URI (GLB assets must be self-contained) or an
    /// unreadable data URI.
    case unresolvableBuffer(String)
    /// A feature outside the supported scope was detected (morph targets,
    /// sparse accessors, some primitive modes). Carries a human label for the viewer.
    case unsupportedFeature(String)
    /// A Draco payload was present and understood, but the decoder rejected it. Distinct from
    /// `unsupportedFeature`: the model is not asking for something we lack, it is corrupt.
    case dracoDecodeFailed(String)
    /// A meshopt-compressed buffer view was present but could not be inflated.
    case meshoptDecodeFailed(String)
    /// The document had no renderable geometry.
    case emptyScene

    /// A short, user-facing sentence for the viewer's failure state.
    public var userMessage: String {
        switch self {
        case .unsupportedFeature(let f):
            return "This model uses \(f), which isn't supported yet."
        case .badMagic, .unsupportedVersion, .malformedContainer, .malformedJSON,
             .dracoDecodeFailed, .meshoptDecodeFailed:
            return "This file isn't a readable 3D model."
        case .indexOutOfRange, .unsupportedAccessor, .unresolvableBuffer, .emptyScene:
            return "Couldn't load this model."
        }
    }
}
