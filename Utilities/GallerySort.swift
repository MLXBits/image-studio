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
    /// `items` in `order`. Rating and name ties go newest first, and equal times
    /// (a batch's images) by path, so the order is total and the grid doesn't
    /// reshuffle between updates.
    static func sorted(_ items: [GalleryItem], by order: GallerySort) -> [GalleryItem] {
        items.sorted { lhs, rhs in
            switch order {
            case .newest: break
            case .oldest:
                if lhs.modifiedAt != rhs.modifiedAt {
                    return lhs.modifiedAt < rhs.modifiedAt
                }
            case .rating:
                if lhs.rating != rhs.rating {
                    return lhs.rating > rhs.rating
                }
            case .name:
                let names = (lhs.path as NSString).lastPathComponent
                    .localizedStandardCompare((rhs.path as NSString).lastPathComponent)
                if names != .orderedSame {
                    return names == .orderedAscending
                }
            }
            return lhs.modifiedAt != rhs.modifiedAt ? lhs.modifiedAt > rhs.modifiedAt : lhs.path < rhs.path
        }
    }
}
