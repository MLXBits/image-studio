import Darwin
import Foundation

/// How many bytes a Hugging Face download fetches: the repo's files, narrowed
/// to the spec's `include` patterns, summed from `hf models ls -R --json`.
/// The Hub lists every file's exact size, cached or not, so the total matches
/// what the cache folder holds once the download ends.
nonisolated enum HubRepoSize {
    /// Looks a spec's size up. Nil when it can't be known: offline, no `hf`, or
    /// the Hub didn't answer. Swapped out in tests.
    typealias Lookup = @MainActor (_ spec: HFDownloadSpec, _ settings: AppSettings) async -> Int64?

    private struct Entry: Decodable {
        let path: String
        /// Absent for a folder.
        let size: Int64?
    }

    /// The bundled `hf`, run off the main actor.
    @MainActor static let hf: Lookup = { spec, settings in
        guard !settings.hfOffline, let hf = try? settings.toolchain.command(.hf) else { return nil }
        let environment = settings.buildEnvironment()
        return await Task.detached(priority: .utility) {
            guard let out = MfluxProbes.runProbe(
                executable: hf.executable, arguments: hf.arguments + listArgs(spec),
                environment: environment, timeout: 30
            ) else { return nil }
            return totalBytes(listing: Data(out.utf8), include: spec.include)
        }.value
    }

    /// The `hf` arguments that list `spec`'s repo, file by file with sizes.
    static func listArgs(_ spec: HFDownloadSpec) -> [String] {
        var args = ["models", "ls", spec.repo, "--recursive", "--json"]
        if let revision = spec.revision {
            args += ["--revision", revision]
        }
        return args
    }

    /// The summed size of the listed files `include` keeps, or nil when the
    /// listing doesn't parse or keeps nothing.
    static func totalBytes(listing: Data, include: [String]) -> Int64? {
        guard let entries = try? JSONDecoder().decode([Entry].self, from: listing) else { return nil }
        let sizes = entries.compactMap { entry in
            entry.size.flatMap { matches(entry.path, include: include) ? $0 : nil }
        }
        return sizes.isEmpty ? nil : sizes.reduce(0, +)
    }

    /// Whether `hf download --include` fetches `path`: no patterns keeps every
    /// file, and a pattern ending in `/` keeps that folder's contents. hf matches
    /// with Python's `fnmatch`, where `*` also crosses `/`, as `fnmatch(3)` does
    /// without `FNM_PATHNAME`.
    static func matches(_ path: String, include: [String]) -> Bool {
        guard !include.isEmpty else { return true }
        return include.contains { pattern in
            fnmatch(pattern.hasSuffix("/") ? pattern + "*" : pattern, path, 0) == 0
        }
    }
}
