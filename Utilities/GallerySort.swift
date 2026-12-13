import Foundation

/// The gallery's order inside each folder (HIG-W6-19: let people sort).
nonisolated enum GallerySort: String, CaseIterable, Identifiable, Sendable {
    case newest
    case oldest
    case rating
    case name

    var id: String {
        rawValue
    }

    var label: LocalizedStringResource {
        switch self {
        case .newest: "Newest First"
        case .oldest: "Oldest First"
        case .rating: "Highest Rated"
        case .name: "Name"
        }
    }
}

nonisolated extension GallerySearch {
    /// `items` in `order`. Rating and name ties go newest first, so the order is
    /// total and the grid doesn't reshuffle between updates.
    static func sorted(_ items: [GalleryItem], by order: GallerySort) -> [GalleryItem] {
        switch order {
        case .newest:
            items.sorted { $0.modifiedAt > $1.modifiedAt }
        case .oldest:
            items.sorted { $0.modifiedAt < $1.modifiedAt }
        case .rating:
            items.sorted { $0.rating != $1.rating ? $0.rating > $1.rating : $0.modifiedAt > $1.modifiedAt }
        case .name:
            items.sorted { lhs, rhs in
                let order = (lhs.path as NSString).lastPathComponent
                    .localizedStandardCompare((rhs.path as NSString).lastPathComponent)
                return order != .orderedSame ? order == .orderedAscending : lhs.modifiedAt > rhs.modifiedAt
            }
        }
    }
}
