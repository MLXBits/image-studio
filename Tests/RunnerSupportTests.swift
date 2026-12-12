import Foundation
@testable import MLXBits_Image_Studio
import Testing

struct RunnerSupportTests {
    private static let stepDir = "/Caches/stepwise/job"

    // MARK: - withoutMfluxEmbedding

    @Test func theOptOutIsAppendedOnce() {
        let once = RunnerSupport.withoutMfluxEmbedding(["--prompt", "x"], optOut: "--no-exif")
        #expect(once == ["--prompt", "x", "--no-exif"])
        #expect(RunnerSupport.withoutMfluxEmbedding(once, optOut: "--no-exif") == once)
        // An mflux before 0.21.0 knows the option by its first name only.
        let legacy = RunnerSupport.withoutMfluxEmbedding(["--prompt", "x"], optOut: "--no-metadata")
        #expect(legacy == ["--prompt", "x", "--no-metadata"])
        #expect(RunnerSupport.withoutMfluxEmbedding(legacy, optOut: "--no-exif") == legacy)
    }

    /// An mflux with neither name rejects both with exit 2, so neither is sent there.
    @Test func noOptOutIsSentToAnMfluxWithoutOne() {
        #expect(RunnerSupport.withoutMfluxEmbedding(["--prompt", "x"], optOut: nil) == ["--prompt", "x"])
    }

    // MARK: - reconcileBatch

