import Foundation
import TextMouthBase

// MARK: - The Reader of Keynote, Numbers, and Pages Documents

/// TextMouth's own reader of Pages documents, Keynote presentations, and
/// Numbers spreadsheets, on the Mac and the iPhone alike, with no AppKit
/// and no app of Apple's (the user's wish: "Why not Pages?").
///
/// What a listener hears:
/// - **Pages:** the body text in order, its headings as headings (Title,
///   Subtitle, and Heading 1 to 6), each table where it stands, a row to a
///   paragraph, footnotes after the text, and floating text boxes last.
/// - **Keynote:** as any slide deck (`SlideBookWriter`): a page and a
///   heading for each slide ("Slide N: title"), what is on it, and its
///   presenter notes after "Speaker notes:". A slide skipped in the show is
///   not read and keeps its number.
/// - **Numbers:** a heading for each sheet, a smaller one for each table
///   that shows its name, and a paragraph for each row, its cells joined by
///   ", "; hidden sheets, rows, and columns are left out, and a formula
///   reads as its last result.
///
/// A document of 2013 or later is read from its own objects
/// (`IWorkPackage`, `IWorkContentReader`). An iWork '09 document is not;
/// when it carries a PDF of its pages (Pages '09 does), that PDF is read by
/// the PDF reader instead. A file that gives neither is refused with the
/// advice its format had before this reader (`RefusedFormatAdvice`).
///
/// The format is not published: the reader is written from the notes
/// research/IWORK-READING-2026-11-28.md names (iWorkFileFormat,
/// keynote-parser, and numbers-parser, all MIT, none of their code used)
/// and checked against real files of 2013 to 2025.
package enum IWorkDocumentReader {

    // MARK: What a Reading Gives

    /// What reading a document for the Markdown cache gave.
    package struct Extraction {
        /// The document's Markdown.
        package var markdown: String
        /// The report of the PDF's pages when the document was read from
        /// the PDF it carries; else empty.
        package var report = ExtractionReport()
    }

    /// The document's own text, or the PDF of its pages.
    private enum Source {
        /// The blocks read from the document's objects, and the app that
        /// wrote it.
        case blocks(IWorkKind, [IWorkBlock])
        /// The PDF an iWork '09 document carries.
        case previewPDF(Data)
    }

    // MARK: Reading

    /// The Markdown of the document at `url`, a book of `format`.
    /// - Parameter includesPages: whether a presentation's slides, or the
    ///   pages of a carried PDF, are written as pages.
    /// - Throws: `IWorkUnreadableError` for a file that cannot be read as a
    ///   document of its app, `PasswordProtectedDocument`,
    ///   `DocumentTooLargeError`, `FileImportError.noTextToRead` for a
    ///   document without a word, `ImportCancelled`, what the PDF reader
    ///   throws for a carried PDF, and `TextRecognitionStopped` when text
    ///   recognition stopped on one of its pages.
    package static func extract(from url: URL, format: BookFormat, includesPages: Bool = true) throws -> Extraction {
        switch try source(of: url, format: format) {
        case .blocks(let kind, let blocks):
            // A presentation is written as every slide deck is.
            let html = kind == .keynote
                ? SlideBookWriter.html(of: deck(of: blocks), includesPages: includesPages)
                : self.html(of: blocks)
            return Extraction(markdown: try HTMLToMarkdownConverter.convert(html, includesPages: includesPages))
        case .previewPDF(let data):
            return try withPreviewFile(holding: data) { file in
                let pdf = try PDFTextParser.extract(from: file, includesPages: includesPages)
                // No launch reads such a document again for its pages, so none is added in part (B252).
                if let stop = pdf.report.pdf?.recognitionStop { throw TextRecognitionStopped(stop) }
                return Extraction(markdown: pdf.markdown, report: pdf.report)
            }
        }
    }

    /// The document at `url`, a book of `format`, for the direct reader:
    /// titled by its file's name, since the files name no title or author
    /// of their own.
    /// - Throws: what `extract(from:format:includesPages:)` throws.
    package static func parse(url: URL, format: BookFormat) throws -> DocumentContent {
        let title = url.deletingPathExtension().lastPathComponent
        let markdown = try extract(from: url, format: format).markdown
        let content = try MarkdownDocParser.parse(markdown: markdown, title: title, tables: TableExtraction.current?.lines())
        return DocumentContent(title: title, author: AuthorPlaceholder.unknownAuthor, chapters: content.chapters)
    }

    /// The blocks of the document at `url`, or the PDF it carries.
    private static func source(of url: URL, format: BookFormat) throws -> Source {
        guard let expected = IWorkKind(format) else { throw FileImportError.unsupportedFormat(url.pathExtension.lowercased()) }
        do {
            // A package kept as a folder is not read: an import copies and
            // checks one file. It is told as any unreadable document is.
            guard !FolderContents.isFolder(url) else { throw IWorkDamage.malformed }
            switch try IWorkPackage.contents(of: url) {
            case .objects(let store):
                var reader = IWorkContentReader(store: store, labels: IWorkWording.labels) {
                    try ImportCancellation.throwIfCancelled()
                }
                let (kind, blocks) = try reader.read(expecting: expected)
                // Slides without a word are still headings; a document that
                // gave nothing but pictures without descriptions has no text.
                let hasWords = blocks.contains { block in
                    if case .picture(let words) = block { return !PictureMarkdown.isUnsaid(words) }
                    return true
                }
                guard hasWords else { throw FileImportError.noTextToRead }
                return .blocks(kind, blocks)
            case .legacy(let previewPDF):
                guard let previewPDF, !previewPDF.isEmpty else { throw IWorkDamage.malformed }
                return .previewPDF(previewPDF)
            }
        } catch IWorkDamage.malformed {
            throw IWorkUnreadableError(kind: expected)
        } catch IWorkDamage.tooLarge {
            throw DocumentTooLargeError(limit: Int64(IWorkLimits.current.totalBytes))
        }
    }

    // MARK: The Carried PDF

    /// Where the carried PDF is written for the PDF reader, which reads a
    /// file: the system's temporary folder, unless a test binds another.
    @TaskLocal package static var temporaryRoot: URL = FileManager.default.temporaryDirectory

    /// Calls `body` with a file that holds `data`, in a folder of its own
    /// that is removed afterwards.
    private static func withPreviewFile<Result>(holding data: Data, _ body: (URL) throws -> Result) throws -> Result {
        let folder = temporaryRoot.appendingPathComponent("TextMouth-iwork-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Preview.pdf") // l10n: no (a file name in a temporary folder)
        try data.write(to: file)
        return try body(file)
    }

    // MARK: Slides

    /// The deck `blocks`, a presentation's, hold. A table's name is a
    /// paragraph of its slide, as its rows are.
    package static func deck(of blocks: [IWorkBlock]) -> SlideDeck {
        var deck = SlideDeck()
        var isInNotes = false
        /// Adds `block` to the slide being read, or to its notes.
        func add(_ block: SlideBlock) {
            guard !deck.slides.isEmpty else { return }
            if isInNotes {
                deck.slides[deck.slides.count - 1].notes.append(block)
            } else {
                deck.slides[deck.slides.count - 1].blocks.append(block)
            }
        }
        for block in blocks {
            switch block {
            case .slide(let number, let title):
                deck.slides.append(Slide(number: number, title: title))
                isInNotes = false
            case .speakerNotes:
                isInNotes = true
            case .paragraph(let text), .heading(let text, _):
                add(.paragraph(SlideParagraph(text: text)))
            case .row(let cells, let labels):
                add(.row(cells: cells, labels: labels))
            case .picture(let description):
                add(.picture(description: description))
            }
        }
        return deck
    }

    // MARK: HTML

    /// The HTML document of `blocks`, a Pages document's or a Numbers
    /// spreadsheet's, in the form `OwnDocumentReaders` describes: `h1` to
    /// `h6` and `p`, every text escaped, a line break as `br`, and a
    /// picture as the other readers write theirs, so that the Pictures
    /// setting applies to it (B258). Neither app's file keeps pages, and a
    /// presentation is written by `SlideBookWriter`.
    package static func html(of blocks: [IWorkBlock]) -> String {
        var output = "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n</head>\n<body>\n" // l10n: no (generated markup, not interface text)
        for block in blocks {
            switch block {
            case .heading(let text, let level):
                let tag = "h\(min(max(level, 1), 6))"
                output += "<\(tag)>\(XMLEscaping.text(text))</\(tag)>\n"
            case .paragraph(let text):
                let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map { XMLEscaping.text(String($0)) }
                output += "<p>\(lines.joined(separator: "<br>"))</p>\n"
            case .row(let cells, let labels):
                let said = zip(cells, labels).map { ColumnNameMark.element($1) + XMLEscaping.text($0) }
                output += "<p>\(said.joined(separator: SheetBookWriter.cellSeparator))</p>\n"
            case .picture(let words):
                output += "<p>\(PictureMarkdown.element(words))</p>\n"
            case .slide, .speakerNotes:
                break
            }
        }
        output += "</body>\n</html>\n"
        return output
    }
}

