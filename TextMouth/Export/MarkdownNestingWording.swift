import Foundation
import TextMouthBase

/// The words that say a text of Markdown nests too deeply, for every sentence
/// that says it (the export's refusal, `BookExportWording.nestedTooDeeply`, and
/// Edit Text's, `BookTextEditWording`): one phrase, so that the two cannot
/// drift apart.
package enum MarkdownNestingWording {
    /// The verb phrase of every such sentence: "nests quotes, lists, or
    /// emphasis more than 128 levels deep". `limit` is the deepest nesting
    /// read (`MarkupGuard.Limits.deepestNesting`).
    package static func nestsTooDeeply(limit: Int) -> String {
        // Translators: Verb phrase inside Markdown deep-nesting error; subject precedes, clause follows. %lld: level limit.
        InterfaceText.line("markdownNesting.nestsTooDeeply", "nests quotes, lists, or emphasis more than \(number: limit) levels deep")
    }
}
