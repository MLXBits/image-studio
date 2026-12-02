import Foundation

/// Pages the Help menu and About window open. All three are public; the
/// privacy policy URL is the one App Store Connect lists (docs/appstore/listing.md).
nonisolated enum AppLinks {
    /// The support page (site/support/): getting started, questions, troubleshooting.
    static let help = URL(string: "https://mlxbits.github.io/image-studio/support/")!
    /// site/privacy/, published from PRIVACY.md.
    static let privacyPolicy = URL(string: "https://mlxbits.github.io/image-studio/privacy/")!
    static let feedback = URL(string: "mailto:feedback@mlxbits.net?subject=MLXBits%20Image%20Studio%20feedback")!
}
