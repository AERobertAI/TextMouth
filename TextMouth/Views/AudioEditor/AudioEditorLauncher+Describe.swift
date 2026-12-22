import Foundation

// How the audio editor's log lines name an error, defined once for both apps.
// The launcher's steps are shared (AudioEditorOpening.swift), and each app adds
// its own way in; the shared models (AudioEditorModel+Saving, AudioEditSession)
// call this on either.
extension AudioEditorLauncher {
    /// An error as the debug log names it: an edit error by its case alone,
    /// any other by its domain and code, never by words that could hold a
    /// file's name or path. An edit that doesn't fit gives its reason too,
    /// which holds times alone, and which the listener isn't told.
    static func describe(_ error: Error) -> String {
        if let edit = error as? AudioEditError {
            if case .editDoesNotFit(let reason) = edit {
                return "\(edit.caseName): \(reason)"
            }
            return edit.caseName
        }
        let failure = error as NSError
        return "\(failure.domain) \(failure.code)"
    }
}
