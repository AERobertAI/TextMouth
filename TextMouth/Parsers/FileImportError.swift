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
    /// An .xml file whose root element is not a DTBook's, Word 2003 XML's, or
    /// a PEF's: XML is a container for countless things, and TextMouth reads
    /// only those three kinds (`XMLDocumentSniffer`, FMT04, FMT13, and FMT20).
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
                // Translators: Why a file was refused at import: TextMouth does not read its format. %@ is the file's extension without its dot. No advice follows.
                return InterfaceText.line("fileImportError.unsupportedFormat.alone", "Unsupported file format: .\(ext)")
            }
            // Translators: Why a file was refused at import: TextMouth does not read its format. %@ is the file's extension without its dot. Advice on what to do follows.
            let refusal = InterfaceText.line("fileImportError.unsupportedFormat.beforeAdvice", "Unsupported file format: .\(ext).")
            return SentenceWording.joined([refusal, hint])
        case .hashingFailed:
            // Translators: Why an import failed: the file's checksum could not be computed.
            return InterfaceText.line("fileImportError.hashingFailed", "Failed to compute file hash.")
        case .importFailed(let msg):
            // Translators: Why an import failed. %@ is the reason, a sentence.
            return InterfaceText.line("fileImportError.importFailed", "Import failed: \(msg)")
        case .recordNotReadBack:
            // Translators: Why an import failed: the book's record file, bookInfo.json, was written but did not read back as written.
            return InterfaceText.line("fileImportError.recordNotReadBack", "The bookInfo.json file did not read back as it was written.")
        case .unplayableAudio(let failure): return failure.message
        case .unreadableArchive:
            // Translators: Why an archive was refused at import: it could not be read as a ZIP archive.
            return InterfaceText.line("fileImportError.unreadableArchive", "The archive is damaged, incomplete, or not a ZIP archive.")
        case .damagedFile(let file, let reason): return PackageDamage.message(file: file, reason: reason, container: .archive)
        case .archiveLinksOutside:
            // Translators: Why an archive was refused at import: it holds a symbolic link to a file outside it.
            return InterfaceText.line("fileImportError.archiveLinksOutside", "The archive holds a link to a file outside it, which is never extracted.")
        case .archivePathOutside:
            // Translators: Why an archive was refused at import: it holds a file whose path climbs out of the folder it is extracted into.
            return InterfaceText.line("fileImportError.archivePathOutside", "The archive holds a file whose path leads outside it, which is never extracted.")
        case .archiveNameTaken(let name): return ArchiveEntryWording.nameTaken(name)
        case .noTextToRead:
            // Translators: Why a text, Markdown, or HTML file was refused at import: it is empty or holds only white space or markup.
            return InterfaceText.line("fileImportError.noTextToRead", "This file has no text to read.")
        case .unsupportedXML:
            // Translators: Why an XML file was refused at import: its root element is not one of the three kinds TextMouth reads. DTBook, Word 2003 XML, and PEF are format names.
            return InterfaceText.line("fileImportError.unsupportedXML", "This XML file is not a DTBook book, a Word 2003 XML document, or a PEF braille file, the only XML TextMouth reads.")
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
            // Translators: Advice on the iPhone after the refusal of a transcript file chosen as a book. %@ is the file's extension without its dot. "Attach Transcript…" is a command in Book Actions, a button of the iPhone's reader: keep both names the same as the command's and the button's.
            return InterfaceText.line("fileImportError.transcriptPhone", "A .\(ext) file is a transcript, not a book. To use it, import its audio, open the book, and choose Attach Transcript… in Book Actions.")
        }
        // Translators: Advice after the refusal of a transcript file chosen as a book. %@ is the file's extension without its dot. "Attach Transcript…" is a command of the Book menu: keep its name the same as that command's and the menu's.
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
        case .unsupportedXML: return "This XML file is not a DTBook book, a Word 2003 XML document, or a PEF braille file." // l10n: no (debug log)
        }
    }
}
