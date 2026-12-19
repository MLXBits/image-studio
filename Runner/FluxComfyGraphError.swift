import Foundation

/// A FLUX remote job that doesn't fit the bundled templates.
enum FluxComfyGraphError: LocalizedError, Equatable {
    /// More reference images than the model's remote edit accepts.
    case tooManyReferences(model: String, got: Int, max: Int)
    /// Upsample prompt is on, but the FLUX 3 upsampler's CLIP file isn't set.
    case noUpsamplerClip

    var errorDescription: String? {
        switch self {
        case let .tooManyReferences(model, got, max):
            "\(model) remote editing supports at most \(max) reference images; this job has \(got)."
        case .noUpsamplerClip:
            String(localized: """
            Upsample prompt needs the \(Terms.flux3) prompt upsampler's CLIP file, set under either \
            \(Terms.flux3) Klein model in \(SettingsPath.text(.models)).
            """, comment: "Run error")
        }
    }
}
