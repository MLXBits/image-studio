@testable import MLXBits_Image_Studio
import Testing

/// Donation links (spec §5): Ko-fi and GitHub Sponsors in the DMG, and none at
/// all in the App Store build.
struct SupportLinksTests {
    @Test func theAppStoreBuildShowsNoLinks() {
        #expect(SupportLinks.visible(isAppStore: true).isEmpty)
    }

    @Test func theDMGShowsKoFiAndGitHubSponsors() {
        #expect(SupportLinks.visible(isAppStore: false).map(\.url.absoluteString)
            == ["https://ko-fi.com/mlxbits", "https://github.com/sponsors/MLXBits"])
    }
}
