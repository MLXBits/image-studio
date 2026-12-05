import Foundation
import Security

/// Why a Keychain save failed, as Settings tells the user. A secret that wasn't
/// saved still works until the app quits, so Settings must not claim it's stored.
enum KeychainSaveProblem: Equatable {
    /// -34018: the build's signature has no Keychain access group, because it was
    /// signed without a provisioning profile (an ad-hoc Debug build).
    case missingEntitlement
    case failed(OSStatus)

    /// Whether a Keychain-backed field should save its draft: when it changed, or
    /// when the last save failed, so committing the same value again retries it.
    static func needsSave(draft: String, stored: String, lastProblem: Self?) -> Bool {
        draft != stored || lastProblem != nil
    }

    var message: LocalizedStringResource {
        switch self {
        case .missingEntitlement:
            LocalizedStringResource(
                "Not saved: this build can't use the Keychain. It works until you quit.",
                comment: "Settings: a token or API key couldn't be saved because the build isn't signed for the Keychain"
            )
        case let .failed(status):
            LocalizedStringResource(
                "Not saved to the Keychain (error \(Int(status))).",
                comment: "Settings: a token or API key couldn't be saved; the number is the Keychain's error code"
            )
        }
    }

    /// Nil when the save succeeded.
    init?(status: OSStatus) {
        switch status {
        case errSecSuccess: return nil
        case errSecMissingEntitlement: self = .missingEntitlement
        default: self = .failed(status)
        }
    }
}
