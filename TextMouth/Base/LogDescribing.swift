import Foundation

/// An error that words itself in English for the debug log, whatever language
/// the interface speaks (FR34): the log never holds localized text, so a log
/// line writes `logDescription` where the screen shows `errorDescription`.
package protocol LogDescribing: Error {
    /// The error in English, never quoting the book's text or naming a path.
    var logDescription: String { get }
}
