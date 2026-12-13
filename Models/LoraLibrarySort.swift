import Foundation

/// The Settings LoRA library's order (HIG-W6-23: let people sort).
nonisolated enum LoraLibrarySort: String, CaseIterable, Identifiable {
    /// The order entries were added in: the library's own.
    case added
    case name
    /// By content rating (not stars): SFW, then NSFW, then unrated.
    case rating

    var id: String {
        rawValue
    }

    var label: LocalizedStringResource {
        switch self {
        case .added: "Date Added"
        case .name: "Name"
        case .rating: "Content Rating"
        }
    }
}

/// Main actor: `LibraryLora`'s members are.
extension LoraLibrarySort {
    /// `entries` in `order`. Stable: ties keep the order they were added in.
    static func sorted(_ entries: [LibraryLora], by order: LoraLibrarySort) -> [LibraryLora] {
        let indexed = Array(entries.enumerated())
        let sorted: [(offset: Int, element: LibraryLora)] = switch order {
        case .added:
            indexed
        case .name:
            indexed.sorted { lhs, rhs in
                let order = lhs.element.displayName.localizedStandardCompare(rhs.element.displayName)
                return order != .orderedSame ? order == .orderedAscending : lhs.offset < rhs.offset
            }
        case .rating:
            indexed.sorted { lhs, rhs in
                let (left, right) = (rank(lhs.element.rating), rank(rhs.element.rating))
                return left != right ? left < right : lhs.offset < rhs.offset
            }
        }
        return sorted.map(\.element)
    }

    private static func rank(_ rating: LoraRating) -> Int {
        switch rating {
        case .sfw: 0
        case .nsfw: 1
        case .unrated: 2
        }
    }
}
