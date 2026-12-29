import Foundation
import TextMouthBase

/// Why an import refused or failed a file, as a listener hears it and as
/// the debug log records it. The parsers throw it (`noTextToRead`,
/// `unsupportedFormat`), so it lives with them (FR76).
package enum FileImportError: LocalizedError, LogDescribing {
    case unsupportedFormat(String)
    case hashingFailed
    case importFailed(String)
    /// The bookInfo.json an import wrote did not read back as the record it
    /// wrote, so the package cannot be trusted to describe its book.
    case recordNotReadBack
    /// AVFoundation could not open an audio file, which it reports in terms
    /// ("Operation Stopped") that do not tell a listener what is wrong. The
    /// file is described as playback describes such a file.
    case unplayableAudio(AudioPlaybackFailure)
    /// A ZIP archive could not be read. ZIPFoundation's own errors carry no
    /// description a listener could use ("ArchiveError error 13").
    case unreadableArchive
    /// The file at the path `file` in a ZIP archive could not be read whole,
    /// for `reason`, which completes "is damaged or incomplete: …"
    /// (`PackageDamage`).
    case damagedFile(file: String, reason: String)
    /// A ZIP archive holds a link to a file outside it, which ZIPFoundation
    /// refuses to extract.
    case archiveLinksOutside
    /// A ZIP archive holds a file whose path climbs out of the folder it is
    /// extracted into, which is never extracted (TODO I05).
    case archivePathOutside
    /// Two entries would be written to the same path during extraction.
    case archiveNameTaken(String)
    /// A plain text, Markdown, or HTML file holds no text a listener could
    /// hear (it is empty, or only white space or markup), so importing it
    /// would add a silent, empty book. An import refuses it
    /// (`FileImportService.readableContent(of:run:refusingBlankText:)`).
    case noTextToRead
    /// An .xml file whose root element no book reader claims (`XMLDocumentSniffer`).
    case unsupportedXML

    package var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            // A transcript is not a book, but it has a way in: say it. A
            // format that is refused on purpose says how to convert it
            // (FMT02, `RefusedFormatAdvice`).
            let hint: String
            if TimedTextFormat.cueFileFormat(forExtension: ext) != nil {
                hint = Self.transcriptAdvice(forExtension: ext)
            } else if let advice = RefusedFormatAdvice.advice(forExtension: ext) {
                hint = advice
            } else {
                // No advice: the refusal stands alone, with no full stop.
                // Translators: Import error; no advice follows. %@: file extension without dot.
                return InterfaceText.line("fileImportError.unsupportedFormat.alone", "Unsupported file format: .\(ext)")
            }
            // Translators: Import error; advice follows. %@: file extension without dot.
            let refusal = InterfaceText.line("fileImportError.unsupportedFormat.beforeAdvice", "Unsupported file format: .\(ext).")
            return SentenceWording.joined([refusal, hint])
        case .hashingFailed:
            // Translators: Import error (checksum failed).
            return InterfaceText.line("fileImportError.hashingFailed", "Failed to compute file hash.")
        case .importFailed(let msg):
            // Translators: Why an import failed. %@ is the reason, a sentence.
            return InterfaceText.line("fileImportError.importFailed", "Import failed: \(msg)")
        case .recordNotReadBack:
            // Translators: Import error; bookInfo.json is a file name.
            return InterfaceText.line("fileImportError.recordNotReadBack", "The bookInfo.json file did not read back as it was written.")
        case .unplayableAudio(let failure): return failure.message
        case .unreadableArchive:
            // Translators: ZIP archive import error.
            return InterfaceText.line("fileImportError.unreadableArchive", "The archive is damaged, incomplete, or not a ZIP archive.")
        case .damagedFile(let file, let reason): return PackageDamage.message(file: file, reason: reason, container: .archive)
        case .archiveLinksOutside:
            // Translators: Archive import error (external symbolic link).
            return InterfaceText.line("fileImportError.archiveLinksOutside", "The archive holds a link to a file outside it, which is never extracted.")
        case .archivePathOutside:
            // Translators: Archive import error (path outside target folder).
            return InterfaceText.line("fileImportError.archivePathOutside", "The archive holds a file whose path leads outside it, which is never extracted.")
        case .archiveNameTaken(let name): return ArchiveEntryWording.nameTaken(name)
        case .noTextToRead:
            // Translators: Text, Markdown, or HTML import error.
            return InterfaceText.line("fileImportError.noTextToRead", "This file has no text to read.")
        case .unsupportedXML:
            // Translators: XML import error. Keep all six format names as written.
            return InterfaceText.line("fileImportError.unsupportedXML", "TextMouth reads XML books in DTBook, FictionBook, Word 2003 XML, PEF, TTML and SSML formats only.")
        }
    }

    /// The advice after the refusal of a transcript file chosen as a book:
    /// a transcript has a way in, Attach Transcript…, which the Mac has in
    /// its Book menu and the iPhone in the reader's Book Actions (DR27).
    /// - Parameters:
    ///   - ext: The file's extension, without its dot, as the person chose it.
    ///   - isPhone: Whether the words are the iPhone's; a test passes either,
    ///     so both are pinned on the Mac.
    package static func transcriptAdvice(forExtension ext: String, isPhone: Bool = ThisDevice.isPhone) -> String {
        if isPhone {
            // Translators: iPhone transcript-as-book advice. %@: extension without dot. Match "Attach Transcript…" and "Book Actions".
            return InterfaceText.line("fileImportError.transcriptPhone", "A .\(ext) file is a transcript, not a book. To use it, import its audio, open the book, and choose Attach Transcript… in Book Actions.")
        }
        // Translators: Transcript-as-book advice. %@: extension without dot. Match "Attach Transcript…" and "Book" menu.
        return InterfaceText.line("fileImportError.unsupportedFormat.transcript", "A .\(ext) file is a transcript, not a book. To use it, import its audio, open the book, and choose Attach Transcript… from the Book menu.")
    }

    /// The error in English for the debug log, which stays English whatever
    /// language the interface speaks (FR34).
    package var logDescription: String {
        switch self {
        case .unsupportedFormat(let ext): return "Unsupported file format: .\(ext)" // l10n: no (debug log)
        case .hashingFailed: return "Failed to compute file hash." // l10n: no (debug log)
        case .importFailed(let msg): return "Import failed: \(msg)" // l10n: no (debug log)
        case .recordNotReadBack: return "The bookInfo.json file did not read back as it was written." // l10n: no (debug log)
        case .unplayableAudio(let failure): return failure.logMessage
        case .unreadableArchive: return "The archive is damaged, incomplete, or not a ZIP archive." // l10n: no (debug log)
        case .damagedFile(let file, let reason): return PackageDamage.logMessage(file: file, reason: reason, container: .archive)
        case .archiveLinksOutside: return "The archive holds a link to a file outside it, which is never extracted." // l10n: no (debug log)
        case .archivePathOutside: return "The archive holds a file whose path leads outside it, which is never extracted." // l10n: no (debug log)
        case .archiveNameTaken: return "Duplicate destination in archive." // l10n: no (debug log)
        case .noTextToRead: return "This file has no text to read." // l10n: no (debug log)
        case .unsupportedXML: return "This XML file has no recognized book root." // l10n: no (debug log)
        }
    }
}
