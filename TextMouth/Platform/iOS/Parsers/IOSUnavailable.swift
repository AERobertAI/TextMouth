import Foundation
import TextMouthBase

/// What an iOS stand-in throws for work the iPhone app cannot do yet (phase 0
/// of the iOS port): starting a helper program, opening a file in another
/// app, or anything else only the Mac's version of a type does. The Mac never
/// compiles this file. Each kind of work has a case of its own, whose words
/// are a whole, localized sentence, since a person may hear them as an error.
package enum IOSUnavailable: LocalizedError, LogDescribing, Equatable {
    /// An FFmpeg-free conversion the iPhone has no helper program for.
    case convertingThisKindOfFile
    /// Showing the logs in Finder, which the iPhone has not.
    case showingLogsInFinder

    /// The sentence a person hears: "Converting this kind of file is not
    /// available on iPhone yet."
    package var errorDescription: String? {
        switch self {
        case .convertingThisKindOfFile:
            // Translators: iPhone error for audio conversion needing the Mac helper.
            return InterfaceText.line("iosUnavailable.convertingThisKindOfFile", "Converting this kind of file isn't available on iPhone yet.")
        case .showingLogsInFinder:
            // Translators: iPhone Settings message when asked to show logs in Finder.
            return InterfaceText.line("iosUnavailable.showingLogsInFinder", "Showing the logs in Finder isn't available on iPhone yet.")
        }
    }

    /// The error in English for the debug log, which never holds the interface language.
    package var logDescription: String {
        let name: String
        switch self {
        case .convertingThisKindOfFile: name = "Converting this kind of file" // l10n: no (the debug log's English)
        case .showingLogsInFinder: name = "Showing the logs in Finder" // l10n: no (the debug log's English)
        }
        return "\(name) is not available on iPhone yet." // l10n: no (the debug log's English)
    }
}
