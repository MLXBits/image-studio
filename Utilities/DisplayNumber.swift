import Foundation

/// A number for a person to read, on screen or in copied metadata, in the locale's
/// format: "3,50" in German. CLI arguments and sidecars keep POSIX
/// `String(format:)`, so a decimal comma never reaches mflux (AGENTS.md › Type).
nonisolated enum DisplayNumber {
    static func text(_ value: Double, fractionDigits: Int, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(fractionDigits)).grouping(.never).locale(locale))
    }
}
