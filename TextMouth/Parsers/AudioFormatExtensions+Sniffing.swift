import Foundation
import TextMouthArchives

// MARK: - The Readers' Guard

/// The guard every reader asks before Apple's decoder sees a file: the
/// extensions' answer, from the archives' library below, with the parsers'
/// own look at what the file holds (`XiphAudio`), which the archives cannot
/// name.
extension AudioFormatExtensions {
    /// Whether no reader may decode the file at `url`: the import converts
    /// it by its extension, and it is not a file of TextMouth's own making
    /// (`ownWorking`); or it holds Ogg, Opus, or Vorbis, whatever its
    /// extension (`XiphAudio`), so a book added before the import looked
    /// inside its files never reaches one of Apple's decoders (B88). This is
    /// the question every reader guard asks before Apple's decoder sees a
    /// file, some on the main thread: a name the extension settles costs
    /// nothing, and any other file a few small reads, once until it changes.
    package static func isNeverDecodedInApp(_ url: URL) -> Bool {
        if isConvertedAtImport(url), !ownWorking.contains(url.pathExtension.lowercased()) { return true }
        return XiphAudio.isIn(url)
    }
}
