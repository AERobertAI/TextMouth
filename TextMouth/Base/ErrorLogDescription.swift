import Foundation

extension Error {
    /// Only the domain and code. A system error's description and user
    /// info can include a book's name, path or contents.
    package nonisolated var logSummary: String {
        let error = self as NSError
        return "\(error.domain) \(error.code)" // l10n: no (debug log)
    }
}

/// How any error is worded in English for the debug log, and whether it says
/// the disk is full. A failed import step (`ImportFailure.logReason`) and the
/// damage a parser works around (`PackageDamage.log(_:tag:)`) both word their
/// errors so, so it lives below both (FR76); `ImportFailure.isOutOfSpace(_:)`
/// keeps its name for the app's callers.
package enum ErrorLogDescription {
    /// Whether `error`, or an error it wraps under `NSUnderlyingErrorKey` at
    /// any depth, says the volume is full: Cocoa's
    /// `NSFileWriteOutOfSpaceError` or POSIX `ENOSPC`.
    package static func isOutOfSpace(_ error: any Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileWriteOutOfSpaceError { return true }
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(ENOSPC) { return true }
        if let inner = nsError.userInfo[NSUnderlyingErrorKey] as? any Error { return isOutOfSpace(inner) }
        return false
    }

    /// How a failed step's error is worded in English for the debug log: the
    /// plain sentence for a full disk, an error that words itself for the log
    /// (`LogDescribing`) by its `logDescription`, anything else by its own
    /// description.
    package static func logDescription(of error: any Error) -> String {
        englishDescription(of: error) ?? error.localizedDescription
    }

    /// The English words TextMouth knows. A caller that must keep system
    /// messages out of the log can use the domain and code for the rest.
    package static func englishDescription(of error: any Error) -> String? {
        if isOutOfSpace(error) { return "There isn’t enough free space on the disk." } // l10n: no (debug log)
        return (error as? any LogDescribing)?.logDescription
    }
}
