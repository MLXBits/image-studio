import AppKit

/// The open panel for a source image (img2img input, Edit references, a template's
/// example): it shows only the images ``SourceImageFormat`` takes, says what the
/// image is for, and names its button for the task (HIG-W6-22). The panel attaches
/// to the asking window as a sheet.
///
/// Its choice isn't remembered through ``FileAccess``: a source image is copied
/// into the profile when it is adopted (``AppSettings/adoptSourceImage(_:)``).
enum SourceImagePanel {
    /// The chosen files, in the order the panel returns them; empty on Cancel.
    static func choose(message: String, prompt: String, allowsMultiple: Bool = false, library: String) async -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = SourceImageFormat.contentTypes
        panel.allowsOtherFileTypes = false
        panel.allowsMultipleSelection = allowsMultiple
        panel.message = message
        panel.prompt = prompt
        panel.startInLibrary(library)
        guard await panel.presentForWindow() else { return [] }
        return panel.urls
    }
}