// MARK: - The Refusal

/// A file named as a Pages, Keynote, or Numbers document that TextMouth
/// cannot read the text of: it is damaged, it is an iWork '09 document
/// without a PDF of its pages, or it is a package kept as a folder. The
/// sentence says so and gives the advice the format had before TextMouth
/// read it (FMT02), which still gets the book in.
package struct IWorkUnreadableError: LocalizedError, LogDescribing, Equatable {
    /// The app whose document the file is named as.
    package let kind: IWorkKind

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(kind: IWorkKind) {
        self.kind = kind
    }

    package var errorDescription: String? {
        SentenceWording.joined([IWorkWording.unreadable, IWorkWording.advice(for: kind)])
    }

    /// The failure in English for the debug log (FR34).
    package var logDescription: String {
        "The text of this \(kind) document could not be read (damaged, iWork '09 without a preview PDF, or a package folder)." // l10n: no (debug log)
    }
}

// MARK: - The Words

/// The words the reader of Keynote, Numbers, and Pages documents adds to a
/// document's own, and those of its refusal.
package enum IWorkWording {
    /// The sentence read after the last row read of a Pages or Keynote
    /// table with more rows. A Numbers table ends with the sheets'
    /// sentence instead (`SheetBookWording.rowLimitNotice`).
    package static var tableContinues: String {
        // Translators: Read aloud after the last row TextMouth reads of a very long table in a Keynote or Pages document: the table has more rows, which are not read.
        InterfaceText.line("iWork.tableContinues", "The table continues; this reading stops here.")
    }

    /// The first sentence of the refusal of a document that cannot be read.
    package static var unreadable: String {
        // Translators: Why a Pages, Keynote, or Numbers file was refused at import: TextMouth could not read its text. Advice on exporting it from its app follows.
        InterfaceText.line("iWork.unreadable", "TextMouth could not read the text of this document.")
    }

    /// The advice for a document of `kind` that cannot be read: how to get
    /// the book out of its app (`RefusedFormatAdvice`).
    package static func advice(for kind: IWorkKind) -> String {
        switch kind {
        case .pages: return RefusedFormatAdvice.pages
        case .keynote: return RefusedFormatAdvice.keynote
        case .numbers: return RefusedFormatAdvice.numbers
        }
    }

    /// The words and the language the reader reads with: the interface's.
    package static var labels: IWorkLabels {
        IWorkLabels(
            tableContinues: tableContinues,
            // The sentence every spreadsheet reader ends a cut sheet with.
            sheetContinues: { SheetBookWording.rowLimitNotice(rows: $0) },
            // The words every spreadsheet reader says (FU13).
            trueValue: SheetBookWording.trueValue,
            falseValue: SheetBookWording.falseValue,
            locale: InterfaceLanguage.current.locale
        )
    }
}
