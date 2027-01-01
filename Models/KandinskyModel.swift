import Foundation

/// The two sizes of Kandinsky ImageSR 2.0. mflux runs both; ComfyUI runs the 4B only.
nonisolated enum KandinskyModel: String, CaseIterable {
    /// The names mflux's registry and the mflux-community repos use.
    case full = "kandinsky-imagesr-2.0"
    case flash = "kandinsky-imagesr-2.0-flash"

    /// The precisions in the order the UI lists them (0 is BF16).
    static let quantizeLevels = [0, 8, 4]
    /// mflux's own default, 0 … 8.
    static let defaultCreativity = 4

    /// The download size of a published repo, in bytes, or nil for any other repo.
    static func publishedSizeBytes(repo: String) -> Int64? {
        for model in allCases {
            for quantize in quantizeLevels where model.publishedRepoID(quantize: quantize) == repo {
                return Int64(model.sizeGB(quantize: quantize) * 1e9)
            }
        }
        return nil
    }

    /// Every published repo's folder in `hubDir` that exists, complete or not.
    static func cachedFolders(hubDir: URL) -> [URL] {
        allCases.flatMap { model in
            quantizeLevels.map { ModelDownloadStore.cacheFolder(repo: model.publishedRepoID(quantize: $0), hubDir: hubDir) }
        }
        .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// "4B" or "Flash 2B".
    var sizeLabel: String {
        switch self {
        case .full: "4B"
        case .flash: "Flash 2B"
        }
    }

    /// The key `hf_cache_probe.py` picks the size's weight definition by.
    var probeKey: String {
        switch self {
        case .full: "kandinsky"
        case .flash: "kandinsky-flash"
        }
    }

    init(isFlash: Bool) {
        self = isFlash ? .flash : .full
    }

    /// The pre-quantized repo a run loads. Any level but 4 and 8 is BF16.
    func publishedRepoID(quantize: Int) -> String {
        let level = [4, 8].contains(quantize) ? "q\(quantize)" : "bf16"
        return "mflux-community/\(rawValue)-mflux-\(level)"
    }

    /// The repo's measured download size in GB.
    func sizeGB(quantize: Int) -> Double {
        switch (self, quantize) {
        case (.full, 8): 4.4
        case (.full, 4): 2.4
        case (.full, _): 8.1
        case (.flash, 8): 2.4
        case (.flash, 4): 1.4
        case (.flash, _): 4.2
        }
    }

    /// The published repo's weights at `quantize` are on disk in full.
    @MainActor func isOnDisk(quantize: Int, hubDir: URL) -> Bool {
        FluxModelVariant.isCompleteHFCache(
            at: ModelDownloadStore.cacheFolder(repo: publishedRepoID(quantize: quantize), hubDir: hubDir)
        )
    }
}