    /// The reconcile records what the run hasn't, whether or not a sidecar is on disk.
    @Test func reconcileRecordsWhatTheRunHasNot() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reconcile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var png = [UInt8](repeating: 0, count: 12)
        png[8] = 0xAE; png[9] = 0x42; png[10] = 0x60; png[11] = 0x82
        let paths = [1: "a.png", 2: "b.png", 3: "missing.png"].sorted { $0.key < $1.key }
            .map { (seed: $0.key, path: dir.appendingPathComponent($0.value).path) }
        for item in paths.prefix(2) {
            try Data(png).write(to: URL(fileURLWithPath: item.path))
            try Data("{}".utf8).write(to: MetadataSidecar.sidecarURL(for: item.path))
        }
        var recorded: [Int] = []
        let verified = RunnerSupport.reconcileBatch(paths, recorded: [paths[0].path]) { seed, _ in recorded.append(seed) }
        #expect(verified.map(\.seed) == [1, 2])
        #expect(recorded == [2])
    }

    // MARK: - commandLine

    @Test func aMultiLinePromptKeepsTheCommandOnOneLine() {
        let line = RunnerSupport.commandLine(
            tool: "mflux-generate",
            args: ["--prompt", "a sign\nreading No space left on device\r\nat night"]
        )
        #expect(line.split(whereSeparator: \.isNewline).count == 1)
        #expect(line == #"$ mflux-generate --prompt a sign\nreading No space left on device\nat night"#)
        #expect(FailureSummary.cause(message: "x", log: line + "\n\nValueError: bad size\n") == nil)
    }

    // MARK: - appendLog (carriage-return handling)

    @Test func appendLogPlainText() {
        #expect(RunnerSupport.appendLog("abc", to: "") == "abc")
        #expect(RunnerSupport.appendLog("def", to: "abc") == "abcdef")
    }

    @Test func appendLogCarriageReturnRewindsCurrentLine() {
        // No newline yet: \r clears the whole buffer (tqdm overwriting a single line).
        #expect(RunnerSupport.appendLog("12345\rXY", to: "") == "XY")
    }

    @Test func appendLogCarriageReturnKeepsPriorLines() {
        // \r rewinds only to the start of the last line, preserving completed lines.
        #expect(RunnerSupport.appendLog("line1\nold\rnew", to: "") == "line1\nnew")
    }

    // MARK: - appendLog (stepwise save lines, issue #23)

    @Test func appendLogDropsStepwiseSaveLinesSoTheBarRewinds() {
        let chunk = "\r  0%|          | 0/4 [00:00<?, ?it/s]"
            + "INFO: Image saved successfully at: \(Self.stepDir)/seed_1_step1of4.png\n"
            + "INFO: Metadata embedded successfully at: \(Self.stepDir)/seed_1_step1of4.png\n"
            + "\r 25%|██▌       | 1/4 [00:04<00:13,  4.42s/it]"
        let log = RunnerSupport.appendLog(chunk, to: "▸ Loading model...\n", stepwiseDir: Self.stepDir)
        #expect(log == "▸ Loading model...\n 25%|██▌       | 1/4 [00:04<00:13,  4.42s/it]")
    }

    @Test func appendLogDropsStepwiseSaveLineSplitAcrossChunks() {
        let bar = " 50%|█████     | 2/4 [00:08<00:08,  4.40s/it]"
        var log = RunnerSupport.appendLog(bar + "INFO: Image saved succ", to: "", stepwiseDir: Self.stepDir)
        log = RunnerSupport.appendLog("essfully at: \(Self.stepDir)/seed_1_composite.png", to: log, stepwiseDir: Self.stepDir)
        log = RunnerSupport.appendLog("\n", to: log, stepwiseDir: Self.stepDir)
        #expect(log == bar)
    }

    @Test func appendLogKeepsAWarningThatQuotesAStepwiseSaveLine() {
        let chunk = "WARNING: unexpected INFO: Image saved successfully at: \(Self.stepDir)/x.png\n"
        #expect(RunnerSupport.appendLog(chunk, to: "", stepwiseDir: Self.stepDir) == chunk)
    }

    @Test func appendLogKeepsFinalImageAndOtherLines() {
        let chunk = "INFO: Image saved successfully at: /Pictures/out.png\n"
            + "INFO: Metadata embedded successfully at: /Pictures/out.png\n"
            + "WARNING: something in \(Self.stepDir)/x.png\n"
            + "INFO: Image saved successfully at: \(Self.stepDir)-other/x.png\n"
        #expect(RunnerSupport.appendLog(chunk, to: "", stepwiseDir: Self.stepDir) == chunk)
    }

    @Test func appendLogWithoutStepwiseDirKeepsSaveLines() {
        let chunk = "INFO: Image saved successfully at: \(Self.stepDir)/seed_1_step1of4.png\n"
        #expect(RunnerSupport.appendLog(chunk, to: "") == chunk)
    }

    // MARK: - insertBeforeLastLine

    @Test func insertBeforeLastLinePlacesTextAheadOfTrailingLine() {
        #expect(RunnerSupport.insertBeforeLastLine("a\nb", text: "X") == "a\nXb")
    }

    @Test func insertBeforeLastLineWithoutNewlinePrepends() {
        #expect(RunnerSupport.insertBeforeLastLine("abc", text: "X") == "Xabc")
    }

    // MARK: - crashReason (#32)

    @Test func crashReasonNamesTheSignal() {
        #expect(RunnerSupport.crashReason("The generation process", signal: SIGABRT)
            == "The generation process crashed (signal 6: Abort trap). Check the log.")
        #expect(RunnerSupport.crashReason("mflux-save", signal: SIGKILL)
            == "mflux-save crashed (signal 9: Killed). Check the log.")
        #expect(RunnerSupport.crashReason("The warm driver", signal: SIGSEGV)
            == "The warm driver crashed (signal 11: Segmentation fault). Check the log.")
    }

    // MARK: - formatDuration

    @Test func formatDurationSubMinute() {
        #expect(RunnerSupport.formatDuration(5) == "5.0s")
        #expect(RunnerSupport.formatDuration(0.5) == "0.5s")
    }

    @Test func formatDurationOverMinute() {
        #expect(RunnerSupport.formatDuration(65) == "1m 5s")
        #expect(RunnerSupport.formatDuration(125) == "2m 5s")
    }

    // MARK: - Warm-driver LoRA strengths

    /// The slider has no step, so a strength can carry more decimals than the field shows. The warm
    /// model applies the strength its fingerprint names: two strengths that key alike apply alike.
    @Test func driverLoraScalesMatchTheFingerprint() {
        let a = LoraEntry(path: "/tmp/a.safetensors", strength: 0.8034)
        let b = LoraEntry(path: "/tmp/a.safetensors", strength: 0.8012)
        #expect(RunnerSupport.driverLoraKey([a]) == RunnerSupport.driverLoraKey([b]))
        #expect(RunnerSupport.driverLoraScales([a]) == [0.8])
        #expect(RunnerSupport.driverLoraScales([b]) == [0.8])
        // The same rounding as the key and `--lora-scales`, half cases included.
        let half = LoraEntry(path: "/tmp/a.safetensors", strength: 0.125)
        #expect(RunnerSupport.driverLoraKey([half]).hasSuffix("@0.12"))
        #expect(RunnerSupport.driverLoraScales([half]) == [0.12])
        #expect(RunnerSupport.driverLoraScales([LoraEntry(path: "/tmp/a.safetensors", strength: -0.5)]) == [-0.5])
    }

    // MARK: - expandedPaths

    @Test func expandedPathsAppendsSeedSuffix() {
        let paths = RunnerSupport.expandedPaths(from: "/tmp/img_1.png", seeds: [1, 2])
        #expect(paths.count == 2)
        #expect(paths[0].seed == 1)
        #expect(paths[0].path == "/tmp/img_1_seed_1.png")
        #expect(paths[1].path == "/tmp/img_1_seed_2.png")
    }

    // MARK: - runSucceeded (Stop vs. mflux's caught SIGTERM)

    @Test func runSucceededOnACleanExit() {
        #expect(RunnerSupport.runSucceeded(exitStatus: 0, stopped: false, outputComplete: true))
    }

    @Test func runSucceededWhenStopLandedAfterTheImageWasSaved() {
        // mflux#1027: SIGTERM during decode or save still writes the image, then exits 143.
        #expect(RunnerSupport.runSucceeded(exitStatus: 143, stopped: true, outputComplete: true))
    }

    @Test func runDidNotSucceedWhenStopLandedBeforeTheImage() {
        #expect(!RunnerSupport.runSucceeded(exitStatus: 143, stopped: true, outputComplete: false))
        #expect(!RunnerSupport.runSucceeded(exitStatus: 15, stopped: true, outputComplete: false))
    }

    @Test func runDidNotSucceedOnAnUnstoppedFailureEvenWithAnImage() {
        #expect(!RunnerSupport.runSucceeded(exitStatus: 1, stopped: false, outputComplete: true))
    }

    // MARK: - isPNGComplete

    @Test func isPNGCompleteDetectsIENDCRC() throws {
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("complete-\(UUID().uuidString).png")
        // Twelve+ bytes ending in the IEND chunk CRC (AE 42 60 82).
        var bytes: [UInt8] = Array(repeating: 0, count: 12)
        bytes[8] = 0xAE; bytes[9] = 0x42; bytes[10] = 0x60; bytes[11] = 0x82
        try Data(bytes).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(RunnerSupport.isPNGComplete(at: url.path))
    }

    @Test func isPNGCompleteRejectsTruncatedFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("short-\(UUID().uuidString).png")
        try Data([0x89, 0x50, 0x4E]).write(to: url) // < 12 bytes
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(!RunnerSupport.isPNGComplete(at: url.path))
    }

    @Test func isPNGCompleteRejectsWrongTrailer() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("bad-\(UUID().uuidString).png")
        try Data(Array(repeating: UInt8(0), count: 16)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(!RunnerSupport.isPNGComplete(at: url.path))
    }

    @Test func isPNGCompleteMissingFileIsFalse() {
        #expect(!RunnerSupport.isPNGComplete(at: "/nonexistent/\(UUID().uuidString).png"))
    }

    // MARK: - imagesLanded (support nudge count)

    /// A single image sets only `outputPath`; a batch sets `outputPaths` to
    /// what actually landed.
    @Test func imagesLandedCountsWhatTheJobSaved() {
        #expect(RunnerSupport.imagesLanded(outputPath: "/Lib/a.png", outputPaths: []) == 1)
        #expect(RunnerSupport.imagesLanded(outputPath: "/Lib/a.png", outputPaths: ["/Lib/a.png", "/Lib/b.png"]) == 2)
        #expect(RunnerSupport.imagesLanded(outputPath: nil, outputPaths: []) == 0)
    }

    // MARK: - noImageReason (exit 0 without an image)

    /// mflux logs a failed save and exits 0; the job fails with that error.
    @Test func noImageReasonUsesTheLastErrorLine() {
        let log = """
        ERROR: first problem
        100%|██████████| 4/4
        ERROR: Error saving image: [Errno 1] Operation not permitted: '/Lib/a.png'
        ▸ Decoding image...
        """
        #expect(RunnerSupport.noImageReason(log: log, destination: "/Lib/a.png")
            == "Error saving image: [Errno 1] Operation not permitted: '/Lib/a.png'")
    }

    @Test func noImageReasonFindsAPrefixedErrorLine() {
        let log = "12:00:01 ERROR: Error saving image: [Errno 28] No space left on device\n"
        #expect(RunnerSupport.noImageReason(log: log, destination: "/Lib/a.png")
            == "Error saving image: [Errno 28] No space left on device")
    }

    @Test func noImageReasonNamesThePathWhenNothingWasLogged() {
        #expect(RunnerSupport.noImageReason(log: "▸ Decoding image...\n", destination: "/Lib/a.png")
            == "mflux reported success but wrote no image to /Lib/a.png")
    }
}

