import Foundation

/// How a seed is stored and shown: any negative seed means "a new one each run".
nonisolated enum SeedValue {
    static let random = -1
    static let rollRange = 0 ..< 1_000_000_000

    /// What the field shows: nothing for Random, so its placeholder reads "Random".
    static func shown(_ seed: Int) -> Int? {
        seed < 0 ? nil : seed
    }

    /// What a typed value stores: nil or negative is Random.
    static func stored(_ typed: Int?) -> Int {
        guard let typed, typed >= 0 else { return random }
        return typed
    }

    /// Any negative seed means Random.
    static func isRandom(_ seed: Int) -> Bool {
        seed < 0
    }

    static func rolled() -> Int {
        Int.random(in: rollRange)
    }
}
