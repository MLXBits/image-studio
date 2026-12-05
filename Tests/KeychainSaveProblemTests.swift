@testable import MLXBits_Image_Studio
import Security
import Testing

/// How a Keychain save's status reads in Settings.
struct KeychainSaveProblemTests {
    @Test func aSuccessfulSaveIsNoProblem() {
        #expect(KeychainSaveProblem(status: errSecSuccess) == nil)
    }

    /// −34018: the build's signature has no Keychain access group.
    @Test func aMissingEntitlementIsNamed() {
        #expect(KeychainSaveProblem(status: errSecMissingEntitlement) == .missingEntitlement)
    }

    @Test func anyOtherErrorKeepsItsStatus() {
        #expect(KeychainSaveProblem(status: errSecInteractionNotAllowed) == .failed(errSecInteractionNotAllowed))
    }
}
