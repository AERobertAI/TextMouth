import Foundation

// MARK: - Limits

/// The most a reader takes into memory from one entry of a book's archive
/// (TODO I05). The EPUB, DOCX, and DAISY readers read every file they need
/// wholly into memory, so without a limit one deliberately huge entry,
/// whether it declares its size honestly or not, would be read in full.
///
/// - `audio`, 256 MB: only a password-protected archive's track is held in
///   memory, when the archive is made plain (`ZipDecryptor`). 256 MB holds
///   about nine hours at 64 kbps, and is still safe to hold on a Mac with
///   8 GB. An import copies a track a megabyte at a time, so that one may be
///   as large as its budget admits (`ArchiveBudget`, B190).
/// - `text`, 64 MB: every other entry (XHTML, XML, SMIL, OPF, NCX). The
///   largest real ones, a whole Bible in one XHTML file (about 5 MB), a long
///   DTBook (about 20 MB), or a 1,000-page Word document's text part (about
///   15 MB), fit three times over.
package struct ArchiveEntryLimits: Equatable, Sendable {
    /// The most bytes one audio entry may hold.
    package var audio: Int64
    /// The most bytes any other entry may hold.
    package var text: Int64

    /// The documented limits every reader uses.
    package static let standard = ArchiveEntryLimits(audio: 256_000_000, text: 64_000_000)

    /// The limits readers use: `standard`, unless a test binds smaller ones
    /// with `ArchiveEntryLimits.$current.withValue(_:operation:)`, which
    /// changes only the reading that operation does on its own thread.
    @TaskLocal package static var current = ArchiveEntryLimits.standard

    /// The extensions of the audio files a book's archive can hold: those
    /// TextMouth plays as audio books (`BookFormat.audio`'s, kept here in
    /// `AudioFormatExtensions.bookAudio`), Ogg among them, which DAISY books
    /// also use.
    package static let audioExtensions: Set<String> = Set(AudioFormatExtensions.bookAudio)

    /// Whether the entry at `path` inside an archive is an audio file,
    /// judged by its extension, without regard to case.
    package static func isAudio(_ path: String) -> Bool {
        audioExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// The limit for the entry at `path`: `audio` for an audio file, and
    /// `text` for anything else.
    package func limit(forEntryAt path: String) -> Int64 {
        Self.isAudio(path) ? audio : text
    }
}
