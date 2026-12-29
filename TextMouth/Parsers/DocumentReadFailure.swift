import Foundation
import TextMouthBase

// MARK: - The Formats

/// The formats of the documents TextMouth's own readers turn into HTML for
/// the document reader (`OwnDocumentReaders`): the rich text family and the
/// word processors' documents (FMT13).
package enum ReaderDocumentFormat: String, CaseIterable, Sendable {
    /// Rich Text Format.
    case rtf
    /// Rich text with attachments: a folder, not a file.
    case rtfd
    /// Word 97-2003: a .doc, and a .dot, which is read as a .doc.
    case doc
    /// OpenDocument text: an .odt, and an .ott, which is read as an .odt.
    case odt
    /// Word 2003 XML, whatever its file name.
    case wordml

    /// The kind of document in English with its article, for the debug log
    /// (FR34): "a rich text document", "an OpenDocument text document".
    package var logName: String {
        switch self {
        case .rtf: return "a rich text document" // l10n: no (debug log)
        case .rtfd: return "a rich text document with attachments" // l10n: no (debug log)
        case .doc: return "a Word 97-2003 document" // l10n: no (debug log)
        case .odt: return "an OpenDocument text document" // l10n: no (debug log)
        case .wordml: return "a Word 2003 XML document" // l10n: no (debug log)
        }
    }

    /// The refusal of a file that could not be read as this kind of document:
    /// "This file could not be read as a rich text document.", a whole
    /// sentence for each kind, so each language puts the kind's name and its
    /// article where it needs them.
    package var unreadableSentence: String {
        switch self {
        case .rtf:
            // Translators: Import refusal for RTF file; "may be damaged" sentence follows.
            return InterfaceText.line("textutilInputFormat.unreadableSentence.rtf", "This file could not be read as a rich text document.")
        case .rtfd:
            // Translators: Import refusal for RTFD file; "may be damaged" sentence follows.
            return InterfaceText.line("textutilInputFormat.unreadableSentence.rtfd", "This file could not be read as a rich text document with attachments.")
        case .doc:
            // Translators: Import refusal for .doc file; "may be damaged" sentence follows.
            return InterfaceText.line("textutilInputFormat.unreadableSentence.doc", "This file could not be read as a Word 97-2003 document.")
        case .odt:
            // Translators: Import refusal for .odt file; "may be damaged" sentence follows.
            return InterfaceText.line("textutilInputFormat.unreadableSentence.odt", "This file could not be read as an OpenDocument text document.")
        case .wordml:
            // Translators: Import refusal for Word 2003 XML; "may be damaged" sentence follows.
            return InterfaceText.line("textutilInputFormat.unreadableSentence.wordml", "This file could not be read as a Word 2003 XML document.")
        }
    }
}

// MARK: - The Failure

/// Why a document could not be read; the sentence is read to the listener
/// after the import's own ("Could not import ... failed: "), so it does not
/// name the file.
package enum DocumentReadFailure: LocalizedError, LogDescribing, Equatable {
    /// The file could not be read as this format: damaged, or another kind of
    /// file.
    case unreadable(ReaderDocumentFormat)
    /// The file is a document of Word from before Word 6 (FMT65): sound, but
    /// of a format that TextMouth doesn't read.
    case olderWord

    package var errorDescription: String? {
        switch self {
        case let .unreadable(format):
            return SentenceWording.joined([format.unreadableSentence, Self.damagedOrAnotherKind])
        case .olderWord:
            // Translators: Import error for pre-1995 Word files. LibreOffice: app name. .docx: file extension, keep as is.
            return InterfaceText.line("documentReadFailure.olderWord", "This document was saved by a version of Word from the early 1990s or before, which TextMouth can't read. Open it in a program that can, such as LibreOffice, save a copy as a .docx file, then import that copy.")
        }
    }

    /// The second sentence of the refusal of a document that could not be
    /// read, after the one that names what it was read as: this enum's, and a
    /// spreadsheet's (`SheetReadError`) and a slide deck's.
    package static var damagedOrAnotherKind: String {
        // Translators: Second sentence of unreadable-document error.
        InterfaceText.line("failure.unreadable.damaged", "It may be damaged, or another kind of file.")
    }

    /// The failure in English for the debug log (FR34).
    package var logDescription: String {
        switch self {
        case let .unreadable(format):
            return "This file could not be read as \(format.logName). It may be damaged, or another kind of file." // l10n: no (debug log)
        case .olderWord:
            return "This document is of a version of Word older than Word 6, which TextMouth doesn't read." // l10n: no (debug log)
        }
    }
}
