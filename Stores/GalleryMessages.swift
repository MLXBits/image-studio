import Foundation

/// What the gallery says when it leaves images alone on purpose (a refusal, for
/// the status toast) or when a file operation fails (one ``AppAlert``).
/// Refusals say what to do; failures say why, without repeating the title, and
/// name the files only by name (HIG-W4-13, HIG-W4-14).
nonisolated enum GalleryMessages {
    static var renameToDefault: String {
        String(
            localized: "“Default” is the library's own folder. Choose another name.",
            comment: "Rename refused: the name is reserved"
        )
    }

    // MARK: - Refusals

    static func inDropArea(_ name: String) -> String {
        String(
            localized: "\(name) is in use as a source image. Clear it from the drop area first.",
            comment: "Gallery refusal. The argument is an image file name."
        )
    }

    static func isPick(_ name: String) -> String {
        String(
            localized: "\(name) is flagged as a pick. Clear the flag (press P again) before moving it to the Trash.",
            comment: "Refusal. The argument is an image file name."
        )
    }

    /// What a batch left alone, or nil when it left nothing.
    static func kept(inDropArea: Int, picks: Int) -> String? {
        var parts: [String] = []
        if inDropArea > 0 {
            parts.append(String(
                localized: "Kept \(inDropArea) images in use as source images. Clear them from the drop area first.",
                comment: "Gallery refusal after a batch. The argument is a count."
            ))
        }
        if picks > 0 {
            parts.append(String(
                localized: "Kept \(picks) images flagged as picks. Clear the flag (press P) first.",
                comment: "Gallery refusal after a batch delete. The argument is a count."
            ))
        }
        return parts.isEmpty ? nil : AppAlert.sentences(parts.joined(separator: " "))
    }

    static func folder(_ folder: String, holdsSource name: String) -> String {
        String(
            localized: "“\(folder)” contains \(name), which is in use as a source image. Clear it from the drop area first.",
            comment: "Gallery refusal. The arguments are a folder name and an image file name."
        )
    }

    static func folder(_ folder: String, holdsPick name: String) -> String {
        String(
            localized: """
            “\(folder)” contains \(name), which is flagged as a pick. \
            Clear the flag (press P again) before moving the folder to the Trash.
            """,
            comment: "Refusal. The arguments are a folder name and an image file name."
        )
    }

    // MARK: - Failures

    /// Images or a folder that didn't go to the Trash, with the first one's error.
    static func trashFailed(_ files: [URL], error: Error?) -> AppAlert {
        let title = String(localized: "Couldn't Move to the Trash", comment: "Alert title")
        let reason = error.flatMap { AppAlert.reason($0) }
        let message: String
        if files.count == 1 {
            let name = files[0].lastPathComponent
            message = AppAlert.sentences(
                reason ?? String(localized: "\(name) is still in the library.", comment: "Trash failed. The argument is a file name."),
                String(localized: "You can move it to the Trash in Finder.", comment: "Trash failed: the next step")
            )
        } else {
            let names = list(files.map(\.lastPathComponent))
            message = AppAlert.sentences(
                String(localized: "\(names) are still in the library.", comment: "Trash failed. The argument is a list of file names."),
                reason,
                String(localized: "You can move them to the Trash in Finder.", comment: "Trash failed: the next step")
            )
        }
        return AppAlert(title: title, message: message, files: files)
    }

    /// Images or folders an undo couldn't take back out of the Trash.
    static func putBackFailed(_ names: [String]) -> AppAlert {
        AppAlert(
            title: String(localized: "Couldn't Put Back from the Trash", comment: "Alert title: undo of a delete failed"),
            message: String(
                localized: "Not put back: \(list(names)). Another file now has the same name, or the Trash no longer holds it.",
                comment: "Undo of a delete failed. The argument is a list of file names."
            )
        )
    }

    /// A folder rename that was refused or failed: `reason` is a whole sentence.
    static func renameFailed(_ reason: String, folder: URL? = nil) -> AppAlert {
        AppAlert(
            title: String(localized: "Couldn't Rename the Folder", comment: "Alert title"),
            message: reason,
            files: folder.map { [$0] } ?? []
        )
    }

    /// A new folder that was refused or failed: `reason` is a whole sentence.
    static func createFailed(_ reason: String, folder: URL? = nil) -> AppAlert {
        AppAlert(
            title: String(localized: "Couldn't Make the Folder", comment: "Alert title"),
            message: reason,
            files: folder.map { [$0] } ?? []
        )
    }

    /// Images that didn't move to another folder, each with its error. Every
    /// distinct reason is given; an image whose settings file stayed behind
    /// did move, so it isn't listed as still in its folder.
    static func moveFailed(_ failures: [(file: URL, error: Error)]) -> AppAlert {
        let files = failures.map(\.file)
        var reasons: [String] = []
        for reason in failures.compactMap({ AppAlert.reason($0.error) }) where !reasons.contains(reason) {
            reasons.append(reason)
        }
        let stayed = failures.filter { failure in
            if case .sidecarLeftBehind? = failure.error as? GalleryMoveError {
                return false
            }
            return true
        }.map(\.file.lastPathComponent)
        let stayedLine: String? = switch stayed.count {
        case 0:
            nil
        case 1:
            String(localized: "\(stayed[0]) is still in its folder.", comment: "Move failed. The argument is a file name.")
        default:
            String(
                localized: "\(list(stayed)) are still in their folders.",
                comment: "Move failed. The argument is a list of file names."
            )
        }
        let title = failures.count > 1
            ? String(localized: "Couldn't Move Some Images", comment: "Alert title")
            : String(localized: "Couldn't Move the Image", comment: "Alert title")
        // One image: its reason says it all, when there is one.
        let message = failures.count == 1 && !reasons.isEmpty
            ? AppAlert.sentences(reasons[0])
            : ([stayedLine] + reasons).compactMap(\.self).joined(separator: " ")
        return AppAlert(title: title, message: message, files: files)
    }

    /// Images Remove Prompt and Settings couldn't rewrite. `inTrash` are the ones
    /// that aren't back in their folder either, whose original the Trash still holds.
    /// `replaced` have another file at their path, which may not be the image, so
    /// their message claims nothing about the file or the Trash.
    static func stripFailed(_ files: [URL], inTrash stranded: [URL] = [], replaced: [URL] = []) -> AppAlert {
        let kept = files.filter { !stranded.contains($0) && !replaced.contains($0) }
        let messages = [
            kept.isEmpty ? nil : stillHasSettings(kept),
            stranded.isEmpty ? nil : originalsInTrash(stranded),
            replaced.isEmpty ? nil : notChanged(replaced),
        ]
        return AppAlert(
            title: String(localized: "Couldn't Remove Prompt and Settings", comment: "Alert title"),
            message: messages.compactMap(\.self).joined(separator: "\n\n"),
            files: files
        )
    }

    private static func originalsInTrash(_ files: [URL]) -> String {
        let names = list(files.map(\.lastPathComponent))
        return files.count == 1
            ? String(
                localized: """
                \(names) couldn't be changed or put back in its folder. Its original is in the \
                Trash, and you can recover it from there.
                """,
                comment: "Remove failed and the image couldn't be put back. The argument is a file name."
            )
            : String(
                localized: """
                \(names) couldn't be changed or put back in their folder. Their originals are in \
                the Trash, and you can recover them from there.
                """,
                comment: "Remove failed and the images couldn't be put back. The argument is a list of file names."
            )
    }

    private static func notChanged(_ files: [URL]) -> String {
        let names = list(files.map(\.lastPathComponent))
        return files.count == 1
            ? String(
                localized: "\(names) couldn't be changed. Check the file in its folder.",
                comment: "Remove failed and the file at the image's path changed. The argument is a file name."
            )
            : String(
                localized: "\(names) couldn't be changed. Check the files in their folder.",
                comment: "Remove failed and the files at the images' paths changed. The argument is a list of file names."
            )
    }

    private static func stillHasSettings(_ files: [URL]) -> String {
        let names = list(files.map(\.lastPathComponent))
        return files.count == 1
            ? String(
                localized: """
                \(names) still has its prompt and settings. Check that the file isn't locked \
                and that you can change its folder.
                """,
                comment: "Remove failed. The argument is a file name."
            )
            : String(
                localized: """
                \(names) still have their prompt and settings. Check that the files aren't locked \
                and that you can change their folder.
                """,
                comment: "Remove failed. The argument is a list of file names."
            )
    }

    /// Images Export… couldn't write.
    static func exportFailed(_ files: [URL]) -> AppAlert {
        let count = files.count
        let names = list(files.map(\.lastPathComponent))
        let message = count == 1
            ? String(
                localized: "\(names) wasn't exported. Check that you can write to the folder you chose.",
                comment: "Export failed. The argument is a file name."
            )
            : String(
                localized: "\(names) weren't exported. Check that you can write to the folder you chose.",
                comment: "Export failed. The argument is a list of file names."
            )
        return AppAlert(
            title: String(localized: "Couldn't Export \(count) Images", comment: "Alert title. The argument is a count."),
            message: message,
            files: files
        )
    }

    /// The alert after Export…, or nil when there is nothing to say.
    static func exportAlert(for outcome: ExportOutcome) -> AppAlert? {
        switch outcome {
        case .done:
            nil
        case let .failed(files):
            exportFailed(files)
        case let .overSource(file):
            AppAlert(
                title: String(localized: "Couldn't Export the Image", comment: "Alert title"),
                message: String(
                    localized: "You can't replace an image you're exporting. Choose another name or folder.",
                    comment: "Export refused: the chosen file is the image being exported"
                ),
                files: [file]
            )
        }
    }

    /// Copy put fewer images on the clipboard than it was asked to, or nil when
    /// it put them all. With none, the clipboard may hold what it held before,
    /// or nothing (the pasteboard refused the images after it was cleared), so
    /// the message claims neither.
    static func copyFailed(asked: Int, copied: Int) -> AppAlert? {
        let missing = asked - copied
        guard missing > 0 else { return nil }
        let held = copied == 0
            ? String(localized: "Nothing was copied to the clipboard.", comment: "Copy failed: nothing was copied")
            : String(
                localized: "The other \(copied) images are on the clipboard.",
                comment: "Copy failed for some images. The argument is how many were copied."
            )
        return AppAlert(
            title: String(
                localized: "Couldn't Copy \(missing) Images",
                comment: "Alert title. The argument is how many images weren't copied."
            ),
            message: AppAlert.sentences(
                held,
                String(
                    localized: "An image is left out when it can't be read, or when its prompt and settings can't be removed.",
                    comment: "Copy failed: why an image is left out"
                )
            )
        )
    }

    /// Cleaned images whose originals an undo couldn't put back.
    static func unstripFailed(_ names: [String]) -> AppAlert {
        AppAlert(
            title: String(localized: "Couldn't Put Back the Originals", comment: "Alert title: undo of Remove Prompt and Settings failed"),
            message: String(
                localized: """
                \(list(names)) still have no prompt and settings. The original is no longer in the Trash, \
                or the image was moved or replaced since.
                """,
                comment: "Undo of Remove Prompt and Settings failed. The argument is a list of image file names."
            )
        )
    }

    private static func list(_ names: [String]) -> String {
        names.formatted(.list(type: .and))
    }
}
