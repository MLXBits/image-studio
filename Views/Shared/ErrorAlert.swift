import AppKit
import SwiftUI

extension View {
    /// Shows `alert` while it is set; dismissing it sets it to nil, unless
    /// another alert replaced it meanwhile, which then shows next. OK is the
    /// default button. An alert about a file also offers Show in Finder, so the
    /// message needn't spell out its path (HIG-W4-13).
    func errorAlert(_ alert: Binding<AppAlert?>) -> some View {
        errorAlert(alert.wrappedValue) { shown in
            if alert.wrappedValue == shown {
                alert.wrappedValue = nil
            }
        }
    }

    /// Shows `alert` while it is set, and calls `dismiss` with the alert on
    /// screen when it goes: that one, not whatever `alert` is by then. When
    /// `alert` is still set after that, it shows next.
    func errorAlert(_ alert: AppAlert?, dismiss: @escaping (AppAlert) -> Void) -> some View {
        modifier(ErrorAlertModifier(alert: alert, dismiss: dismiss))
    }
}

private struct ErrorAlertModifier: ViewModifier {
    let alert: AppAlert?
    let dismiss: (AppAlert) -> Void

    /// The alert on screen. Kept apart from `alert`, which can change while it
    /// shows: a showing alert keeps its content, and closing one has to be a
    /// change SwiftUI sees, so the next one opens.
    @State private var presented: AppAlert?
    /// `alert` as of its last change, which the deferred show reads, so it
    /// never shows one that has gone meanwhile.
    @State private var latest: AppAlert?

    func body(content: Content) -> some View {
        content
            .alert(
                Text(verbatim: presented?.title ?? ""),
                isPresented: Binding(
                    get: { presented != nil },
                    set: {
                        if !$0 {
                            presented = nil
                        }
                    }
                ),
                presenting: presented
            ) { shown in
                if shown.files.isEmpty {
                    Button("OK", role: .cancel) { close(shown) }
                } else {
                    // OK first, with no role: the first plain button is the alert's
                    // default, so Return dismisses rather than opening Finder.
                    Button("OK") { close(shown) }
                    Button("Show in Finder") {
                        close(shown)
                        NSWorkspace.shared.activateFileViewerSelecting(shown.files)
                    }
                }
            } message: { shown in
                Text(verbatim: shown.message)
            }
            .onChange(of: alert, initial: true) {
                latest = alert
                present()
            }
            .onChange(of: presented) { present() }
    }

    private func close(_ shown: AppAlert) {
        presented = nil
        dismiss(shown)
    }

    /// Shows ``latest`` once nothing is on screen, a turn of the run loop later
    /// so the alert that just closed has gone; with nothing to show, closes the
    /// one on screen.
    private func present() {
        guard latest != nil else {
            presented = nil
            return
        }
        guard presented == nil else { return }
        Task {
            if presented == nil {
                presented = latest
            }
        }
    }
}
