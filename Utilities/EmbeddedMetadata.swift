import Foundation
import os

/// IPTC "digital source type" of an image: how much of it a model made.
nonisolated enum DigitalSourceType: String {
    case trainedAlgorithmicMedia
    case compositeWithTrainedAlgorithmicMedia

    var uri: String {
        "http://cv.iptc.org/newscodes/digitalsourcetype/\(rawValue)"
    }
}

/// What gets embedded in an exported image: provenance, and optionally the
/// generation settings as JSON (`userComment`, nil = provenance only).
nonisolated struct EmbeddedMetadata: Equatable {
    var userComment: String?
    var sourceType: DigitalSourceType
    var creatorTool: String
}

nonisolated extension EmbeddedMetadata {
    private static let logger = Logger(subsystem: "com.mlxbits.image-studio", category: "EmbeddedMetadata")

    /// The app name and version, as written to the creator-tool field.
    static var appCreatorTool: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return ["MLXBits Image Studio", version].compactMap { $0 }.joined(separator: " ")
    }

    /// Builds the block from a sidecar's JSON. Nil when `data` is not a JSON object.
    static func fromSidecar(_ data: Data, includeSettings: Bool, creatorTool: String) -> EmbeddedMetadata? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var comment: String?
        if includeSettings {
            let redacted = redactingPaths(object)
            if let encoded = try? JSONSerialization.data(
                withJSONObject: redacted, options: [.sortedKeys, .withoutEscapingSlashes]
            ) {
                comment = String(data: encoded, encoding: .utf8)
            } else {
                logger.warning("Could not encode the settings block; embedding provenance only")
            }
        }
        return EmbeddedMetadata(
            userComment: comment, sourceType: sourceType(of: object), creatorTool: creatorTool
        )
    }

    /// Replaces every path string, at any depth, with its file name, so the block
    /// never carries a user's folder layout, and drops the `log` key (the job's
    /// subprocess log: free text full of paths, not a generation setting).
    ///
    /// A string is a path when it starts with `/` or `~` under a key whose name
    /// holds "path" or "repo" (`imagePath`, `editImagePaths`, a LoRA's `path`,
    /// a local `customModelRepo`), whatever machine made the sidecar. Elsewhere
    /// it is a path when it starts with `~/`, or with `/` and either has no
    /// spaces and more than one component, or starts with a top-level folder of
    /// this Mac. So a prompt such as "/imagine a fox" is kept.
    static func redactingPaths(_ json: Any) -> Any {
        redactingPaths(json, underPathKey: false)
    }

    private static func redactingPaths(_ json: Any, underPathKey: Bool) -> Any {
        switch json {
        case let string as String:
            isPath(string, underPathKey: underPathKey) ? (string as NSString).lastPathComponent : string
        case let dict as [String: Any]:
            Dictionary(uniqueKeysWithValues: dict.filter { $0.key != "log" }.map { key, value in
                let pathKey = key.localizedCaseInsensitiveContains("path") || key.localizedCaseInsensitiveContains("repo")
                return (key, redactingPaths(value, underPathKey: pathKey))
            })
        case let array as [Any]:
            array.map { redactingPaths($0, underPathKey: underPathKey) }
        default:
            json
        }
    }

    private static func isPath(_ string: String, underPathKey: Bool) -> Bool {
        if underPathKey, string.hasPrefix("/") || string.hasPrefix("~") {
            return true
        }
        if string.hasPrefix("~/") {
            return true
        }
        guard string.hasPrefix("/") else { return false }
        let components = string.split(separator: "/")
        if components.count > 1, !string.contains(where: \.isWhitespace) {
            return true
        }
        guard let first = components.first else { return false }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: "/" + first, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Composite when the job took an image in: img2img, edit references, or an upscale.
    static func sourceType(of sidecar: [String: Any]) -> DigitalSourceType {
        func nonEmpty(_ key: String) -> Bool {
            !((sidecar[key] as? String) ?? "").isEmpty
        }
        let edits = (sidecar["editImagePaths"] as? [Any]) ?? []
        let tookImage = nonEmpty("imagePath") || !edits.isEmpty || nonEmpty("sourcePath")
            || (sidecar["family"] as? String).flatMap(SidecarFamily.init)?.modelFamily.isUpscaler == true
        return tookImage ? .compositeWithTrainedAlgorithmicMedia : .trainedAlgorithmicMedia
    }
}
