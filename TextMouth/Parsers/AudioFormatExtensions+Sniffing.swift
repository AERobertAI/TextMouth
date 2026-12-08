import Foundation
import TextMouthArchives

// MARK: - The Readers' Guard

/// The guard every reader asks before Apple's decoder sees a file: the
/// extensions' answer, from the archives' library below, with the parsers'
/// own look at the file's first bytes (`AudioContentSniffer`), which the
/// archives cannot name.
extension AudioFormatExtensions {
    /// Whether no reader may decode the file at `url`: the import converts
    /// it by its extension, and it is not a file of TextMouth's own making
    /// (`ownWorking`); or it starts with "OggS", whatever its
    /// extension, so an old book's misnamed Ogg file is never opened in the
    /// app. This is the question every reader guard asks before Apple's
    /// decoder sees a file, some on the main thread: it costs one open and
    /// four bytes, of a regular file that is not only in the cloud
    /// (`AudioContentSniffer.isOgg(at:)`), and is not reached for a name the
    /// extension settles.
    package static func isNeverDecodedInApp(_ url: URL) -> Bool {
        if isConvertedAtImport(url), !ownWorking.contains(url.pathExtension.lowercased()) { return true }
        return AudioContentSniffer.isOgg(at: url) // lint-ok: this is the guard itself, adding the Ogg content check to the extension's
    }
}
