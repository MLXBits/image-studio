import AppKit
import UniformTypeIdentifiers

/// Open panels whose choice the app keeps access to. Each chosen folder or
/// file is remembered through ``FileAccess`` before its path is returned, so
/// the App Store build reaches it again after a relaunch (spec §4); the DMG's
/// FileAccess ignores the call. Source-image pickers don't need this: those
/// images are copied into the profile (``AppSettings/adoptSourceImage(_:)``).
enum GrantingPanel {
    /// `startingAt` opens the panel *in* that folder. With nothing selected,
    /// Choose picks it — one click for the first-run models step.
    static func chooseFolder(
        title: String,
        message: String? = nil,
        startingAt start: URL? = nil,
        showsHiddenFiles: Bool = false,
        access: any FileAccess
    ) async -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = showsHiddenFiles
        configure(panel, title: title, message: message, start: start)
        return await run(panel, access: access)
    }

    /// Only files of `allowedContentTypes` can be chosen (HIG-W6-22).
    static func chooseFile(
        title: String, message: String? = nil, startingAt start: URL? = nil,
        allowedContentTypes: [UTType], access: any FileAccess
    ) async -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = allowedContentTypes
        panel.allowsOtherFileTypes = false
        configure(panel, title: title, message: message, start: start)
        return await run(panel, access: access)
    }

    private static func configure(_ panel: NSOpenPanel, title: String, message: String?, start: URL?) {
        panel.allowsMultipleSelection = false
        panel.title = title
        panel.prompt = String(localized: "Choose", comment: "Open panel button")
        // An open panel shows no title bar, so the title alone says nothing: with no
        // message of its own, the title is the message (HIG-W6-22).
        panel.message = message ?? title
        if let start {
            panel.directoryURL = start
        }
    }

    private static func run(_ panel: NSOpenPanel, access: any FileAccess) async -> String? {
        guard await panel.presentForWindow(), let url = panel.url else { return nil }
        access.remember(url)
        return url.path
    }
}

extension UTType {
    /// A LoRA's weights file. Not a system type, so it is declared from its extension.
    static let safetensors = UTType(filenameExtension: "safetensors") ?? .data
}

extension NSSavePanel {
    /// The key window, or the titled window a popover in it belongs to: a popover's
    /// own window can't carry a sheet. A sheet can: the panel stacks on it. A
    /// floating panel (the Scenario Generator) asks for the main window's form, so
    /// the main window carries it.
    private static func sheetHost() -> NSWindow? {
        var window = NSApp.keyWindow
        while let candidate = window, candidate.sheetParent == nil, !candidate.styleMask.contains(.titled) {
            window = candidate.parent
        }
        if let panel = window as? NSPanel, panel.isFloatingPanel, panel.sheetParent == nil {
            return NSApp.mainWindow
        }
        return window ?? NSApp.mainWindow
    }

    /// Shows the panel as a sheet on the window it was asked from, so the app's
    /// other windows stay usable while it is up (HIG-W4-23). With no such window,
    /// a free-standing panel that is not app-modal either. True when the user
    /// chose Open, Choose or Save.
    func presentForWindow() async -> Bool {
        if let window = Self.sheetHost() {
            return await beginSheetModal(for: window) == .OK
        }
        return await begin() == .OK
    }
}
