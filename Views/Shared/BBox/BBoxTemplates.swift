import Foundation

/// A named composition layout: a set of pre-placed object boxes the user relabels.
/// Coordinates are 0–1000 `[y_min, x_min, y_max, x_max]`, so a template renders
/// correctly at any output aspect ratio (the canvas is aspect-fitted).
///
/// These are deliberately *generic* — the overlapping-pair and foreground+background
/// layouts demonstrate depth/scale without encoding interaction semantics. They are
/// the bridge for judging whether curated multi-subject presets are still needed.
struct BBoxTemplate: Identifiable {
    /// One pre-placed box. The canvas turns it into an element through its
    /// `makeFromTemplate` closure.
    struct Box {
        let bbox: [Int]
        let desc: String
    }

    static let library: [Self] = [
        Self(
            name: "Single subject",
            systemImage: "person.fill",
            boxes: [box([120, 300, 940, 700], "subject")]
        ),
        Self(
            name: "Portrait (rule of thirds)",
            systemImage: "person.crop.rectangle",
            boxes: [box([120, 100, 940, 540], "subject")]
        ),
        Self(
            name: "Two subjects (side by side)",
            systemImage: "person.2.fill",
            boxes: [
                box([200, 80, 880, 480], "left subject"),
                box([200, 520, 880, 920], "right subject"),
            ]
        ),
        // Back subject first (drawn behind / earlier in JSON), front second (on top).
        Self(
            name: "Overlapping pair (front / back)",
            systemImage: "rectangle.on.rectangle",
            boxes: [
                box([140, 120, 900, 640], "subject behind"),
                box([240, 400, 960, 880], "subject in front"),
            ]
        ),
        // Background element first (behind), foreground subject second (on top).
        Self(
            name: "Foreground + background",
            systemImage: "square.on.square",
            boxes: [
                box([80, 60, 720, 940], "background element"),
                box([380, 300, 960, 720], "foreground subject"),
            ]
        ),
        Self(
            name: "Three subjects",
            systemImage: "person.3.fill",
            boxes: [
                box([240, 40, 800, 330], "left subject"),
                box([180, 360, 860, 640], "center subject"),
                box([240, 670, 800, 960], "right subject"),
            ]
        ),
    ]

    private static func box(_ bbox: [Int], _ desc: String) -> Box {
        Box(bbox: bbox, desc: desc)
    }

    let id = UUID()
    let name: String
    let systemImage: String
    let boxes: [Box]
}
