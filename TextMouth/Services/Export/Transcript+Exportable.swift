import Foundation
import TextMouthExport
import TextMouthParsers

// MARK: - A Transcript Export Can Write

/// The transcript Export reads from a book's transcript.json: the app's,
/// beside the export's writers rather than with them, since only the app
/// knows `TranscriptStore`.
extension Transcript {
    /// The transcript `bytes` hold, read from a book's transcript.json for
    /// Export to write as captions (FMT23): decoded as `TranscriptStore`
    /// decodes it, and used only when it passes validation
    /// (`validationFailure()`), as the store uses only one that does.
    /// - Throws: `TranscriptExportError.unusable` for bytes that hold no
    ///   transcript, or one that fails validation.
    static func exportable(from bytes: Data) throws -> Transcript {
        guard let transcript = try? TranscriptStore.decoded(bytes), transcript.validationFailure() == nil else {
            throw TranscriptExportError.unusable
        }
        return transcript
    }
}
