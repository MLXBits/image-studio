import SwiftUI

/// A profile action the toolbar menu asks ``ContentView`` to present.
enum ProfileAction: Identifiable {
    case create
    case rename(Profile)
    case remove(Profile)

    var id: String {
        switch self {
        case .create: "create"
        case let .rename(profile): "rename-\(profile.id)"
        case let .remove(profile): "remove-\(profile.id)"
        }
    }
}

/// The toolbar's profile switcher: the active profile's name, a one-click list
/// of profiles, and New / Rename / Remove. Rename and Remove act on the active
/// profile — you change the profile you're in.
struct ProfileMenu: View {
    @Environment(ProfileStore.self) private var profiles
    var onAction: (ProfileAction) -> Void
    var onShowQueue: () -> Void

    var body: some View {
        Menu {
            ProfileMenuContent(profiles: profiles, onAction: onAction, onShowQueue: onShowQueue)
        } label: {
            Label(profiles.activeProfile?.name ?? "Profile", systemImage: "person.crop.circle")
        }
        // On the Menu, not the label: linked against the macOS 26 SDK, the
        // toolbar's icon-only style overrides a style set inside the label.
        .labelStyle(.titleAndIcon)
        .help("Switch profile — each has its own library, notepad, prompt history and queue")
    }
}

/// The profile list and New / Rename / Remove, in the toolbar's profile menu
/// and File ▸ Profile (HIG-W3-03).
struct ProfileMenuContent: View {
    let profiles: ProfileStore
    /// Nil disables the whole menu: the main window presents New, Rename and
    /// Remove, and finishes a switch.
    var onAction: ((ProfileAction) -> Void)?
    /// Nil disables Show Queue.
    var onShowQueue: (() -> Void)?

    var body: some View {
        let blockReason = profiles.switchBlockReason
        // Inline Picker inside a Menu: native
        // checkmark on the active profile, one click to switch.
        Picker("Profile", selection: Binding(
            get: { profiles.activeProfileID },
            set: { id in
                if let id {
                    profiles.requestSwitch(to: id)
                }
            }
        )) {
            ForEach(profiles.profiles) { profile in
                Text(profile.name).tag(Optional(profile.id))
            }
        }
        .pickerStyle(.inline)
        .disabled(onAction == nil || blockReason != nil)
        if let blockReason {
            Text(blockReason)
            Button("Show Queue") { onShowQueue?() }
                .disabled(onShowQueue == nil)
        }
        Divider()
        Button("New Profile…") { onAction?(.create) }
            .disabled(onAction == nil)
        if let active = profiles.activeProfile {
            Button("Rename “\(active.name)”…") { onAction?(.rename(active)) }
                .disabled(onAction == nil)
            // Not for the default profile, which removal falls back to.
            Button("Remove “\(active.name)”…") { onAction?(.remove(active)) }
                .disabled(onAction == nil || !profiles.canRemoveActiveProfile)
        }
    }
}