// MARK: - uniqueOutputPath

struct OutputNamingTests {
    private static func make(_ seed: Int?, taken: Set<String> = []) -> String {
        RunnerSupport.uniqueOutputPath(dir: "/out", prefix: "image", timestamp: 100, seed: seed) { taken.contains($0) }
    }

    @Test func freeNameKeepsExistingFormat() {
        #expect(Self.make(42) == "/out/image_100_42.png")
    }

    @Test func sameSecondCollisionGetsSuffixTwo() {
        #expect(Self.make(42, taken: ["/out/image_100_42.png"]) == "/out/image_100_42_2.png")
    }

    @Test func thirdCollisionGetsSuffixThree() {
        #expect(Self.make(42, taken: ["/out/image_100_42.png", "/out/image_100_42_2.png"]) == "/out/image_100_42_3.png")
    }

    @Test func resolvedRandomSeedAppearsInName() {
        let path = Self.make(123_456)
        #expect(path.contains("123456"))
        #expect(!path.contains("rnd"))
    }

    @Test func multiSeedTemplateStaysParseableByExpandedPaths() {
        #expect(Self.make(nil) == "/out/image_100.png")
        let second = Self.make(nil, taken: ["/out/image_100.png"])
        #expect(RunnerSupport.expandedPaths(from: second, seeds: [5, 9]).map(\.path)
            == ["/out/image_100_2_seed_5.png", "/out/image_100_2_seed_9.png"])
    }
}
