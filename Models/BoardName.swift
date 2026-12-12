import Foundation

/// Rules for a folder (board) name. A board is one folder directly inside the
/// library, so its name must stay a single path component: a name with "/" or
/// ".." would create nested folders, or write outside the library: in the DMG
/// build anywhere, and in the App Store build anywhere in Pictures (HIG-W6-24).
nonisolated enum BoardName {
    /// Whether `name` is the library's own folder, in any letter case: a folder
    /// "default" would look like the Default board.
    static func isReserved(_ name: String) -> Bool {
        name.caseInsensitiveCompare("Default") == .orderedSame
    }

    /// Why `name` can't name a folder, or nil when it can. The runner makes the
    /// folder from the name as typed, so it is checked as typed. A name of only
    /// spaces is nil: like an empty one, the runner files it in the Default
    /// folder, and callers that need a name check for empty themselves.
    ///
    /// ":" is allowed: Finder shows it as "/" and stores "/" typed there as ":",
    /// so existing folders such as "2026/12" have one on disk.
    static func problem(_ name: String) -> String? {
        // Before the blank check: `.whitespaces` includes tab.
        if name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return "A folder name can't contain line breaks or tabs."
        }
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            return nil
        }
        if name.contains("/") {
            return "A folder name can't contain “/”."
        }
        if name.hasPrefix(".") {
            return "A folder name can't start with a period."
        }
        return nil
    }
}
