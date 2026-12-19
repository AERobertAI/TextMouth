import Foundation
import TextMouthBase

// MARK: - The Formats

/// The formats Apple's `/usr/bin/textutil` reads for TextMouth (FMT13): the
/// rich text family and the word processors' documents that are not
/// TextMouth's own to read. The raw value of each case is the name
/// textutil's `-format` option takes.
///
/// The format is always named to textutil and never left for it to guess:
/// with no `-format`, textutil reads random bytes named ".doc" as plain
/// text and hands garbage back, while `-format doc` refuses them.
package enum TextutilInputFormat: String, CaseIterable, Sendable {
    /// Rich Text Format.
    case rtf
    /// Rich text with attachments: a folder, not a file.
    case rtfd
    /// Word 97-2003: a .doc, and a .dot, which textutil reads as a .doc.
    case doc
    /// OpenDocument text: an .odt, and an .ott, which textutil reads as an .odt.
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

    /// The refusal of a file that textutil could not read as this kind of
    /// document: "This file could not be read as a rich text document.", a
    /// whole sentence for each kind, so each language puts the kind's name
    /// and its article where it needs them.
    package var unreadableSentence: String {
        switch self {
        case .rtf:
            // Translators: Why a file was refused at import: it could not be read as a rich text (RTF) document. A sentence saying it may be damaged follows.
            return InterfaceText.line("textutilInputFormat.unreadableSentence.rtf", "This file could not be read as a rich text document.")
        case .rtfd:
            // Translators: Why a file was refused at import: it could not be read as a rich text (RTFD) document with attachments. A sentence saying it may be damaged follows.
            return InterfaceText.line("textutilInputFormat.unreadableSentence.rtfd", "This file could not be read as a rich text document with attachments.")
        case .doc:
            // Translators: Why a file was refused at import: it could not be read as a Word 97-2003 (.doc) document. A sentence saying it may be damaged follows.
            return InterfaceText.line("textutilInputFormat.unreadableSentence.doc", "This file could not be read as a Word 97-2003 document.")
        case .odt:
            // Translators: Why a file was refused at import: it could not be read as an OpenDocument text (.odt) document. A sentence saying it may be damaged follows.
            return InterfaceText.line("textutilInputFormat.unreadableSentence.odt", "This file could not be read as an OpenDocument text document.")
        case .wordml:
            // Translators: Why a file was refused at import: it could not be read as a Word 2003 XML document. A sentence saying it may be damaged follows.
            return InterfaceText.line("textutilInputFormat.unreadableSentence.wordml", "This file could not be read as a Word 2003 XML document.")
        }
    }
}

// MARK: - The Converter

