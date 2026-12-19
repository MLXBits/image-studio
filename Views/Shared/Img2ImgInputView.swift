import AppKit
import SwiftUI

/// The "Image Input" section with the img2img source: one image added by browsing,
/// dropping or pasting, and the strength the output keeps it with. Shared by the
/// Flux, Krea 2 and Z-Image panels. Every path goes through `settings.adoptSourceImage(_:)`.
struct Img2ImgInputView: View {
    private static let info = "Optional reference image for image-to-image generation. Drag an image "
        + "here or click to browse. Higher strength = closer to the original image. "
        + "Lower strength = more creative, prompt dominates."

    @Binding var imagePath: String
    @Binding var imageStrength: Double
    /// Whether the clipboard holds an image, from the params panel's monitor.
    var clipboardHasImage: Bool
    /// Temp-file prefix for pasted images.
    var pastePrefix: String
    /// Takes a dropped or pasted image. The form adopts it and, when it was
    /// generated, its resolved prompt.
    var onAdopt: (String) -> Void

    @Environment(AppSettings.self) private var settings
    @State private var isDropTargeted: Bool = false
    @State private var pasteError: AppAlert?

    var body: some View {
        SectionContainerView(title: "Image Input", info: Self.info) {
            input
        }
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 6) {
            if imagePath.isEmpty {
                addButtons
            } else {
                HStack(spacing: 4) {
                    Spacer()
                    Button {
                        imagePath = ""
                    } label: {
                        Image(systemName: Symbol.clear)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.iconButton)
                    .accessibilityLabel("Remove reference image")
                }
                pickedImage
            }
        }
        .imageDropTarget(isTargeted: $isDropTargeted) { paths in
            guard let path = paths.first else { return }
            onAdopt(path)
        } onFailure: {
            pasteError = ImagePasteboard.dropFailed()
        }
        .dropHighlight(isDropTargeted)
        .errorAlert($pasteError)
        // File ▸ Choose Input Image… and Edit ▸ Paste as Input Image (HIG-W2-07, HIG-W2-14).
        .focusedSceneValue(\.inputImage, InputImageActions(
            chooseTitle: "Choose Input Image…",
            choose: { Task { await browseImage() } },
            pasteTitle: "Paste as Input Image",
            paste: clipboardHasImage ? { pasteImage() } : nil
        ))
    }

    private var addButtons: some View {
        HStack(spacing: 6) {
            Button { Task { await browseImage() } } label: {
                HStack {
                    Image(systemName: "photo.badge.plus")
                    Text("Choose Image…")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Choose reference image")
            .accessibilityHint("Opens a file picker to select an image for image-to-image generation")

            if clipboardHasImage {
                Button { pasteImage() } label: {
                    Image(systemName: Symbol.paste)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                // No key of its own: ⌘V stays Edit ▸ Paste. Edit ▸ Paste as Input Image has ⇧⌘V.
                .accessibilityLabel("Paste image from clipboard")
                .help("Paste image from clipboard (\(KeyboardShortcutCatalog.pasteImage.symbols))")
            }
        }
    }

    private var pickedImage: some View {
        HStack(spacing: 8) {
            if let img = NSImage(contentsOfFile: imagePath) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.nestedMinimum))
                    .thumbnailPreview(imagePath: imagePath)
                    .dragsOut(path: imagePath, removeSettings: settings.removeSettingsWhenSharing)
                    .wellThumbnailCommands(
                        path: imagePath, removeSettings: settings.removeSettingsWhenSharing,
                        label: Text("Input image: \(URL(fileURLWithPath: imagePath).lastPathComponent)"),
                        onPaste: clipboardHasImage ? { pasteImage() } : nil
                    ) { imagePath = "" }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(URL(fileURLWithPath: imagePath).lastPathComponent)
                    .font(.caption).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Text("Strength").font(.caption2).foregroundStyle(.secondary)
                    InfoButton(
                        title: "Image Strength",
                        description: "How faithfully the output follows the original image."
                            + " High strength (75–95%) = stays close to the original, subtle"
                            + " changes. Low strength (15–30%) = more creative freedom, prompt"
                            + " dominates. Think of it as image preservation, not prompt strength."
                    )
                    Slider(value: $imageStrength, in: 0.05 ... 0.95)
                        .onChange(of: imageStrength) { _, v in imageStrength = (v * 20).rounded() / 20 }
                        .accessibilityLabel("Image strength")
                        .accessibilityValue(imageStrength.formatted(.percent.precision(.fractionLength(0))))
                        .accessibilityHint("How much the reference image influences the output. Higher = closer to the original.")
                    SliderValueField(
                        value: $imageStrength.asPercent, range: 5 ... 95, step: 5, fractionDigits: 0,
                        label: "Image strength value", unit: "%"
                    )
                }
            }
        }
    }

    private func pasteImage() {
        do {
            if let path = try ImagePasteboard.pastedImagePath(tempPrefix: pastePrefix) {
                onAdopt(path)
            }
        } catch {
            pasteError = ImagePasteboard.pasteFailed(error)
        }
    }

    private func browseImage() async {
        let urls = await SourceImagePanel.choose(
            message: String(localized: "Choose an image to start from.", comment: "Open panel message: image-to-image source"),
            prompt: String(localized: "Choose", comment: "Open panel button"),
            library: settings.outputDir
        )
        guard let url = urls.first else { return }
        do {
            if let usable = try SourceImageFormat.usablePath(for: url.path, tempPrefix: pastePrefix) {
                imagePath = settings.adoptSourceImage(usable)
            } else {
                pasteError = ImagePasteboard.unreadable()
            }
        } catch {
            pasteError = ImagePasteboard.addFailed(error)
        }
    }
}
