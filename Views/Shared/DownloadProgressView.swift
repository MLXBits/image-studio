import SwiftUI

/// A running download's numbers: how much has landed, of how much, in how long.
nonisolated struct DownloadProgress: Equatable {
    /// Above this much in files still coming down, Cancel asks first (HIG-W5-06).
    static let confirmCancelBytes: Int64 = 1_000_000_000

    let bytes: Int64
    /// Nil or zero when the size isn't known.
    let totalBytes: Int64?
    let elapsed: Duration

    /// The bar's value once the size is known, else nil for an indeterminate
    /// bar. Held below 1 while the bytes overrun an estimate, so a bar never
    /// sits full while the download goes on.
    var fraction: Double? {
        guard let totalBytes, totalBytes > 0 else { return nil }
        return min(Double(bytes) / Double(totalBytes), 0.99)
    }

    /// "4.4 GB of 27 GB · 1:05", without "of …" when the size isn't known or
    /// the download has overrun it, and only the time before any bytes land.
    func detail(locale: Locale = .current) -> String {
        let time = elapsed.formatted(.time(pattern: .minuteSecond).locale(locale))
        guard bytes > 0 else { return time }
        let done = bytes.formatted(.byteCount(style: .file).locale(locale))
        guard let totalBytes, totalBytes > 0, bytes <= totalBytes else {
            return String(
                localized: "\(done) · \(time)", locale: locale, comment: "Download progress: bytes landed, then the time taken"
            )
        }
        return String(
            localized: "\(done) of \(totalBytes.formatted(.byteCount(style: .file).locale(locale))) · \(time)",
            locale: locale,
            comment: "Download progress: bytes landed of the total, then the time taken"
        )
    }
}

/// What a running download's row reads once a second. hf's own progress bars
/// are too noisy to parse, so `bytes` polls the cache folder.
struct DownloadMeter {
    let startedAt: Date
    let bytes: () -> Int64
    /// The files hf is writing now: what a Cancel throws away.
    let partialBytes: () -> Int64
    /// Nil or zero when the size isn't known yet.
    let totalBytes: Int64?
}

/// A running download: a bar, determinate once the size is known, then
/// "Downloading… 4.4 GB of 27 GB · 1:05" and an accessory such as Cancel
/// (HIG-W5-01). Every download in the app shows this.
struct DownloadProgressView<Accessory: View>: View {
    let meter: DownloadMeter
    /// The bar above the numbers, for a narrow column, where the numbers
    /// truncate if they must; else beside them, at their full width.
    var stacked = false
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        TimelineView(.periodic(from: meter.startedAt, by: 1)) { context in
            let progress = DownloadProgress(
                bytes: meter.bytes(), totalBytes: meter.totalBytes,
                elapsed: .seconds(max(0, Int(context.date.timeIntervalSince(meter.startedAt))))
            )
            if stacked {
                VStack(alignment: .leading, spacing: 4) {
                    bar(progress)
                    HStack(spacing: 8) {
                        label(progress)
                        Spacer(minLength: 0)
                        accessory()
                    }
                }
            } else {
                HStack(spacing: 12) {
                    // The bar takes the row's spare width; the numbers keep theirs.
                    bar(progress).frame(minWidth: 80, maxWidth: .infinity)
                    label(progress).fixedSize()
                    accessory()
                }
            }
        }
        // Ahead of a row's Spacer, which would otherwise take half the room.
        .layoutPriority(1)
    }

    private func bar(_ progress: DownloadProgress) -> some View {
        Group {
            if let fraction = progress.fraction {
                ProgressView(value: fraction)
            } else {
                ProgressView()
            }
        }
        .progressViewStyle(.linear)
        .accessibilityLabel("Download progress")
    }

    private func label(_ progress: DownloadProgress) -> some View {
        Text("Downloading… \(progress.detail())")
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.middle)
            .layoutPriority(1)
    }
}

/// A download's Cancel button. When the files still coming down hold more
/// than a gigabyte it asks first: hf never resumes a partly downloaded file
/// (HIG-W5-06).
struct DownloadCancelButton: View {
    let meter: DownloadMeter
    let cancel: () -> Void
    @State private var confirming = false

    var body: some View {
        Button("Cancel") {
            if meter.partialBytes() > DownloadProgress.confirmCancelBytes {
                confirming = true
            } else {
                cancel()
            }
        }
        // A panel can show another Cancel beside it (the Scenario Generator's run).
        .accessibilityLabel("Cancel Download")
        .confirmationDialog("Cancel the download?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Cancel Download", role: .destructive, action: cancel)
            Button("Continue Downloading", role: .cancel) {}
        } message: {
            Text("Files already downloaded are kept. The file in progress starts over next time.")
        }
    }
}
