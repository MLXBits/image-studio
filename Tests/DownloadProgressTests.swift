import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// HIG-W5-01: every download shows one bar and one line of numbers, and the
/// bar is determinate once the size is known.
struct DownloadProgressTests {
    /// Sizes and times follow the locale; pinned so the test reads the same anywhere.
    private let english = Locale(identifier: "en_US")

    @Test func theDetailReadsBytesOfTotalAndTime() {
        let progress = DownloadProgress(bytes: 4_400_000_000, totalBytes: 27_000_000_000, elapsed: .seconds(65))
        #expect(progress.detail(locale: english) == "4.4 GB of 27 GB · 1:05")
    }

    @Test func withoutATotalTheDetailHasNoOf() {
        #expect(DownloadProgress(bytes: 2_254_857_830, totalBytes: nil, elapsed: .seconds(65)).detail(locale: english)
            == "2.25 GB · 1:05")
        #expect(DownloadProgress(bytes: 2_254_857_830, totalBytes: 0, elapsed: .seconds(65)).detail(locale: english)
            == "2.25 GB · 1:05")
    }

    /// A download past its estimate reads its bytes alone, not "28 GB of 27 GB".
    @Test func anOverrunTotalIsLeftOut() {
        #expect(DownloadProgress(bytes: 28_000_000_000, totalBytes: 27_000_000_000, elapsed: .seconds(65))
            .detail(locale: english) == "28 GB · 1:05")
    }

    @Test func beforeAnyBytesTheDetailIsTheTime() {
        #expect(DownloadProgress(bytes: 0, totalBytes: 27_000_000_000, elapsed: .seconds(7)).detail(locale: english) == "0:07")
    }

    /// The catalog's sizes are decimal gigabytes, as the Hub measures them.
    @Test func aPublishedRepoHasItsCatalogSize() {
        #expect(FluxModelVariant.publishedSizeBytes(repo: "mflux-community/flux2-klein-4b-mflux-q4") == 4_600_000_000)
        #expect(FluxModelVariant.publishedSizeBytes(repo: "mflux-community/ideogram-4-mflux-bf16") == 27_000_000_000)
        #expect(FluxModelVariant.publishedSizeBytes(repo: "someone/custom-model") == nil)
    }

    /// What a Cancel would throw away: the `.incomplete` files only.
    @Test func partialBytesCountOnlyFilesStillComingDown() throws {
        let repo = FakeRuntime.tempDirectory("DownloadProgressTests").appendingPathComponent("models--org--x")
        let blobs = repo.appendingPathComponent("blobs", isDirectory: true)
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        try Data(count: 300).write(to: blobs.appendingPathComponent("done"))
        try Data(count: 200).write(to: blobs.appendingPathComponent("etag.abc.incomplete"))
        #expect(ModelDownloadStore.partialBytes(in: repo) == 200)
        let status = ModelDownloadStore.blobStatus(in: repo)
        #expect(status.bytes == 500)
        #expect(status.fetching)
        try FileManager.default.removeItem(at: blobs.appendingPathComponent("etag.abc.incomplete"))
        #expect(!ModelDownloadStore.blobStatus(in: repo).fetching)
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

/// HIG-W5-02: a run's preview says "Downloading weights" only while its model comes down.
struct WeightFetchTests {
    @Test func theModelArgumentIsTheValueAfterTheFlag() {
        #expect(RunnerSupport.modelArgument(["--prompt", "x", "--model", "org/repo", "--steps", "4"]) == "org/repo")
        #expect(RunnerSupport.modelArgument(["--prompt", "x"]) == nil)
        #expect(RunnerSupport.modelArgument(["--model"]) == nil)
    }

    /// A partial left behind by an earlier crash doesn't grow, so it doesn't
    /// count, even after the real download has grown the folder and stopped.
    @Test func weightsLandOnlyWhileAFileIsWrittenAndTheFolderKeepsGrowing() {
        #expect(RunnerSupport.weightsLanding(fetching: true, secondsSinceGrowth: 1))
        #expect(RunnerSupport.weightsLanding(fetching: true, secondsSinceGrowth: RunnerSupport.weightsGrowthWindow))
        #expect(!RunnerSupport.weightsLanding(fetching: true, secondsSinceGrowth: RunnerSupport.weightsGrowthWindow + 1))
        #expect(!RunnerSupport.weightsLanding(fetching: true, secondsSinceGrowth: nil))
        #expect(!RunnerSupport.weightsLanding(fetching: false, secondsSinceGrowth: 1))
    }
}

/// HIG-W5-12: Generate says what blocks it, most pressing first.
struct GenerateBlockTests {
    private func resolve(
        library: Bool = false, python: Bool = false, comfy: Bool = false,
        form: GenerateBlock? = nil, folderOK: Bool = true
    ) -> GenerateBlock? {
        .resolve(libraryMissing: library, pythonMissing: python, runsOnComfy: comfy, form: form, folderNameIsValid: folderOK)
    }

    @Test func theLibraryComesFirstThenPythonThenTheFormThenTheFolder() {
        #expect(resolve(library: true, python: true, form: .noPrompt, folderOK: false) == .noLibrary)
        #expect(resolve(python: true, form: .noPrompt, folderOK: false) == .noPython)
        #expect(resolve(form: .noPrompt, folderOK: false) == .noPrompt)
        #expect(resolve(folderOK: false) == .badFolderName)
        #expect(resolve() == nil)
    }

    @Test func aComfyUIModelNeedsNoLocalPython() {
        #expect(resolve(python: true, comfy: true) == nil)
        #expect(resolve(library: true, comfy: true) == .noLibrary)
    }

    /// A scenario batch's own prompts stand in for the form's content, so it
    /// resolves without the form: a refused folder name still stops it.
    @Test func aPressWithItsOwnPromptsStillNeedsTheFolderName() {
        #expect(resolve(form: nil, folderOK: false) == .badFolderName)
        #expect(resolve(library: true, form: nil) == .noLibrary)
        #expect(resolve(python: true, form: nil) == .noPython)
    }
}
