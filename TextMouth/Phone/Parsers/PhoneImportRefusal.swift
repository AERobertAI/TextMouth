import Foundation

/// Why the iPhone can't import a file yet, thrown on iOS where the Mac would
/// start a helper program the phone doesn't have: Apple's audio converter,
/// and textutil for a Word 6 or Word 95 document; and why it can't read a
/// braille book that needs one of a Mac's own braille tables, which only
/// that Mac has. (Braille, refused here until November 16, 2026, is
/// translated in the app itself since DR34, with the tables TextMouth
/// bundles; the formats only FFmpeg reads, refused here until November 17,
/// are converted in the app itself since FMT54, with the FFmpeg TextMouth
/// links; and True Audio, WavPack, and Monkey's Audio, refused here until
/// November 18, are decoded in the app by TextMouth's own readers, as on
/// the Mac.)
///
/// The shared import wraps it in an `ImportFailure`, as every failure is,
/// and on iOS that failure's sentence is this refusal's, naming the file and
/// the next step (`sentence(naming:)`), in place of "Could not import …".
/// The Mac never throws one: every throw is behind `#if os(iOS)`.
///
/// The parsers hold this file (FR76), which their readers' iPhone branches
/// throw from: the refusal, its cases, and the braille refusal. Its
/// sentences (`LocalizedError`) and the audio refusal ask the app's wording
/// and converters, so they are the app's (`PhoneImportRefusal+App.swift`).
package enum PhoneImportRefusal: Error, Equatable, Sendable {
    /// Audio the import converts with Apple's converter on the Mac (Ogg,
    /// Opus, AC-3, AMR, MP2, CAF, and the rest of
    /// `ImportAudioConverter.convertedExtensions` but the formats only FFmpeg
    /// reads and those of TextMouth's own readers), named as `kind`.
    case convertedAudio(kind: String)
    /// A Word 6 or Word 95 document, which TextMouth's own Word reader
    /// leaves to textutil.
    case wordSixOrNinetyFive
    /// A braille book that needs one of a Mac's own braille tables (a
    /// stored "mac:" value), named by its file name `table`: a book a Mac
    /// read, sent in a TextMouth package or a shared library, or the import
    /// table of a config.json made on a Mac. The iPhone has none of them,
    /// so the Mac's sentences, which speak of "this Mac's" table, would be
    /// wrong here (the review of November 16, finding 5).
    case macBrailleTable(String)
    /// A book's index file (an EPUB's package document or container, a Word
    /// or OpenDocument file's manifest, an eBraille book's `index.html`),
    /// chosen with Open Book…: it stands for the book kept unpacked in its
    /// folder, and the phone is given the file chosen and nothing beside it,
    /// so the book's folder is chosen with Import Folder… instead (FR79).
    case indexFile

    // MARK: - Braille

    /// Throws `.macBrailleTable` when `table`, a stored value
    /// (`BrailleTableSource`), names one of a Mac's own tables that the phone's
    /// pack has no table of the same file name for; nothing for a table
    /// TextMouth bundles, and nothing for a Mac's table whose file name the pack
    /// has, which the phone reads with its own (FR40,
    /// `BrailleTableCatalog.bundledID(forStored:)`).
    package static func refuseMacBrailleTable(_ table: String) throws {
        let (source, fileName) = BrailleTableSource.parse(table)
        guard source == .mac, BrailleTableCatalog.bundledID(forStored: table) == nil else { return }
        throw PhoneImportRefusal.macBrailleTable(fileName)
    }
}
