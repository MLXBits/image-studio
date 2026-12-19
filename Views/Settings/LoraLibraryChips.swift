import SwiftUI

// Small pieces shared by the LoRA library and stack editors.

/// Splits a comma-separated tag field into trimmed, non-empty tags.
func parseTags(_ raw: String) -> [String] {
    raw.split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
}

struct RatingChip: View {
    let rating: LoraRating
    var body: some View {
        if rating != .unrated {
            // The word says the rating; no hue (HIG-W8-25).
            NeutralChip(verbatim: rating.label)
        }
    }
}

struct TagChips: View {
    let tags: [String]
    var body: some View {
        ForEach(tags, id: \.self) { tag in
            NeutralChip(verbatim: tag)
        }
    }
}
