import Foundation

// How the audio editor's log lines name an error, defined once for both apps.
// The launcher's steps are shared (AudioEditorOpening.swift), and each app adds
// its own way in; the shared models (AudioEditorModel+Saving, AudioEditSession)
// call this on either.
extension AudioEditorLauncher {
    /// An error as the debug log names it: an edit error by its case alone,
    /// any other by its domain and code, never by words that could hold a
    /// file's name or path.
    static func describe(_ error: Error) -> String {
        if let edit = error as? AudioEditError {
            return edit.caseName
        }
        let failure = error as NSError
        return "\(failure.domain) \(failure.code)"
    }
}
