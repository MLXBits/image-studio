import SwiftUI

/// Which of the app's single-instance windows are open, for the menu bar: ⇧⌘M and
/// ⌥⌘N close their window when it is open, as ⌥⌘G closes the Scenario Generator.
@MainActor
@Observable
final class OpenWindows {
    var models = false
    var notepad = false
}

extension View {
    /// Keeps `flag` true while this window's content is on screen.
    func tracksOpenWindow(_ flag: ReferenceWritableKeyPath<OpenWindows, Bool>, in windows: OpenWindows) -> some View {
        onAppear { windows[keyPath: flag] = true }
            .onDisappear { windows[keyPath: flag] = false }
    }
}
