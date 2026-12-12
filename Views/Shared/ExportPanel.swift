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

    /// What an export's name is made from, read from disk.
    nonisolated private struct NameFacts {
        let path: String
        let sidecar: AnySidecar?
        let date: Date

        init(path: String) {
            self.path = path
            sidecar = AnySidecar.read(forImageAt: path)
            date = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? Date()
        }
    }

    /// Asks where to put the images, then exports them. `.done` when all went
    /// well or the user cancelled; the caller shows
    /// ``GalleryMessages/exportAlert(for:)``. No folder gets a lasting grant:
    /// the panel's own grant covers the export (spec §3).
    @discardableResult
    static func run(paths: [String], settings: AppSettings) async -> ExportOutcome {
        guard !paths.isEmpty else { return .done }
        let options = Options(includeSettings: !settings.removeSettingsWhenSharing)
        // The sidecars and dates come off the main actor: a large selection on a
        // slow volume would hold the window before the panel opens.
        let facts = await Task.detached(priority: .userInitiated) { paths.map { NameFacts(path: $0) } }.value
        let names = facts.map { baseName(for: $0) }
        if paths.count == 1 {
            return await exportOne(paths[0], base: names[0], options: options)
        }
        let failed = await exportMany(paths, bases: names, options: options)
        return failed.isEmpty ? .done : .failed(failed)
    }

    private static func baseName(for facts: NameFacts) -> String {
        let prompt = ImageMetadataInfo(sidecar: facts.sidecar, path: facts.path).prompt
        let fallback = ((facts.path as NSString).lastPathComponent as NSString).deletingPathExtension
        return ExportNaming.baseName(prompt: prompt, date: facts.date, fallback: fallback)
    }

    private static func exportOne(_ path: String, base: String, options: Options) async -> ExportOutcome {
        let panel = NSSavePanel()
        panel.title = String(localized: "Export Image", comment: "Export panel title")
        panel.prompt = String(localized: "Export", comment: "Export panel button")
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [options.format.utType]
        panel.nameFieldStringValue = ExportNaming.fileName(base, ext: options.format.fileExtension)
        options.onFormatChange = { [weak panel] format in
            guard let panel else { return }
            panel.allowedContentTypes = [format.utType]
            panel.nameFieldStringValue = ExportNaming.name(panel.nameFieldStringValue, withExtension: format.fileExtension)
        }
        panel.accessoryView = accessory(options)
        guard await panel.presentForWindow(), let chosen = panel.url else { return .done }
        // Never write over the image being exported.
        guard !ImageExporter.isSource(chosen, among: [path]) else { return .overSource(chosen) }
        let format = options.format
        let include = options.includeSettings
        let ok = await Task.detached { ImageExporter.exportReplacing(path, to: chosen, format: format, includeSettings: include) }.value
        return ok ? .done : .failed([chosen])
    }

    /// The open panel grants the folder for this session, so the exports are
    /// written and rewritten in place there.
    private static func exportMany(_ paths: [String], bases: [String], options: Options) async -> [URL] {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Export Images", comment: "Export panel title")
        panel.prompt = String(localized: "Export", comment: "Export panel button")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.accessoryView = accessory(options)
        guard await panel.presentForWindow(), let folder = panel.url else { return [] }
        let format = options.format
        let include = options.includeSettings
        return await Task.detached {
            let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            let names = ExportNaming.uniqueNames(bases, ext: format.fileExtension, existing: existing)
            var failed: [URL] = []
            for (path, name) in zip(paths, names) {
                let url = folder.appendingPathComponent(name)
                if !ImageExporter.exportNew(path, to: url, format: format, includeSettings: include) {
                    failed.append(url)
                }
            }
            return failed
        }.value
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
