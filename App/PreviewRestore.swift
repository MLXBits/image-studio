import Foundation

/// The image the main window previews, kept per profile so a relaunch or a profile
/// switch shows it again (HIG-W1-06). Stored in `UserDefaults` under a key with the
/// profile's ID in it: `@AppStorage` can't take a key computed per view.
nonisolated enum PreviewRestore {
    nonisolated enum Outcome: Equatable {
        /// Nothing was stored.
        case none
        /// The scan lists the image: select it.
        case select(String)
        /// The scan doesn't list it (deleted or moved): forget it, once.
        case drop
        /// The library isn't there (a drive not connected): keep it for a later launch.
        case keep
    }

    static func key(profileID: UUID) -> String {
        "previewedImage.\(profileID.uuidString)"
    }

    /// What to do with the stored path once the profile's gallery has scanned.
    static func outcome(stored: String?, scannedPaths: Set<String>, libraryAvailable: Bool) -> Outcome {
        guard let stored else { return .none }
        if scannedPaths.contains(stored) {
            return .select(stored)
        }
        return libraryAvailable ? .drop : .keep
    }
}
