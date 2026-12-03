import Foundation

/// Why a scenario roll failed: a plain sentence, with the raw output as ``detail``.
enum ScenarioGeneratorError: DetailedError {
    case promptFileNotFound
    case subprocessFailed(Int32, String)
    case emptyReply(String)
    case driverExited

    var errorDescription: String? {
        switch self {
        case .promptFileNotFound:
            String(
                localized: "The Scenario Generator's instructions are missing from the app. Reinstall the app.",
                comment: "Scenario generation failed"
            )
        case .subprocessFailed:
            String(
                localized: "The language model stopped with an error. Try again; if it keeps failing, the details say why.",
                comment: "Scenario or caption generation failed"
            )
        case .emptyReply:
            String(
                localized: "The language model wrote no prompt. Try again, or reword the outline.",
                comment: "Scenario generation failed"
            )
        case .driverExited:
            String(
                localized: "The language model stopped unexpectedly. Try again to restart it.",
                comment: "Scenario generation failed"
            )
        }
    }

    var detail: String? {
        switch self {
        case .promptFileNotFound:
            "scenario_prompt.md not found in the app bundle"
        case let .subprocessFailed(code, output):
            // The tail, not the head — Python tracebacks put the actual
            // exception on the last lines.
            "mlx_lm.generate exited with status \(code):\n…\(output.suffix(600))"
        case let .emptyReply(raw):
            raw.prefix(2000).description
        case .driverExited:
            nil
        }
    }
}