/// Reads a document through `textutil`, in a child process under the
/// watchdog (`WatchedProcess`), and returns the HTML textutil writes from it.
///
/// Apple's readers for these formats can hang or crash, so TextMouth never
/// runs them in its own process: a hang or a crash costs the child, never
/// the app or the import. This is the same arrangement `OggAudioConverter`
/// makes for afconvert. This type only runs the child and reads what it
/// wrote; what the HTML means, and where it is imported, are the business of
/// the code that calls it.
///
/// The parsers hold what this file declares: the failures, what textutil
/// writes, its arguments, and a document's size. The run is the app's
/// (`TextutilConverter+App.swift`: the tool, its limits, and the watched
/// child), which the document reader reaches through its seam,
/// `TextutilConversion` (FR76).
///
/// Measured on October 18, 2026: every sample converts in 0.02 to 0.05
/// second, peaking at 12 to 18 MB of memory; a 3.3 MB RTF takes 1.1 seconds
/// and 59 MB.
package enum TextutilConverter {
    // MARK: Failures

    /// Why a document could not be read; each sentence is read to the
    /// listener after the import's own ("Could not import ... failed: "), so
    /// none names the file.
    package enum Failure: LocalizedError, LogDescribing, Equatable {
        /// textutil could not read the file as this format: damaged, or
        /// another kind of file.
        case unreadable(TextutilInputFormat)
        /// textutil could not start, or ended with an error, which it never
        /// does over a file it can't read. An import says what it says of an
        /// unreadable file, but nothing was learned of this one, so a later
        /// launch reads it again (`ReaderRefusal`, B79).
        case didNotRun(TextutilInputFormat)
        /// The watchdog stopped textutil, for this reason in words
        /// (`WatchedProcess.KillReason.words`).
        case stopped(reason: String)

        package var errorDescription: String? {
            switch self {
            case let .unreadable(format), let .didNotRun(format):
                return SentenceWording.joined([format.unreadableSentence, Self.damagedOrAnotherKind])
            case let .stopped(reason):
                // The reason is a clause in English (`KillReason.words`), which the debug log writes too.
                // Translators: Why a document was refused at import: the program that reads it ran too long or used too much memory and was stopped. %@ is the reason, a clause in English that follows "because".
                return InterfaceText.line("failure.stopped.document", "TextMouth stopped reading this document because \(reason).")
            }
        }

        /// The second sentence of the refusal of a document that could not
        /// be read, after the one that names what it was read as: this
        /// enum's, and a spreadsheet's (`SheetReadError`).
        package static var damagedOrAnotherKind: String {
            // Translators: Second sentence of the refusal of a document that could not be read: the file may be damaged or of another kind.
            InterfaceText.line("failure.unreadable.damaged", "It may be damaged, or another kind of file.")
        }

        /// The failure in English for the debug log (FR34).
        package var logDescription: String {
            switch self {
            case let .unreadable(format):
                return "This file could not be read as \(format.logName). It may be damaged, or another kind of file." // l10n: no (debug log)
            case let .didNotRun(format):
                return "textutil did not run properly, so this file was not read as \(format.logName)." // l10n: no (debug log)
            case let .stopped(reason):
                return "TextMouth stopped reading this document because \(reason)." // l10n: no (debug log)
            }
        }
    }

    // MARK: What textutil Writes

    /// What a run of textutil writes (PG11): the HTML a document is read
    /// from, or the plain text that keeps each page break as a form feed
    /// (U+000C) at exactly its place, which the HTML does not.
    package enum Output: Equatable, Sendable {
        /// `-convert html`, in a hidden file ending `temporarySuffix`.
        case html
        /// `-convert txt`, in a hidden file ending `plainTextTemporarySuffix`.
        case plainText

        /// The name textutil's `-convert` option takes.
        package var conversionName: String {
            switch self {
            case .html: return "html"
            case .plainText: return "txt"
            }
        }

        /// The end of the hidden file's name.
        package var temporarySuffix: String {
            switch self {
            case .html: return TextutilConverter.temporarySuffix
            case .plainText: return TextutilConverter.plainTextTemporarySuffix
            }
        }

        /// What the hidden file named `outputName` holds: plain text when it
        /// ends in `plainTextTemporarySuffix`, HTML otherwise. A `Tool`'s
        /// command is handed the output's URL alone, so the URL's name
        /// carries the kind (a stand-in tool reads it the same way).
        package init(outputName: String) {
            self = outputName.hasSuffix(TextutilConverter.plainTextTemporarySuffix) ? .plainText : .html
        }
    }

    /// The suffix of the hidden file textutil writes its HTML to:
    /// ".<UUID>.textutil.html". Named once, so a leftover can be found by it.
    package static let temporarySuffix = ".textutil.html"

    /// The suffix of the hidden file textutil writes its plain text to
    /// (PG11): ".<UUID>.textutil.txt".
    package static let plainTextTemporarySuffix = ".textutil.txt"

    /// Every suffix a hidden textutil output ends in, for finding leftovers.
    package static let temporarySuffixes = [temporarySuffix, plainTextTemporarySuffix]

    /// textutil's arguments for reading `input` as `format` and writing
    /// `output`, which is HTML unless its name says plain text
    /// (`Output(outputName:)`).
    package static func arguments(input: URL, format: TextutilInputFormat, output: URL) -> [String] {
        arguments(input: input, format: format, output: output, kind: Output(outputName: output.lastPathComponent))
    }

    /// textutil's arguments for reading `input` as `format` and writing
    /// `output` as `kind`.
    package static func arguments(input: URL, format: TextutilInputFormat, output: URL, kind: Output) -> [String] {
        [
            "-convert", kind.conversionName,
            // Load no subsidiary resources and nothing from the network.
            "-noload",
            // Write no attachments beside the output (an RTFD's pictures).
            "-nostore",
            // Never guess the format: a wrong guess reads garbage as text.
            "-format", format.rawValue,
            // The output is UTF-8, which `run(of:as:kind:workingIn:using:)` decodes.
            "-encoding", "UTF-8",
            "-output", output.path,
            // The end of the options, so a file name that starts with "-" is
            // never taken for one.
            "--", input.path,
        ]
    }

    // MARK: Sizing

    /// The size of the document at `link` in bytes: a file's own size, and
    /// for a folder (an RTFD) the sum of the sizes of the regular files
    /// anywhere inside it. A link at the top is sized by its target, since
    /// textutil follows it and reads the target; a symbolic link inside a
    /// folder is never followed, so a link cannot make a small folder read a
    /// large file outside it.
    package static func documentSize(of link: URL) throws -> Int64 {
        // A link that points nowhere stays as it is, and sizes as the few
        // bytes of its path: textutil then fails to read it, as before.
        let url = link.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard try url.resourceValues(forKeys: keys).isDirectory == true else {
            return Int64(try url.resourceValues(forKeys: keys).fileSize ?? 0)
        }
        // An unreadable entry is skipped rather than ending the walk.
        let walk = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        )
        var total: Int64 = 0
        while let entry = walk?.nextObject() as? URL {
            let values = try entry.resourceValues(forKeys: keys)
            guard values.isSymbolicLink != true, values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }
}
