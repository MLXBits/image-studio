@testable import MLXBits_Image_Studio
import Security
import Testing

/// How a Keychain save's status reads in Settings.
struct KeychainSaveProblemTests {
    @Test func aSuccessfulSaveIsNoProblem() {
        #expect(KeychainSaveProblem(status: errSecSuccess) == nil)
    }

    /// -34018: the build's signature has no Keychain access group.
    @Test func aMissingEntitlementIsNamed() {
        #expect(KeychainSaveProblem(status: errSecMissingEntitlement) == .missingEntitlement)
    }

    @Test func anyOtherErrorKeepsItsStatus() {
        #expect(KeychainSaveProblem(status: errSecInteractionNotAllowed) == .failed(errSecInteractionNotAllowed))
    }

    // MARK: - When a field commits

    @Test func anUnchangedSavedValueIsNotSavedAgain() {
        #expect(!KeychainSaveProblem.needsSave(draft: "abc", stored: "abc", lastProblem: nil))
    }

    @Test func aChangedValueIsSaved() {
        #expect(KeychainSaveProblem.needsSave(draft: "abd", stored: "abc", lastProblem: nil))
    }

    /// A transient failure (a locked Keychain) can be retried by committing the
    /// same value again, without clearing and re-pasting it.
    @Test func anUnchangedValueIsRetriedAfterAFailedSave() {
        #expect(KeychainSaveProblem.needsSave(
            draft: "abc", stored: "abc", lastProblem: .failed(errSecInteractionNotAllowed)
        ))
    }
}
