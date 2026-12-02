import Foundation

/// Rules for a folder (board) name. A board is one folder directly inside the
/// library, so its name must stay a single path component: a name with "/" or
/// ".." would create nested folders, or write outside the library in the
/// unsandboxed DMG build (HIG-W6-24).
nonisolated enum BoardName {
    /// Why `name` can't name a folder, or nil when it can. Surrounding spaces are
    /// ignored. An empty name is nil: it means the Default folder, and callers that
    /// need a name check for empty themselves.
    static func problem(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return nil
        }
        if trimmed.contains("/") {
            return "A folder name can't contain “/”."
        }
        if trimmed.contains(":") {
            return "A folder name can't contain “:”."
        }
        if trimmed.hasPrefix(".") {
            return "A folder name can't start with a period."
        }
        if trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return "A folder name can't contain line breaks or tabs."
        }
        return nil
    }
}
