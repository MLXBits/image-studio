import Foundation

/// How the active style templates become a job's prompts, for every family with a
/// prompt field. The templates are one pool for all of them; a family only says
/// whether it sends a negative prompt.
enum PromptStyling {
    /// `prompt` and `negative` with `templates` chained on, in selection order,
    /// before wildcard resolution so template text can carry {a|b} groups too.
    static func apply(
        _ templates: [PromptTemplate],
        prompt: String,
        negative: String,
        sendsNegativePrompt: Bool
    ) -> (positive: String, negative: String) {
        var positive = prompt
        var negative = negative
        for template in templates {
            let applied = template.apply(
                to: positive, negativePrompt: negative, supportsNegativePrompt: sendsNegativePrompt
            )
            positive = applied.positive
            negative = applied.negative
        }
        return (positive, negative)
    }

    /// The text the templates add after `prompt`, for the field's grey ghost.
    /// "" when none is active, or when the result is not `prompt` plus a suffix
    /// (a template that wraps text around `{prompt}`).
    static func positiveGhost(_ templates: [PromptTemplate], prompt: String) -> String {
        guard !templates.isEmpty else { return "" }
        let resolved = apply(templates, prompt: prompt, negative: "", sendsNegativePrompt: false).positive
        guard resolved.hasPrefix(prompt) else { return "" }
        return String(resolved.dropFirst(prompt.count))
    }

    /// The same for the negative field; "" when the family sends none.
    static func negativeGhost(_ templates: [PromptTemplate], negative: String, sendsNegativePrompt: Bool) -> String {
        guard !templates.isEmpty, sendsNegativePrompt else { return "" }
        let resolved = apply(templates, prompt: "", negative: negative, sendsNegativePrompt: true).negative
        guard resolved.hasPrefix(negative) else { return "" }
        return String(resolved.dropFirst(negative.count))
    }
}
