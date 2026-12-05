import SwiftUI

/// The zoom readout the full-size viewer and Compare show while zoomed
/// (HIG-W6-14): a percentage of actual size, or a factor over fit.
struct ZoomReadoutText: View {
    let readout: ImageZoomState.Readout

    var body: some View {
        text
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityLabel("Zoom")
            .accessibilityValue(text)
    }

    private var text: Text {
        switch readout {
        case let .percent(pointsPerPixel):
            Text(Double(pointsPerPixel), format: .percent.precision(.fractionLength(0)))
        case let .factor(scale):
            Text(
                "\(Double(scale), format: .number.precision(.fractionLength(1)))×",
                comment: "Zoom readout: how far an image is zoomed over fit, as in 2.0×"
            )
        }
    }
}
