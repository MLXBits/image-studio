import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// HIG-W5-01: every download shows one bar and one line of numbers, and the
/// bar is determinate once the size is known.
struct DownloadProgressTests {
    @Test func theDetailReadsBytesOfTotalAndTime() {
        let progress = DownloadProgress(bytes: 4_400_000_000, totalBytes: 27_000_000_000, elapsed: .seconds(65))
        #expect(progress.detail == "4.4 GB of 27 GB · 1:05")
    }

    @Test func withoutATotalTheDetailHasNoOf() {
        #expect(DownloadProgress(bytes: 2_254_857_830, totalBytes: nil, elapsed: .seconds(65)).detail == "2.25 GB · 1:05")
        #expect(DownloadProgress(bytes: 2_254_857_830, totalBytes: 0, elapsed: .seconds(65)).detail == "2.25 GB · 1:05")
    }

    @Test func beforeAnyBytesTheDetailIsTheTime() {
        #expect(DownloadProgress(bytes: 0, totalBytes: 27_000_000_000, elapsed: .seconds(7)).detail == "0:07")
    }

    @Test func theBarIsDeterminateOnlyWithATotal() {
        #expect(DownloadProgress(bytes: 5, totalBytes: 10, elapsed: .zero).fraction == 0.5)
        #expect(DownloadProgress(bytes: 5, totalBytes: nil, elapsed: .zero).fraction == nil)
        #expect(DownloadProgress(bytes: 5, totalBytes: 0, elapsed: .zero).fraction == nil)
    }

    /// An estimate the download overruns keeps the bar short of full.
    @Test func anOverrunHoldsTheBarBelowFull() {
        #expect(DownloadProgress(bytes: 12, totalBytes: 10, elapsed: .zero).fraction == 0.99)
    }
}

/// The Hub's file listing, summed over what a download keeps.
struct HubRepoSizeTests {
    private let listing = Data("""
    [
      {"path": "README.md", "size": 945, "blob_id": "a"},
      {"path": "transformer", "tree_id": "t"},
      {"path": "transformer/model.safetensors", "size": 5000000000, "blob_id": "b"},
      {"path": "seedvr2_ema_3b_fp16.safetensors", "size": 6800000000, "blob_id": "c"},
      {"path": "seedvr2_ema_7b_fp16.safetensors", "size": 16500000000, "blob_id": "d"}
    ]
    """.utf8)

    @Test func everyFileCountsWithoutIncludes() {
        #expect(HubRepoSize.totalBytes(listing: listing, include: []) == 28_300_000_945)
    }

    @Test func includesKeepOnlyTheirFiles() {
        #expect(HubRepoSize.totalBytes(listing: listing, include: ["seedvr2_ema_3b*"]) == 6_800_000_000)
        #expect(HubRepoSize.totalBytes(listing: listing, include: ["*.md", "seedvr2_ema_7b*"]) == 16_500_000_945)
    }

    /// As hf's `fnmatch`: `*` crosses folders, and a trailing `/` keeps a folder's files.
    @Test func patternsMatchAsHfDoes() {
        #expect(HubRepoSize.matches("transformer/model.safetensors", include: ["*.safetensors"]))
        #expect(HubRepoSize.matches("transformer/model.safetensors", include: ["transformer/"]))
        #expect(!HubRepoSize.matches("vae/model.safetensors", include: ["transformer/"]))
    }

    @Test func anUnreadableOrEmptyListingHasNoSize() {
        #expect(HubRepoSize.totalBytes(listing: Data("not json".utf8), include: []) == nil)
        #expect(HubRepoSize.totalBytes(listing: listing, include: ["*.gguf"]) == nil)
    }

    @Test func theListingNamesTheRepoAndRevision() {
        #expect(HubRepoSize.listArgs(HFDownloadSpec(repo: "org/x", revision: "abc", include: ["a"]))
            == ["models", "ls", "org/x", "--recursive", "--json", "--revision", "abc"])
        #expect(HubRepoSize.listArgs(HFDownloadSpec(repo: "org/x", revision: nil, include: []))
            == ["models", "ls", "org/x", "--recursive", "--json"])
    }
}
