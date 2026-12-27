import Foundation
import TextMouthBase

/// Why the iPhone can't import a file, thrown on iOS where the Mac would
/// start a helper program the phone doesn't have: textutil for a Word
/// document older than Word 6 or with conflicting version numbers, and Apple's audio converter for sound in a codec
/// TextMouth's FFmpeg does not decode; and why it can't read a braille book
/// that needs one of a Mac's own braille tables, which only that Mac has.
/// (Braille, refused here until November 16, 2026, is translated in the app
/// itself since DR34, with the tables TextMouth bundles; the formats only
/// FFmpeg reads, refused here until November 17, are converted in the app
/// itself since FMT54, with the FFmpeg TextMouth links; True Audio, WavPack,
/// and Monkey's Audio, refused here until November 18, are decoded in the
/// app by TextMouth's own readers, as on the Mac; and the audio the Mac
/// hands to Apple's converter, Ogg, AC-3, AMR, MP2, CAF, and the rest,
/// refused here until December 12, is converted by that FFmpeg too, FMT55.)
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
package enum PhoneImportRefusal: LogDescribing, Equatable, Sendable {
    /// A file of a format the Mac hands to Apple's converter (CAF, AIFF-C,
    /// 3GPP, and the rest of `FFmpegContainer.isAppleConverted`), named
    /// `fileName`, whose sound is in a codec TextMouth's FFmpeg does not
    /// decode (FMT55): CAF's "apac" and "dvi8" are two. Apple's converter
    /// decodes them, in its own process on a Mac, and the phone runs Apple's
    /// rarer decoders in no process of its own, so the Mac makes the book.
    case undecodedSound(fileName: String)
    /// A compound-file Word document older than Word 6, which TextMouth's own
    /// Word reader leaves to textutil.
    case wordOlderThanSix
    /// A Word 6 identifier with a Word 97 or later version number (B87).
    case conflictingWordVersions
    /// A braille book that needs one of a Mac's own braille tables (a
    /// stored "mac:" value), named by its file name `table`: a book a Mac
    /// read, sent in a TextMouth package or a shared library, or the import
    /// table of a config.json made on a Mac. The iPhone has none of them,
    /// so the Mac's sentences, which speak of "this Mac's" table, would be
    /// wrong here (the review of November 16, finding 5).
    case macBrailleTable(String)
    /// A book's index file (an EPUB's package document or container, a Word
    /// or OpenDocument file's manifest, an eBraille book's index.html,
    /// a BARD index or a DAISY 2.02 book's navigation file),
    /// chosen with Open Book…: it stands for the book kept unpacked in its
    /// folder, and the phone is given the file chosen and nothing beside it,
    /// so the book's folder is chosen with Import Folder… instead (FR79).
    case indexFile
    /// A picked playlist or CUE sheet needs files missing from this selection.
    case missingTracks(count: Int, first: String)

    /// The refusal in English for the debug log (FR34).
    package var logDescription: String {
        switch self {
        case .undecodedSound: return "Its sound is in a codec TextMouth on iPhone does not decode." // l10n: no (debug log)
        case .wordOlderThanSix: return "It is a Word document older than Word 6, which TextMouth on iPhone does not read." // l10n: no (debug log)
        case .conflictingWordVersions: return "The file lists two different versions of Word." // l10n: no (debug log)
        case let .macBrailleTable(table): return "It needs a Mac's braille table “\(table)”, which the iPhone does not have." // l10n: no (debug log)
        case let .missingTracks(count, _): return "Missing audio files: \(count)." // l10n: no (debug log)
        case .indexFile: return "It is the index file of a book kept unpacked, not the book's folder." // l10n: no (debug log)
        }
    }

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
