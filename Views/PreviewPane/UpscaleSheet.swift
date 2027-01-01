import AppKit
import SwiftUI

/// Sheet for upscaling one or more existing images with SeedVR2 or Kandinsky ImageSR.
/// It opens on the upscaler used last. Each one keeps its own settings, remembered on
/// confirm, and switching between them keeps both panes' edits. Presented from the
/// "Upscale…" action; a gallery multi-selection passes every selected image, and the
/// chosen settings apply to all of them. On confirm it hands the built jobs back to
/// ``ContentView`` for enqueueing.
struct UpscaleSheet: View {
    /// One image to upscale, paired with the gallery board its result should land in.
    struct Source: Identifiable {
        let id = UUID()
        let path: String
        let board: String
    }

    /// The confirmed jobs, for the chosen upscaler's queue.
    enum Jobs {
        case seedVR2([SeedVR2Job])
        case kandinsky([KandinskyJob])
    }

    let sources: [Source]
    let settings: AppSettings
    let onConfirm: (Jobs) -> Void
    let onCancel: () -> Void

    @State private var upscaler: ModelFamily
    @State private var scale: Int
    @State private var softness: Double
    @State private var is7B: Bool
    @State private var quantize: Int
    /// -1 = random seed each run; otherwise a fixed integer seed (matches the
    /// generation param forms' seed convention).
    @State private var seed: Int = -1
    @State private var kandinskyScale: Int
    @State private var kandinskyCreativity: Int
    @State private var kandinskyUseFlash: Bool
    @State private var kandinskyQuantize: Int
    @State private var sourceSize: CGSize?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Upscale").font(.headline)
                    Text(subtitle)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 16)

            Divider()

            VStack(alignment: .leading, spacing: 18) {
                Picker("Upscaler", selection: $upscaler) {
                    ForEach(ModelFamily.upscalers, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if upscaler == .kandinsky {
                    kandinskyRows
                } else {
                    scaleRow
                    softnessRow
                    modelRow
                    quantizeRow
                    seedRow
                }
            }
            .padding(20)

            Divider()

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle) { confirm() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 440)
        .onAppear(perform: loadSourceSize)
    }

    // MARK: - Rows

    private var scaleHeading: some View {
        HStack {
            Text("Scale").font(.subheadline).fontWeight(.medium)
            Spacer()
            Text(resultDimsLabel)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var scaleRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            scaleHeading
            Picker("Scale", selection: $scale) {
                Text("2×").tag(2)
                Text("3×").tag(3)
                Text("4×").tag(4)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var softnessRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Softness").font(.subheadline).fontWeight(.medium)
                Spacer()
                SliderValueField(value: $softness, range: 0 ... 1, step: 0.05, fractionDigits: 2, label: "Softness value")
            }
            Slider(value: $softness, in: 0 ... 1, step: 0.05)
                .accessibilityLabel("Softness")
            Text("0 keeps maximum detail; higher values smooth noise and artifacts.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var modelRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Model").font(.subheadline).fontWeight(.medium)
            Picker("Model", selection: $is7B) {
                Text("3B — fast").tag(false)
                Text("7B — quality").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var quantizeRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Quantize").font(.subheadline).fontWeight(.medium)
            Picker("Quantize", selection: $quantize) {
                Text("None").tag(0)
                Text("8-bit").tag(8)
                Text("4-bit").tag(4)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var seedRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Text("Seed").font(.subheadline).fontWeight(.medium)
                InfoButton(
                    title: "Random Seed",
                    description: String(
                        localized: """
                        The same seed + input image produces the same upscale every time. \
                        Turn on Random for a new seed each run.
                        """,
                        comment: "Seed info text"
                    )
                )
            }
            HStack(spacing: 4) {
                SeedField(seed: $seed)
                Spacer()
            }
        }
    }

    /// Model and precision are this Mac's: the server runs the 4B at its file's precision.
    @ViewBuilder private var kandinskyRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            scaleHeading
            KandinskyScalePicker(scale: $kandinskyScale).pickerStyle(.segmented).labelsHidden()
        }
        KandinskyCreativitySlider(creativity: $kandinskyCreativity, headingFont: .subheadline.weight(.medium))
        if settings.upscalesOnComfy(.kandinsky) {
            Label("Runs on ComfyUI (4B)", systemImage: "server.rack")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Model").font(.subheadline).fontWeight(.medium)
                KandinskyModelPicker(isFlash: $kandinskyUseFlash).pickerStyle(.segmented).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Precision").font(.subheadline).fontWeight(.medium)
                KandinskyPrecisionPicker(quantize: $kandinskyQuantize).pickerStyle(.segmented).labelsHidden()
            }
        }
    }

    // MARK: - Helpers

    private var chosenScale: Int {
        upscaler == .kandinsky ? kandinskyScale : scale
    }

    /// "Enhance" at 1×, which adds detail without enlarging.
    private var confirmTitle: LocalizedStringKey {
        if chosenScale == 1 {
            return isBatch ? "Enhance \(sources.count)" : "Enhance"
        }
        return isBatch ? "Upscale \(sources.count)" : "Upscale"
    }

    private var isBatch: Bool {
        sources.count > 1
    }

    /// Header subtitle: the single filename, or a count for a multi-selection.
    private var subtitle: String {
        if isBatch {
            return "\(sources.count) images"
        }
        return (sources.first?.path as NSString?)?.lastPathComponent ?? ""
    }

    private var resultDimsLabel: String {
        // Per-image dimensions vary across a batch, so only preview them for a
        // single source; a batch just notes how many images will be upscaled.
        if isBatch {
            return "\(sources.count) images"
        }
        guard let size = sourceSize else { return "" }
        let w = Int(size.width) * chosenScale
        let h = Int(size.height) * chosenScale
        return "\(Int(size.width))×\(Int(size.height)) → \(w)×\(h)"
    }

    init(
        sources: [Source],
        settings: AppSettings,
        onConfirm: @escaping (Jobs) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.sources = sources
        self.settings = settings
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        _upscaler = State(initialValue: settings.lastUpscaler)
        _scale = State(initialValue: [2, 3, 4].contains(settings.seedVR2Scale) ? settings.seedVR2Scale : 2)
        _softness = State(initialValue: settings.seedVR2Softness)
        _is7B = State(initialValue: settings.seedVR2Use7B)
        _quantize = State(initialValue: settings.seedVR2Quantize)
        _kandinskyScale = State(initialValue: [1, 2, 4].contains(settings.kandinskyScale) ? settings.kandinskyScale : 2)
        _kandinskyCreativity = State(initialValue: settings.kandinskyCreativity)
        _kandinskyUseFlash = State(initialValue: settings.kandinskyUseFlash)
        _kandinskyQuantize = State(initialValue: settings.kandinskyQuantize)
    }

    private func loadSourceSize() {
        // Only the single-image case shows source→result dimensions in the header.
        guard !isBatch, let path = sources.first?.path else { return }
        Task.detached(priority: .userInitiated) {
            let size = orientedPixelSize(ofImageAt: path)
            await MainActor.run { sourceSize = size }
        }
    }

    private func confirm() {
        // A half-typed softness or seed commits before it is read.
        PendingFieldCommit.flushAndEndEditing()
        settings.lastUpscaler = upscaler
        onConfirm(upscaler == .kandinsky ? .kandinsky(kandinskyJobs()) : .seedVR2(seedVR2Jobs()))
    }

    /// Remembers the choices as defaults, then builds one job per source. A fixed seed
    /// applies to every image; seed -1 lets the runner pick a fresh one per job.
    private func seedVR2Jobs() -> [SeedVR2Job] {
        settings.seedVR2Scale = scale
        settings.seedVR2Softness = softness
        settings.seedVR2Use7B = is7B
        settings.seedVR2Quantize = quantize
        return sources.map { source in
            let size = outputSize(of: source)
            return SeedVR2Job(
                sourcePath: source.path, scale: scale, softness: softness, is7B: is7B, quantize: quantize,
                seed: seed, board: source.board, width: size.width, height: size.height
            )
        }
    }

    private func kandinskyJobs() -> [KandinskyJob] {
        settings.kandinskyScale = kandinskyScale
        settings.kandinskyCreativity = kandinskyCreativity
        settings.kandinskyUseFlash = kandinskyUseFlash
        settings.kandinskyQuantize = kandinskyQuantize
        // ComfyUI runs the 4B only.
        let isFlash = kandinskyUseFlash && !settings.upscalesOnComfy(.kandinsky)
        return sources.map { source in
            let size = outputSize(of: source)
            return KandinskyJob(
                sourcePath: source.path, scale: kandinskyScale, creativity: kandinskyCreativity,
                isFlash: isFlash, quantize: kandinskyQuantize, board: source.board,
                width: size.width, height: size.height
            )
        }
    }

    /// The source's pixels × the chosen scale; zero when the image can't be read.
    private func outputSize(of source: Source) -> (width: Int, height: Int) {
        guard let size = orientedPixelSize(ofImageAt: source.path) else { return (0, 0) }
        return (Int(size.width) * chosenScale, Int(size.height) * chosenScale)
    }
}
