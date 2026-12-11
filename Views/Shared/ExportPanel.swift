import AppKit
import SwiftUI

/// Image ▸ Export…: a save panel for one image, a folder picker for several,
/// each with a format pop-up and an "Include prompt and settings" checkbox.
@MainActor
enum ExportPanel {
    /// What the accessory view edits.
    @Observable
    final class Options {
        var format: ExportFormat = .png
        var includeSettings: Bool
        @ObservationIgnored var onFormatChange: ((ExportFormat) -> Void)?

        init(includeSettings: Bool) {
            self.includeSettings = includeSettings
        }
    }

    /// Asks where to put the images, then exports them. Returns the files that
    /// could not be written (empty when all went well or the user cancelled);
    /// the caller shows ``GalleryMessages/exportFailed(_:)``.
    @discardableResult
    static func run(paths: [String], settings: AppSettings) async -> [URL] {
        guard !paths.isEmpty else { return [] }
        let options = Options(includeSettings: !settings.removeSettingsWhenSharing)
        let names = paths.map(baseName)
        if paths.count == 1 {
            return await exportOne(paths[0], base: names[0], options: options, settings: settings)
        }
        return await exportMany(paths, bases: names, options: options, settings: settings)
    }

    private static func baseName(for path: String) -> String {
        let prompt = ImageMetadataInfo(sidecar: AnySidecar.read(forImageAt: path), path: path).prompt
        let date = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? Date()
        let fallback = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return ExportNaming.baseName(prompt: prompt, date: date, fallback: fallback)
    }

    private static func exportOne(
        _ path: String, base: String, options: Options, settings: AppSettings
    ) async -> [URL] {
        let panel = NSSavePanel()
        panel.title = String(localized: "Export Image", comment: "Export panel title")
        panel.prompt = String(localized: "Export", comment: "Export panel button")
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [options.format.utType]
        panel.nameFieldStringValue = "\(base).\(options.format.fileExtension)"
        options.onFormatChange = { [weak panel] format in
            guard let panel else { return }
            panel.allowedContentTypes = [format.utType]
            let stem = (panel.nameFieldStringValue as NSString).deletingPathExtension
            panel.nameFieldStringValue = "\(stem).\(format.fileExtension)"
        }
        panel.accessoryView = accessory(options)
        guard await panel.presentForWindow(), let chosen = panel.url else { return [] }
        settings.fileAccess.remember(chosen.deletingLastPathComponent())
        let format = options.format
        let include = options.includeSettings
        let ok = await Task.detached { exportReplacing(path, to: chosen, format: format, includeSettings: include) }.value
        return ok ? [] : [chosen]
    }

    private static func exportMany(
        _ paths: [String], bases: [String], options: Options, settings: AppSettings
    ) async -> [URL] {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Export Images", comment: "Export panel title")
        panel.prompt = String(localized: "Export", comment: "Export panel button")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.accessoryView = accessory(options)
        guard await panel.presentForWindow(), let folder = panel.url else { return [] }
        settings.fileAccess.remember(folder)
        let format = options.format
        let include = options.includeSettings
        return await Task.detached {
            let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            let names = ExportNaming.uniqueNames(bases, ext: format.fileExtension, existing: existing)
            var failed: [URL] = []
            for (path, name) in zip(paths, names) {
                let url = folder.appendingPathComponent(name)
                if !ImageExporter.export(path, to: url, format: format, includeSettings: include) {
                    failed.append(url)
                }
            }
            return failed
        }.value
    }

    /// The save panel already asked about replacing `url`: write beside it,
    /// then swap, so a failed export leaves the old file alone.
    nonisolated private static func exportReplacing(
        _ path: String, to url: URL, format: ExportFormat, includeSettings: Bool
    ) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            return ImageExporter.export(path, to: url, format: format, includeSettings: includeSettings)
        }
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).\(format.fileExtension)")
        guard ImageExporter.export(path, to: temp, format: format, includeSettings: includeSettings) else { return false }
        defer { try? fm.removeItem(at: temp) }
        return (try? fm.replaceItemAt(url, withItemAt: temp)) != nil
    }

    private static func accessory(_ options: Options) -> NSView {
        let host = NSHostingView(rootView: ExportAccessoryView(options: options))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        return host
    }
}

/// The panel's two choices: the format, and whether the file carries the
/// prompt and settings.
private struct ExportAccessoryView: View {
    @Bindable var options: ExportPanel.Options

    var body: some View {
        HStack(spacing: 16) {
            Picker("Format", selection: $options.format) {
                ForEach(ExportFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .fixedSize()
            .onChange(of: options.format) { _, format in options.onFormatChange?(format) }
            Toggle("Include prompt and settings", isOn: $options.includeSettings)
        }
        .padding(12)
    }
}
