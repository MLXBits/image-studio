import Foundation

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
            }
        }
        return EmbeddedMetadata(
            userComment: comment, sourceType: sourceType(of: object), creatorTool: creatorTool
        )
    }

    /// Replaces every absolute (`/…`) or home-relative (`~/…`) path string, at any
    /// depth, with its file name, so the block never carries a user's folder layout.
    static func redactingPaths(_ json: Any) -> Any {
        switch json {
        case let string as String:
            string.hasPrefix("/") || string.hasPrefix("~/") ? (string as NSString).lastPathComponent : string
        case let dict as [String: Any]:
            dict.mapValues { redactingPaths($0) }
        case let array as [Any]:
            array.map { redactingPaths($0) }
        default:
            json
        }
    }

    /// Composite when the job took an image in: img2img, edit references, or an upscale.
    static func sourceType(of sidecar: [String: Any]) -> DigitalSourceType {
        func nonEmpty(_ key: String) -> Bool {
            !((sidecar[key] as? String) ?? "").isEmpty
        }
        let edits = (sidecar["editImagePaths"] as? [Any]) ?? []
        let tookImage = nonEmpty("imagePath") || !edits.isEmpty || nonEmpty("sourcePath")
            || (sidecar["family"] as? String) == "seedvr2"
        return tookImage ? .compositeWithTrainedAlgorithmicMedia : .trainedAlgorithmicMedia
    }
}
