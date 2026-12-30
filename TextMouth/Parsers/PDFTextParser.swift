import CoreText
import Foundation
import PDFKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import os
import TextMouthBase

// MARK: - Error Types

/// Errors that can occur when parsing a PDF file
package enum PDFParserError: LocalizedError, LogDescribing {
    case fileNotFound(String)
    case cannotOpenPDF
    /// The PDF opens but is locked by a password TextMouth does not have,
    /// so PDFKit gives its pages neither text nor a drawing.
    case passwordProtected
    case noTextContent
    /// No page has embedded text, and OCR could not run where it was
    /// needed, for this reason.
    case ocrFailed(String)

    package var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            // Translators: PDF import error. %@: file path.
            return InterfaceText.line("pdfParserError.fileNotFound", "PDF file not found at: \(path)")
        case .cannotOpenPDF:
            // Translators: PDF import error: PDFKit could not open it.
            return InterfaceText.line("pdfParserError.cannotOpenPDF", "The PDF file could not be opened.")
        case .passwordProtected:
            // Translators: PDF import error: password-protected PDF.
            return InterfaceText.line("pdfParserError.passwordProtected", "This PDF needs a password to open.")
        case .noTextContent:
            // Translators: PDF import error: no pages contain text.
            return InterfaceText.line("pdfParserError.noTextContent", "No text content could be extracted from the PDF.")
        case .ocrFailed(let reason):
            // Translators: PDF import error: image-only PDF, OCR failed. %@: English reason, no full stop.
            return InterfaceText.line("pdfParserError.ocrFailed", "No text could be read from the PDF: it has no embedded text, and OCR could not run (\(reason)).")
        }
    }

    /// The error in English for the debug log, which stays English whatever
    /// language the interface speaks (FR34).
    package var logDescription: String {
        switch self {
        case .fileNotFound(let path): return "PDF file not found at: \(path)" // l10n: no (debug log)
        case .cannotOpenPDF: return "The PDF file could not be opened." // l10n: no (debug log)
        case .passwordProtected: return "This PDF needs a password to open." // l10n: no (debug log)
        case .noTextContent: return "No text content could be extracted from the PDF." // l10n: no (debug log)
        case .ocrFailed(let reason):
            return "No text could be read from the PDF: it has no embedded text, and OCR could not run (\(reason))." // l10n: no (debug log)
        }
    }
}

// MARK: - PDF Parser

/// Parses text-based and scanned PDF files into Markdown.
/// Uses PDFKit for text extraction with font-based heading detection,
/// PDFOutline for table of contents, and OCR (Vision, through
/// `PDFPageTextRecognizer`) for text that a page shows only as pixels.
///
/// The text embedded in a page is always kept, however short. OCR reads a
/// page with no embedded text in full, and on a page with some it reads
/// only the pictures that may hold more (`PDFRecognitionPlan`); what it
/// adds is merged in reading order without repeating embedded text
/// (`PDFPageTextMerger`). Each page's outcome is reported (TODO T09).
package enum PDFTextParser {

    // MARK: - Public API

    /// Parse a PDF file into DocumentContent for reading/playback
    package static func parse(url: URL) throws -> DocumentContent {
        let markdown = try extractMarkdown(from: url)
        let metadata = readMetadata(from: url)
        let title = metadata?.title ?? url.deletingPathExtension().lastPathComponent
        let author = metadata?.author ?? AuthorPlaceholder.unknownAuthor

        let content = try MarkdownDocParser.parse(markdown: markdown, title: title)
        return DocumentContent(title: title, author: author, chapters: content.chapters)
    }

    /// Extract Markdown from a PDF file, reading pictures with the default
    /// recognizer (Vision's in the app). Its one caller, `parse(url:)`, reads
    /// no page markers, so none are written (PG06).
    package static func extractMarkdown(from url: URL) throws -> String {
        try extract(from: url, includesPages: false).markdown
    }

    /// The recognizer `extract(from:)` reads pictures with when its caller
    /// names none, as imports and cache rebuilds do: Vision's in the app;
    /// nil when OCR is not available. Tests replace it, and put it back, to
    /// see how a PDF whose pictures cannot be read is imported and cached.
    package static var defaultRecognizer: (any PDFPageTextRecognizer)? {
        get { defaultRecognizerStore.withLock { $0 } }
        set { defaultRecognizerStore.withLock { $0 = newValue } }
    }

    /// Holds `defaultRecognizer` under a lock, since extractions on any
    /// thread read it.
    private static let defaultRecognizerStore = OSAllocatedUnfairLock<(any PDFPageTextRecognizer)?>(
        initialState: VisionPDFTextRecognizer()
    )

    /// A PDF's Markdown and the report of how each of its pages was read.
    package struct Extraction {
        /// The whole document's Markdown.
        package var markdown: String
        /// The Markdown with this reading's own text on every page, when
        /// `markdown` keeps the text the book had on some (B225); nil when the
        /// two are the same.
        package var wholeMarkdown: String?
        /// How each page's text was obtained, and the pages whose pictures
        /// OCR could not read (see `PDFExtractionDiagnostics`).
        package var report: ExtractionReport
    }

    /// Extract Markdown from a PDF file with the report of how each page was
    /// read. Uses PDFKit text extraction with font-based heading detection,
    /// or the outline's headings when the PDF has one.
    /// - Parameter recognizer: reads text in pictures (by default,
    ///   `defaultRecognizer`); nil when OCR is not available, so pictures go
    ///   unread and the report says why.
    /// - Parameter includesPages: whether a page marker (PG06) is written
    ///   before every page's text: with the page's label from the PDF's
    ///   `/PageLabels` ("i", "ii", "1", "A-1"), or its number when it has
    ///   none. A page without text keeps its marker. False writes exactly
    ///   what cache format 3.0.7 wrote.
    /// - Parameter earlierMarkdown: the content.md the book has, for a book
    ///   that is read again: a page that needed OCR keeps its text there where
    ///   this reading is clearly the poorer (`PageImageText.lettersMissed(by:of:)`,
    ///   B225), and the report names it
    ///   (`PDFExtractionDiagnostics.pagesKeepingEarlierText`).
    /// - Throws: `ImportCancelled` when the reading is stopped, which is asked
    ///   before each page; `PDFParserError.passwordProtected` when the PDF is locked
    ///   by a password, `.ocrFailed` when no page has embedded text
    ///   and OCR could not run, `.noTextContent` when there is no text at
    ///   all, or why the file could not be opened.
    package static func extract(
        from url: URL,
        recognizer: (any PDFPageTextRecognizer)? = defaultRecognizer,
        includesPages: Bool = true,
        keeping earlierMarkdown: String? = nil
    ) throws -> Extraction {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PDFParserError.fileNotFound(url.path)
        }
        guard let document = UnlockedSources.openPDF(at: url) else {
            throw PDFParserError.cannotOpenPDF
        }
        // A PDF locked by a password opens, but its pages give no text and
        // cannot be drawn, so without this check it would be reported as a
        // failure of OCR. Say what is true: it needs a password. (A PDF that
        // restricts only copying or printing is not locked and reads as usual.)
        guard !document.isLocked else {
            throw PDFParserError.passwordProtected
        }
        // However the extraction ends, the outline it read is taken apart
        // before the document is released (`takeApartOutline(of:)`).
        defer { takeApartOutline(of: document) }

        return try readDocument(document, recognizer: recognizer, includesPages: includesPages, keeping: earlierMarkdown)
    }

    /// Read an already opened document. The caller takes the outline apart.
    private static func readDocument(
        _ document: PDFDocument, recognizer: (any PDFPageTextRecognizer)?, includesPages: Bool, keeping earlierMarkdown: String?
    ) throws -> Extraction {
        // Prefer the outline to guesses from type. The opening titles
        // also identify a printed contents list omitted from the outline.
        let entries = extractOutline(from: document)
        let outline = Dictionary(grouping: entries, by: \.pageIndex)
        let titles = Set(entries.prefix(32).map { titleWords($0.title) }.filter { !$0.isEmpty })
        // Each page's Markdown, empty for a page without text.
        var pageTexts: [String] = []
        var margins: [Int: [MarginLine]] = [:]
        var diagnoses: [PDFPageDiagnosis] = []
        var ocr = OCRSession(recognizer: recognizer)
        // Every page's label as PDFKit gives it, in page order, whether or
        // not the page has text (PG06). An empty label means "use the page's
        // number".
        var pageLabels: [String] = []

        for i in 0..<document.pageCount {
            try ImportCancellation.throwIfCancelled()
            let page = document.page(at: i)
            pageLabels.append(page?.label ?? "")
            guard let page else {
                pageTexts.append("")
                continue
            }
            // Each page's text, attributes, and pictures are temporary;
            // draining them page by page keeps a long PDF's memory flat.
            let reading = autoreleasepool {
                readPage(page, number: i + 1, outline: outline, titles: titles, ocr: &ocr)
            }
            diagnoses.append(reading.diagnosis)
            pageTexts.append(reading.markdown)
            if !reading.margins.isEmpty { margins[i] = reading.margins }
        }

        var diagnostics = PDFExtractionDiagnostics(
            pages: diagnoses, ocrUnavailableReason: ocr.unavailableReason, recognitionStop: ocr.stops.stop
        )
        if earlierMarkdown != nil {
            try diagnostics.checkLastPageStop { number in
                guard let page = document.page(at: number - 1) else { return false }
                return autoreleasepool {
                    readPage(page, number: number, outline: outline, titles: titles, ocr: &ocr)
                        .diagnosis.recognition == .recognizedText
                }
            }
        }
        guard pageTexts.contains(where: { !$0.isEmpty }) else {
            // Without embedded text anywhere, OCR was the only way to read
            // the PDF: say why it could not, when that is what happened.
            if let stop = diagnostics.recognitionStop { throw TextRecognitionStopped(stop) }
            if let reason = diagnostics.firstOCRFailureReason {
                throw PDFParserError.ocrFailed(reason)
            }
            throw PDFParserError.noTextContent
        }

        omitMargins(margins, in: &pageTexts)
        joinDividedWords(in: &pageTexts, on: diagnostics.pagesWithEmbeddedTextOnly)
        // A page OCR read keeps the text its book has where that is clearly
        // more, and one OCR stopped on (B252) wherever it has any.
        let ownTexts = pageTexts
        let earlierTexts = earlierMarkdown.map(PageImageText.pdfPageTexts) ?? []
        if earlierTexts.count == pageTexts.count, diagnoses.count == pageTexts.count {
            for (index, earlier) in earlierTexts.enumerated() where diagnoses[index].recognition != .notNeeded {
                guard let missed = PageImageText.lettersMissed(
                    by: pageTexts[index], of: earlier, isUnread: diagnostics.wasLeftByStop(pageAt: index)
                ) else { continue }
                pageTexts[index] = earlier
                diagnostics.noteEarlierTextKept(onPageAt: index, missing: missed)
            }
        }

        /// The pages one after another, each after its marker (PG06) when pages
        /// are included. Taking the markers, and the blank lines after them,
        /// back out leaves exactly the text without pages.
        func markdown(of texts: [String]) -> String {
            var markdown = ""
            for (index, text) in texts.enumerated() {
                if includesPages { writePageMarker(pageIndex: index, pageLabels: pageLabels, into: &markdown) }
                if !text.isEmpty { markdown += text + "\n\n" }
            }
            return markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return Extraction(
            markdown: markdown(of: pageTexts),
            wholeMarkdown: pageTexts == ownTexts ? nil : markdown(of: ownTexts),
            report: ExtractionReport(container: "this PDF", pdf: diagnostics) // l10n: no (a parser's damage reason: finishes a page's reason, inside the pages' translated warning)
        )
    }

    /// Read metadata (title, author) from PDF document attributes
    package static func readMetadata(from url: URL) -> PDFMetadata? {
        guard let document = UnlockedSources.openPDF(at: url) else { return nil }

        let attrs = document.documentAttributes ?? [:]
        let title = (attrs[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let author = (attrs[PDFDocumentAttribute.authorAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Return metadata if at least one field is populated
        guard !title.isEmpty || !author.isEmpty else { return nil }
        return PDFMetadata(title: title, author: author)
    }

    // MARK: - Reading One Page

    /// What reading one page produced: its Markdown (empty when it holds no
    /// text) and how its text was obtained.
    private struct PageReading {
        var markdown: String
        var diagnosis: PDFPageDiagnosis
        var margins: [MarginLine] = []
    }

    /// Reads one page. Its embedded text is always kept, however short. A
    /// page with none is read whole by OCR, as a scanned page is. A page
    /// with some has OCR read only the pictures that may hold more
    /// (`PDFRecognitionPlan`), and what OCR finds there is merged in
    /// reading order without repeating embedded text (`PDFPageTextMerger`).
    /// Only a PDF with no outline needs headings guessed from type alone.
    private static func readPage(
        _ page: PDFPage, number: Int, outline: [Int: [OutlineEntry]], titles: Set<String>, ocr: inout OCRSession
    ) -> PageReading {
        var lines = embeddedLines(of: page, detectsHeadings: outline.isEmpty)
        let entries = outline[number - 1] ?? []
        if entries.isEmpty { findContentsTitle(in: &lines, matching: titles) }
        let unmatched = placeHeadings(entries, on: page, in: &lines)
        var reading = lines.isEmpty
            ? readScannedPage(page, number: number, ocr: &ocr)
            : readEmbeddedPage(page, number: number, lines: lines, detectsHeadings: outline.isEmpty, ocr: &ocr)
        reading.markdown = addingHeadings(unmatched, to: reading.markdown)
        return reading
    }

    /// The text and pictures on a page that has at least one printed line.
    private static func readEmbeddedPage(
        _ page: PDFPage, number: Int, lines printed: [TextLine], detectsHeadings: Bool, ocr: inout OCRSession
    ) -> PageReading {
        var lines = printed
        // Only the picture planner needs every line's bounds up front.
        // On other pages ask for the few positions the print rules need.
        let images = page.pageRef.map(PDFPageImageScanner.imageRects(on:)) ?? []
        let lineBounds = images.isEmpty ? [] : bounds(of: lines, on: page)
        let regions = images.isEmpty ? [] : PDFRecognitionPlan.regions(
            images: images,
            visibleBounds: visibleBounds(of: page),
            embeddedLines: lineBounds.compactMap { $0 },
            rotation: page.rotation
        )
        var layout = Layout(page: page, count: lines.count, known: lineBounds)
        if detectsHeadings {
            joinTitles(in: &lines, layout: &layout)
            findSectionTitles(in: &lines, layout: &layout)
        } else if number == 1 {
            findCoverTitle(in: &lines, layout: &layout)
            findSectionTitles(in: &lines, layout: &layout, opening: true)
        }

        let recognition = regions.isEmpty ? nil : ocr.recognize(regions, on: page)
        guard let recognition, !recognition.lines.isEmpty else {
            let diagnosis = PDFPageDiagnosis(pageNumber: number, source: .embedded, recognition: recognition?.outcome ?? .notNeeded)
            // Use the original line numbers for bounds before moving any
            // note. A page with recognized lines keeps the merger's order.
            let margins = marginLines(of: lines, number: number, detectsHeadings: detectsHeadings, layout: &layout)
            if !alignLabels(in: &lines, layout: &layout) {
                finishColumn(in: &lines, layout: &layout)
                alignContents(in: &lines, layout: &layout)
            }
            let text = joinLinesIntoParagraphs(lines, keepingDivisions: true)
            return PageReading(markdown: text, diagnosis: diagnosis, margins: margins)
        }

        let merged = PDFPageTextMerger.merge(
            lines: lines, lineBounds: lineBounds, recognized: recognition.lines, rotation: page.rotation
        )
        let diagnosis = PDFPageDiagnosis(
            pageNumber: number,
            source: merged.addedLineCount > 0 ? .both : .embedded,
            recognition: recognition.outcome
        )
        return PageReading(markdown: merged.markdown, diagnosis: diagnosis)
    }

    /// Reads a page that has no embedded text by OCR of the whole shown
    /// page, since a scan's text may be drawn in any way. Each recognized
    /// line becomes a line of Markdown, as scanned pages have always been
    /// written.
    private static func readScannedPage(_ page: PDFPage, number: Int, ocr: inout OCRSession) -> PageReading {
        let recognition = ocr.recognize([visibleBounds(of: page)], on: page)
        let diagnosis = PDFPageDiagnosis(
            pageNumber: number,
            source: recognition.lines.isEmpty ? .none : .recognized,
            recognition: recognition.outcome
        )
        return PageReading(markdown: recognition.lines.map(\.text).joined(separator: "\n"), diagnosis: diagnosis)
    }

    /// For a launch upgrade, require every page to have its own text and
    /// no picture that could have contributed words. Checking a sample as
    /// isScan does for the optional offer would miss a single scanned page.
    /// Keep the result for the cache writer so no page is extracted twice.
    package static func revisedPrint(at url: URL, replacing markdown: String) throws -> Extraction? {
        let saved = PageImageText.pageTexts(in: markdown)
        guard !saved.isEmpty,
              let document = UnlockedSources.openPDF(at: url), !document.isLocked else { return nil }
        defer { takeApartOutline(of: document) }
        guard saved.count == document.pageCount else { return nil }

        var mayChange = false
        for index in saved.indices {
            try ImportCancellation.throwIfCancelled()
            let printed = autoreleasepool {
                guard let page = document.page(at: index), let ref = page.pageRef,
                      let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                      PDFPageImageScanner.checkedImageRects(on: ref)?.isEmpty == true else { return false }
                // Old body letters must occur in print in their old order.
                // An outline can add headings, runs can add spaces, and
                // the old duplicate check could have dropped whole lines.
                var remaining = text[...]
                for line in saved[index].split(separator: "\n") where !line.hasPrefix("#") {
                    guard !PictureMarkdown.isPagePicture(line) else { return false }
                    for letter in line where letter.isLetter || letter.isNumber {
                        guard let found = remaining.firstIndex(of: letter) else { return false }
                        remaining = remaining[remaining.index(after: found)...]
                    }
                }
                // A single unchanged line can still have an item number
                // or a label that the Markdown reader would have dropped.
                if text.contains("\n") || text != saved[index] || literalLine(text) != text {
                    mayChange = true
                }
                return true
            }
            if !printed { return nil }
        }
        guard mayChange else { return nil }
        let reading = try readDocument(document, recognizer: nil, includesPages: true, keeping: nil)
        guard reading.markdown != markdown, let pages = reading.report.pdf?.pages,
              pages.count == saved.count, pages.allSatisfy({ $0.source == .embedded && $0.recognition == .notNeeded })
        else { return nil }
        return reading
    }

    /// Whether the PDF at `url`, whose book has the text `markdown`, is a scan:
    /// at least half of the letters on its pages there came from text
    /// recognition, and not from the PDF's own text (FU98). Looks at up to two
    /// dozen pages, from the first to the last that has text, and recognizes
    /// nothing. So a blank page tells nothing, and a page number or a stamp
    /// printed over a scanned page doesn't hide that it is one.
    /// Nil when the PDF can't be opened, or `markdown` isn't a text of its pages.
    package static func isScan(at url: URL, readAs markdown: String) -> Bool? {
        let texts = PageImageText.pageTexts(in: markdown, includingPictures: false)
        guard let document = UnlockedSources.openPDF(at: url), !document.isLocked, document.pageCount == texts.count else { return nil }
        let read = texts.indices.filter { !texts[$0].isEmpty }
        var letters = (read: 0, own: 0)
        for place in stride(from: 0, to: read.count, by: max(1, (read.count + 23) / 24)) {
            letters.read += PageImageText.letters(in: texts[read[place]])
            letters.own += autoreleasepool { PageImageText.letters(in: document.page(at: read[place])?.string ?? "") }
        }
        return letters.own * 2 <= letters.read
    }

    /// The page's embedded text as the lines the paragraph joiner reads,
    /// with headings detected from font sizes when `detectsHeadings`. Empty
    /// when the page's text is nothing but white space. Any other text is
    /// kept, however short: a title, a folio, or a caption is never
    /// replaced by OCR's reading of it (TODO T09), as it was when a page
    /// with fewer than 10 characters was taken for a scan.
    private static func embeddedLines(of page: PDFPage, detectsHeadings: Bool) -> [TextLine] {
        guard let text = page.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        guard let attributed = page.attributedString else {
            // PDFKit gives an attributed string whenever it gives text;
            // should it not, the text is still kept, as body text.
            return unformattedLines(in: text)
        }
        return formattedLines(in: attributed, detectsHeadings: detectsHeadings)
    }

    /// The part of `page` that is shown: its crop box within its media box.
    private static func visibleBounds(of page: PDFPage) -> CGRect {
        let media = page.bounds(for: .mediaBox)
        let shown = page.bounds(for: .cropBox).intersection(media)
        return shown.isNull || shown.isEmpty ? media : shown
    }

    /// Where each of `lines` is on `page`, in default user space, nil for a
    /// line PDFKit gives no bounds for. The lines are found again in the
    /// page's text, because the paragraph joiner's lines are exactly that
    /// text's lines holding more than spaces and tabs, in order. Empty when
    /// the two do not correspond, so the lines' positions go unused.
    private static func bounds(of lines: [TextLine], on page: PDFPage) -> [CGRect?] {
        guard let text = page.string else { return [] }
        let ranges = nonBlankLineRanges(in: text as NSString)
        guard ranges.count == lines.count else { return [] }
        return ranges.map { range in
            guard let selection = page.selection(for: range) else { return nil }
            let rect = selection.bounds(for: page)
            return rect.isEmpty ? nil : rect
        }
    }

    /// The range of every line of `text` (lines end at "\n") that holds more
    /// than spaces and tabs, without its leading and trailing spaces and
    /// tabs, in order. These are the lines the line readers below turn into
    /// `TextLine`s.
    package static func nonBlankLineRanges(in text: NSString) -> [NSRange] {
        let content = CharacterSet.whitespaces.inverted
        var ranges: [NSRange] = []
        var lineStart = 0
        while true {
            let rest = NSRange(location: lineStart, length: text.length - lineStart)
            let newline = text.range(of: "\n", options: [], range: rest)
            let lineEnd = newline.location == NSNotFound ? text.length : newline.location
            let line = NSRange(location: lineStart, length: lineEnd - lineStart)
            let first = text.rangeOfCharacter(from: content, options: [], range: line)
            if first.location != NSNotFound {
                let last = text.rangeOfCharacter(from: content, options: .backwards, range: line)
                ranges.append(NSRange(location: first.location, length: NSMaxRange(last) - first.location))
            }
            guard newline.location != NSNotFound else { return ranges }
            lineStart = lineEnd + 1
        }
    }

    /// How a line of plain print would read as a paragraph on its own.
    private static func literalLine(_ text: String) -> String {
        MarkdownLiteral.guardingLineStart(MarkdownLiteral.minimallyEscaped(text))
    }

    /// The lines of plain text, each trimmed of spaces and tabs, as body
    /// text in the default body size: how a page is read in the unexpected
    /// case that PDFKit gives its text without attributes.
    private static func unformattedLines(in text: String) -> [TextLine] {
        let bodySize = mostCommonFontSize(in: [:])
        return nonBlankLineRanges(in: text as NSString).map { range in
            TextLine(text: MarkdownLiteral.minimallyEscaped((text as NSString).substring(with: range)), fontSize: bodySize)
        }
    }

    // MARK: - OCR

    /// OCR for one document. Once OCR proves unavailable, later pages are
    /// not asked again; each records the same reason instead.
    private struct OCRSession {
        /// What OCR recognized on one page, and why it could not read all
        /// of what it was asked to.
        struct PageRecognition {
            /// The recognized lines, region by region, each in reading order.
            var lines: [PDFRecognizedLine] = []
            /// The first reason a region could not be read; nil when every
            /// region was.
            var failure: String?

            /// What OCR did on the page, for the page's diagnosis. A page
            /// with any region left unread could not be read in full.
            var outcome: PDFPageDiagnosis.Recognition {
                if let failure { return .couldNotRun(failure) }
                return lines.isEmpty ? .foundNothing : .recognizedText
            }
        }

        /// What OCR says when there is no recognizer to ask.
        static let notAvailable = "text recognition is not available" // l10n: no (a parser's damage reason: finishes a page's reason, inside the pages' translated warning)

        /// Recognizes text in pictures; nil when this process has no OCR.
        let recognizer: (any PDFPageTextRecognizer)?
        /// Why OCR cannot run, once a page has needed it and found it
        /// unavailable; nil until then.
        private(set) var unavailableReason: String?
        /// The pages on which recognition stopped (B252).
        private(set) var stops = TextRecognitionStops()
        /// What the regions read so far tell of the document's script.
        private var scripts = PageScripts()

        init(recognizer: (any PDFPageTextRecognizer)?) {
            self.recognizer = recognizer
        }

        /// Reads `regions` of `page`, in order. A region that cannot be read
        /// is recorded and the others are still read, unless OCR turns out
        /// to be unavailable, which ends the reading of this page and of
        /// every later one, or stops, which ends this page's (B252).
        mutating func recognize(_ regions: [CGRect], on page: PDFPage) -> PageRecognition {
            var result = PageRecognition()
            for region in regions {
                guard unavailableReason == nil, let recognizer else {
                    let reason = unavailableReason ?? Self.notAvailable
                    unavailableReason = reason
                    result.failure = result.failure ?? reason
                    break
                }
                do {
                    let lines = try recognizer.recognizeLines(in: region, of: page, scripts: &scripts)
                    if !lines.isEmpty { stops.wordsWereRead() }
                    result.lines += lines
                } catch let error as PDFTextRecognitionError {
                    result.failure = result.failure ?? error.reason
                    switch error {
                    case .unavailable(let reason):
                        unavailableReason = reason
                    case .stopped(let reason):
                        stops.pageFailed()
                        if stops.isSettled { unavailableReason = reason }
                        return result
                    case .failed:
                        break
                    }
                } catch {
                    result.failure = result.failure ?? "text recognition failed: \(error.localizedDescription)" // l10n: no (a parser's damage reason: finishes a page's reason, inside the pages' translated warning)
                }
            }
            return result
        }
    }

    /// Bounds for the few printed lines whose positions can settle a break.
    /// Reuse the image planner's rectangles if it asked for them. Otherwise
    /// make no selection at all until a possible break calls for one.
    private struct Layout {
        let page: PDFPage
        let count: Int
        let known: [CGRect?]
        lazy var ranges = nonBlankLineRanges(in: (page.string ?? "") as NSString)

        /// The same displayed coordinate system as the page's pictures.
        var visible: CGRect {
            PDFPageGeometry.upright(visibleBounds(of: page), rotation: page.rotation)
        }

        /// Locate words by text selection. The page's raw glyph indices
        /// omit line breaks present in the string. Reject styling or any
        /// disagreement with the plain text, and require a complete section
        /// number, title, leader and destination at every height.
        mutating func contentsRows(in lines: ArraySlice<TextLine>) -> [TextLine]? {
            guard ranges.count == count, let source = page.string as NSString?,
                  let size = lines.first?.fontSize, size > 0 else { return nil }
            var words: [(text: String, box: CGRect)] = []
            for index in lines.indices {
                let range = ranges[index]
                guard range.length <= 4096 else { return nil }
                let raw = source.substring(with: range)
                guard MarkdownLiteral.minimallyEscaped(raw.whitespaceCollapsed) == lines[index].text else { return nil }
                for word in raw.split(whereSeparator: \.isWhitespace) {
                    let at = range.location + word.startIndex.utf16Offset(in: raw)
                    let span = NSRange(location: at, length: word.utf16.count)
                    guard words.count < 4096, let selected = page.selection(for: span) else { return nil }
                    let box = PDFPageGeometry.upright(selected.bounds(for: page), rotation: page.rotation)
                    guard !box.isEmpty, !box.isInfinite else { return nil }
                    words.append((String(word), box))
                }
            }

            var rows: [TextLine] = []
            var rest = words.sorted { $0.box.midY > $1.box.midY }[...]
            while let first = rest.first {
                let row = rest.prefix { first.box.midY - $0.box.midY < size * 0.4 }.sorted { $0.box.minX < $1.box.minX }
                // Two lists side by side would have two leaders at one
                // height. A row must end with its only run of dots and a page.
                let cells = row.map(\.text)
                guard let number = cells.first, number.contains("."),
                      number.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ Int($0) != nil }),
                      let last = cells.last, Int(last) != nil, let dot = cells.firstIndex(of: "."),
                      cells[..<dot].contains(where: { $0.contains(where: \.isLetter) }),
                      cells.count - dot >= 5, cells[dot...].dropLast().allSatisfy({ $0 == "." }) else { return nil }
                let text = MarkdownLiteral.minimallyEscaped(cells.joined(separator: " "))
                rows.append(TextLine(text: text, fontSize: size, startsParagraph: true))
                rest = rest.dropFirst(row.count)
            }
            return rows.count >= 2 ? rows : nil
        }

        /// Return nil if the attributed and plain strings disagree on the
        /// line count, or PDFKit cannot place this line on the page.
        mutating func box(_ index: Int) -> CGRect? {
            guard index >= 0 && index < count else { return nil }
            let rect: CGRect?
            if known.count == count {
                rect = known[index]
            } else {
                guard ranges.count == count else { return nil }
                rect = page.selection(for: ranges[index])?.bounds(for: page)
            }
            guard let rect, !rect.isEmpty, !rect.isInfinite else { return nil }
            return PDFPageGeometry.upright(rect, rotation: page.rotation)
        }
    }

    /// An outline often starts at the first section and omits the book's
    /// title. On the opening page look for a single block of distinctly
    /// taller print. The box height follows the whole line even when its
    /// last letter is a superscript. Ignore vertical stamps and side labels.
    private static func findCoverTitle(in lines: inout [TextLine], layout: inout Layout) {
        let sample = lines.indices.prefix(8)
        let front = sample.compactMap { index -> (index: Int, box: CGRect)? in
            guard let box = layout.box(index), box.width > box.height * 1.5 else { return nil }
            return (index, box)
        }
        guard let largest = front.max(by: { $0.box.height < $1.box.height })?.box else { return }
        let height = largest.height
        // A shorter word can be set larger to fill the same width. Admit
        // that wider range of sizes only when both edges line up.
        let tall = front.filter { _, box in
            box.height >= height * 0.8 || (box.height >= height * 0.7
                && max(abs(box.minX - largest.minX), abs(box.maxX - largest.maxX)) < height * 0.3)
        }
        guard let first = tall.first, let last = tall.last,
              first.index < 5, tall.count == last.index - first.index + 1,
              last.index + 1 < sample.endIndex || sample.count == lines.count,
              !lines[...last.index].contains(where: \.isHeading),
              let smaller = front.filter({ !(first.index...last.index).contains($0.index) }).map(\.box.height).max(),
              tall.allSatisfy({ $0.box.height > smaller * 1.2 }) else { return }
        for (a, b) in zip(tall, tall.dropFirst()) {
            guard (0.7...1.8).contains((a.box.midY - b.box.midY) / height),
                  aligned(a.box, b.box, within: height * 0.5) else { return }
        }
        let title = lines[first.index...last.index].map(\.withoutEmphasis).joined(separator: " ")
        guard (5...150).contains(title.count), title.first?.isLetter == true, !title.hasSuffix(".") else { return }
        lines[first.index].text = title
        lines[first.index].headingLevel = 1
        lines[first.index].followingLines = last.index - first.index
    }

    /// Wrapped titles can share their left edge, centre or right edge.
    private static func aligned(_ a: CGRect, _ b: CGRect, within distance: CGFloat) -> Bool {
        min(abs(a.midX - b.midX), abs(a.minX - b.minX), abs(a.maxX - b.maxX)) < distance
    }

    /// A title centred or aligned across several lines is one destination.
    /// Keep nearby headings apart when the size, alignment or column changes
    /// or a date or numbered item follows. The lines keep their indices
    /// for picture placement.
    private static func joinTitles(in lines: inout [TextLine], layout: inout Layout) {
        var index = 0
        var strongest = Int.max
        while index < lines.count {
            let first = index
            index += 1
            guard lines[first].isHeading else { continue }
            var title = lines[first]
            let size = title.fontSize
            while index < lines.count && index - first < 3 {
                let next = lines[index]
                guard next.headingLevel == title.headingLevel,
                      abs(size - next.fontSize) < 0.5, size > 0,
                      title.text.count + next.text.count < 120,
                      let start = next.text.first, start.isLetter || start == "&",
                      !next.text.contains(where: \.isNumber),
                      let end = title.text.last, end.isLetter || end == ",",
                      let a = layout.box(index - 1), let b = layout.box(index),
                      (0.7...1.45).contains((a.midY - b.midY) / size),
                      aligned(a, b, within: size * 0.5),
                      a.width > min(9 * size, layout.visible.width * 0.33) || start.isLowercase else { break }
                title.text += " " + next.text
                title.followingLines += 1
                index += 1
            }

            // A leaflet can set a whole sentence in large type under
            // a larger heading. Require a full stop and several ordinary
            // words. Keep the original lines when this is prose, so the
            // paragraph joiner reads each of them once.
            if title.headingLevel > strongest, title.text.last == ".",
               title.text.dropLast().last?.isLowercase == true,
               title.text.split(separator: " ").count(where: { $0.first?.isLowercase == true }) >= 5 {
                for row in first..<index { lines[row].headingLevel = 0 }
                lines[first].startsParagraph = true
            } else {
                strongest = min(strongest, title.headingLevel)
                lines[first] = title
            }
        }
    }

    /// Short section numbers, from a chapter to a label such as 2.3.14.
    /// A year or an empty component is not a section number.
    private static func sectionDepth(_ label: Substring) -> Int? {
        let parts = label.split(separator: ".", maxSplits: 3, omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts.allSatisfy({
            (1...2).contains($0.count) && $0.allSatisfy(\.isWholeNumber)
        }) else { return nil }
        return parts.count
    }

    /// In papers the size of a section title can be within a point of
    /// that of the prose. Look for a word centred over a full line of
    /// text or a numbered title aligned to the left of what follows.
    /// When the PDF has an outline, supplement it only for a centred
    /// heading below the title on the opening page, such as an abstract.
    private static func findSectionTitles(in lines: inout [TextLine], layout: inout Layout, opening: Bool = false) {
        for index in lines.indices.dropLast() {
            let line = lines[index], next = lines[index + 1]
            guard !line.isHeading, !next.isHeading, line.fontSize > 0,
                  (3...60).contains(line.text.utf8.count) else { continue }
            let bold = line.text.hasPrefix("**") && line.text.hasSuffix("**")
            guard opening || line.fontSize > next.fontSize * 1.05 || (bold && line.fontSize == next.fontSize) else { continue }
            let title = line.withoutEmphasis
            let parts = title.split(separator: " ", maxSplits: 1)
            guard let first = parts.first, let words = parts.last, words.first?.isUppercase == true,
                  words.allSatisfy({ $0.isLetter || $0 == " " }) else { continue }
            let depth = parts.count > 1 ? sectionDepth(first) : nil
            let numbered = depth != nil
            guard numbered || (parts.count == 1 && next.text.count >= 32),
                  let a = layout.box(index), let b = layout.box(index + 1),
                  (1.4...2.4).contains((a.midY - b.midY) / line.fontSize),
                  numbered || b.width > a.width * 1.25 else { continue }
            if opening {
                // A short heading may be in the same size as the body.
                // Require open space above and a full column below.
                guard !numbered, abs(a.midX - b.midX) < line.fontSize, b.width > a.width * 3,
                      let above = layout.box(index - 1), above.midY - a.midY > line.fontSize * 2.5,
                      lines[..<index].contains(where: \.isHeading) else { continue }
            } else {
                let difference = numbered ? abs(a.minX - b.minX) : abs(a.midX - b.midX)
                guard difference < line.fontSize * 0.45 else { continue }
            }

            lines[index].text = title
            lines[index].headingLevel = opening ? 1 : 3 + (depth ?? 1)
            if opening { return }
        }
    }

    /// A printed contents list can point at the opening sections without
    /// having an outline entry of its own. Look for a larger title followed
    /// by page numbers. A price list or a table needs the book's actual
    /// titles to qualify. Only this decision ignores numbers and leaders.
    private static func findContentsTitle(in lines: inout [TextLine], matching titles: Set<String>) {
        guard titles.count >= 2 else { return }
        for index in lines.indices.dropLast(3).prefix(8) {
            let line = lines[index]
            guard line.fontSize > lines[index + 1].fontSize * 1.15, line.text.utf8.count <= 96 else { continue }
            let title = line.withoutEmphasis
            guard title.first?.isLetter == true, title.last?.isLetter == true else { continue }
            let entries = lines[(index + 1)...].prefix(6).prefix {
                $0.text.utf8.count <= 512 && $0.text.last(where: { $0 != "*" })?.isNumber == true
            }
            guard entries.count >= 3, titles.intersection(entries.map { titleWords($0.text) }).count >= 2 else { continue }
            lines[index].text = title
            lines[index].headingLevel = 1
            return
        }
    }

    /// A contents row can add chapter numbers, leaders and a page number
    /// to the title recorded in the outline.
    private static func titleWords(_ text: String) -> String {
        text.filter(\.isLetter).lowercased()
    }

    /// A strip of field names or line numbers can be read top to bottom
    /// before its values, or each number can follow its line. Only attempt
    /// a block in one size with at least four possible labels.
    private static func alignLabels(in lines: inout [TextLine], layout: inout Layout) -> Bool {
        var start = 0
        while start < lines.count {
            let size = lines[start].fontSize
            let block = lines[start...].prefix { !$0.isHeading && $0.fontSize == size }
            defer { start += max(1, block.count) }
            guard size > 0, (7...96).contains(block.count),
                  start == 0 || lines[start - 1].followingLines == 0,
                  block.lazy.filter({ $0.text.utf8.count < 40 && ($0.text.last == ":" || Int($0.text) != nil) })
                    .prefix(4).count == 4,
                  let rows = labelledRows(block, size: size, layout: &layout) else { continue }
            if block.endIndex < lines.count { lines[block.endIndex].startsParagraph = true }
            lines.replaceSubrange(block.indices, with: rows)
            return true
        }
        return false
    }

    /// The first right edge separates the labels from the values. Keep each value on
    /// the same baseline as its label, including its continuation lines.
    /// Do nothing unless every piece of text is accounted for.
    private static func labelledRows(_ block: ArraySlice<TextLine>, size: CGFloat, layout: inout Layout) -> [TextLine]? {
        var parts: [(line: TextLine, box: CGRect)] = []
        for index in block.indices {
            guard let box = layout.box(index) else { return nil }
            parts.append((block[index], box))
        }
        guard let edge = parts.map(\.box.maxX).min() else { return nil }
        let labels = parts.filter { $0.box.minX < edge }
        let values = parts.filter { $0.box.minX >= edge }
        guard labels.count >= 4, let first = labels.first,
              let left = labels.map(\.box.maxX).max(), let right = values.map(\.box.minX).min(),
              left + size * 0.5 < right, left - first.box.minX < layout.visible.width * 0.25 else { return nil }

        var rows: [TextLine] = []
        var placed = 0, matched = 0
        let number = Int(first.line.text)
        for (index, label) in labels.enumerated() {
            var row = label.line
            if let number {
                guard (1...9999).contains(number), Int(row.text) == number + index else { return nil }
            } else {
                guard row.text.first?.isLetter == true, row.text.last == ":", row.text.utf8.count < 40 else { return nil }
            }
            let y = label.box.midY
            let below = labels.dropFirst(index + 1).first?.box.midY ?? y - size * 2
            guard (0.7...4).contains((y - below) / size) else { return nil }
            let fields = values.filter { $0.box.midY <= y + 0.3 * size && $0.box.midY > below + 0.3 * size }
            if let start = fields.first {
                guard abs(start.box.midY - y) <= 0.3 * size else { return nil }
                for field in fields { row.text += " " + field.line.text }
                placed += fields.count
                matched += 1
            }
            row.startsParagraph = true
            rows.append(row)
        }
        return matched >= 3 && placed == values.count ? rows : nil
    }

    /// PDFKit can give a contents list column by column, even several
    /// rows as one line. Consider only runs of dot leaders and numbers.
    /// Work backwards to keep the indices of earlier lines valid.
    private static func alignContents(in lines: inout [TextLine], layout: inout Layout) {
        var end = lines.count
        while end > 0 {
            var start = end
            var leaders = false
            while start > 0 {
                let line = lines[start - 1]
                guard !line.isHeading, !line.startsParagraph else { break }
                if line.text.utf8.contains(UInt8(ascii: ".")), line.text.contains(". . . .") {
                    leaders = true
                } else if line.text.utf8.count > 12 || !line.text.allSatisfy({ $0.isNumber || $0 == "." }) {
                    break
                }
                start -= 1
            }
            let run = start..<end
            end = start - 1
            // Most lists already have one entry to a line. A number in
            // a line of its own or a box several lines tall tells otherwise.
            guard leaders, run.count <= 80, run.contains(where: { index in
                let line = lines[index]
                return line.text.utf8.count <= 12 || (layout.box(index)?.height ?? 0) > 1.8 * line.fontSize
            }),
                  let rows = layout.contentsRows(in: lines[run]) else { continue }
            lines.replaceSubrange(run, with: rows)
        }
    }

    /// A footnote below the left column sometimes comes between two halves
    /// of a sentence. Only cross a clear gutter when the type gets smaller
    /// and then resumes higher up in the same size, with a lower-case word.
    /// Stay in PDFKit's order whenever a single rectangle fails this test.
    private static func finishColumn(in lines: inout [TextLine], layout: inout Layout) {
        guard lines.count >= 3 else { return }
        for start in 1..<(lines.count - 1) {
            let prior = lines[start - 1]
            let size = prior.fontSize
            guard size > 0, lines[start].fontSize < size * 0.93, !prior.isHeading,
                  prior.text.last?.isLetter == true else { continue }
            var end = start
            while end < lines.count && end - start < 32 && !lines[end].isHeading && lines[end].fontSize < size * 0.93 {
                end += 1
            }
            guard end > start, end < lines.count, !lines[end].isHeading,
                  abs(lines[end].fontSize - size) < 0.5, lines[end].text.first?.isLowercase == true,
                  let left = layout.box(start - 1), let right = layout.box(end) else { continue }
            let page = layout.visible
            guard left.width > page.width * 0.25, left.maxX < page.midX,
                  left.midY < page.minY + page.height * 0.23, right.minX > page.midX,
                  right.midY > left.midY + 4 * size else { continue }

            // Some files interleave labels and a caption above the second
            // column with the note below the first. Keep each group in order.
            var note: [TextLine] = []
            var figure: [TextLine] = []
            for index in start..<end {
                guard let box = layout.box(index) else { return }
                if box.maxX < page.midX && box.midY < left.minY {
                    note.append(lines[index])
                } else if box.minX > page.midX && box.midY > right.maxY {
                    figure.append(lines[index])
                } else {
                    return
                }
            }
            guard !note.isEmpty else { continue }

            // Read a note at the last complete sentence, or a figure and
            // its note just after the sentence spanning its two columns.
            // A page can itself end in the middle of the next sentence.
            let complete: (TextLine) -> Bool = { line in
                !line.isHeading && abs(line.fontSize - size) < 0.5 && line.text.last.map { ".!?".contains($0) } == true
            }
            let rest = lines[end...]
            guard let stop = figure.isEmpty ? rest.lastIndex(where: complete) : rest.firstIndex(where: complete) else { return }
            note[0].startsParagraph = true
            if !figure.isEmpty { figure[0].startsParagraph = true }
            if stop + 1 < lines.count { lines[stop + 1].startsParagraph = true }
            lines.replaceSubrange(start...stop, with: Array(lines[end...stop]) + figure + note)
            return
        }
    }

    // MARK: - Running heads and folios

    /// Count pages, not occurrences on one page. A folio can share its line
    /// with a title or a page count. The page marker itself is never here.
    private struct MarginLine {
        /// Signed distance in points distinguishes top from bottom.
        struct Key: Hashable {
            let height: CGFloat
            let pattern: String
        }
        let key: Key
        let text: String
        let atStart: Bool
        /// Fine print below a folio, kept even if the folio goes.
        var following = ""
    }

    /// Inspect the outer lines at either end. A PDF can draw its footer
    /// before the first body line. Check where it is shown, including on a
    /// turned page. Require the same place and wording on three pages.
    private static func marginLines(
        of lines: [TextLine], number: Int, detectsHeadings: Bool, layout: inout Layout
    ) -> [MarginLine] {
        guard lines.count >= 3, (layout.page.document?.pageCount ?? 0) >= 3 else { return [] }
        let visible = layout.visible
        guard visible.height > 0 else { return [] }
        var result: [MarginLine] = []
        let count = min(2, lines.count / 2)
        var indices = Array(lines.indices.prefix(count)) + lines.indices.suffix(count).reversed()
        // A citation of one or two lines can follow the page number.
        if lines.count >= 5, Int(lines[lines.count - 3].text) != nil { indices.append(lines.count - 3) }
        for index in indices {
            let line = lines[index]
            guard !line.isHeading || (detectsHeadings && line.followingLines == 0), line.text.utf8.count <= 240,
                  index == 0 || lines[index - 1].followingLines == 0,
                  let rect = layout.box(index), rect.height < visible.height * 0.035 else { continue }
            let bottom = rect.midY - visible.minY
            let top = visible.maxY - rect.midY
            let distance = min(top, bottom) / visible.height
            guard (0...0.145).contains(distance) else { continue }
            // A footer may be larger than the tiny print in a table. Only
            // a numbered footer may override a title inferred from type.
            if line.isHeading && (bottom >= top || distance >= 0.06) { continue }

            let text = line.withoutEmphasis
            let ordinal = Int(text) ?? MarkdownPageMarker.romanNumeralValue(text.uppercased())
            let pattern: String
            if let ordinal, (1...999_999).contains(ordinal) {
                // A book's printed numbering can begin after the preface.
                pattern = "#\(ordinal - number)"
            } else {
                let words = text.split(separator: " ")
                if bottom < top, let marker = words.firstIndex(of: Substring(String(number))) {
                    // A form can end each page with a numbered instruction.
                    // A footer containing words must stand apart from the
                    // paragraph, even when its number matches the page.
                    if text.contains(where: \.isLetter) {
                        guard let adjacent = layout.box(index == 0 ? 1 : index - 1),
                              adjacent.midY - rect.midY > 1.5 * rect.height else { continue }
                    }
                    var parts = words
                    parts[marker] = "#"
                    pattern = parts.joined(separator: " ")
                } else {
                    // A repeated sentence in the text, or a table's column
                    // labels, can be near the edge without being outside it.
                    let outer = index == 0 || index == lines.count - 1
                    guard !line.isHeading, distance < (outer ? 0.06 : 0.04), text.contains(where: \.isLetter),
                          top < bottom || abs(rect.midX - visible.midX) < visible.width * 0.02 else { continue }
                    pattern = text
                }
            }
            let key = MarginLine.Key(height: (bottom < top ? bottom : -top).rounded(), pattern: pattern)
            // Compare the spelling used in the paragraph, including the
            // escape before a folio between dashes.
            let printed = line.isHeading ? line.heading : MarkdownLiteral.guardingLineStart(line.text)
            var item = MarginLine(key: key, text: printed, atStart: index < count)
            if !item.atStart, Int(text) != nil, index + 1 < lines.count, bottom < top, distance < 0.1 {
                let tail = lines[(index + 1)...]
                if tail.indices.allSatisfy({ i in
                    !lines[i].isHeading && lines[i].fontSize <= line.fontSize && lines[i].text.utf8.count <= 512
                        && (layout.box(i)?.midY ?? .infinity) <= rect.maxY
                }) {
                    item.following = joinLinesIntoParagraphs(Array(tail), keepingDivisions: true)
                }
            }
            // The extra, inner candidate needs proof of the fine print too.
            if !item.atStart, index < lines.count - count, item.following.isEmpty { continue }
            result.append(item)
        }
        return result
    }

    /// Trim from the outside in. Confirm each complete line is still at an
    /// edge after the paragraph join and never empty a page. In particular
    /// leave alone the same words occurring again in the body.
    private static func omitMargins(_ margins: [Int: [MarginLine]], in pages: inout [String]) {
        var seen: [MarginLine.Key: Set<Int>] = [:]
        for (index, lines) in margins {
            for line in lines { seen[line.key, default: []].insert(index) }
        }
        for (index, lines) in margins {
            var body = pages[index]
            for line in lines where (seen[line.key]?.count ?? 0) >= 3 {
                let options: String.CompareOptions = line.atStart ? .anchored : [.anchored, .backwards]
                // Match the entire citation at the end and put it back
                // untouched. The same number can occur in its page range.
                var edge = body, kept = ""
                if !line.following.isEmpty {
                    guard let tail = body.range(of: line.following, options: options) else { continue }
                    edge = body[..<tail.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                    kept = "\n\n" + line.following
                }
                guard let range = edge.range(of: line.text, options: options) else { continue }
                let rest = line.atStart ? edge[range.upperBound...] : edge[..<range.lowerBound]
                guard (line.atStart ? rest.first : rest.last)?.isWhitespace == true else { continue }
                body = rest.trimmingCharacters(in: .whitespacesAndNewlines) + kept
            }
            if !body.isEmpty { pages[index] = body }
        }
    }

    // MARK: - Embedded Text and its Formatting

    /// A printed line, with the type size used when joining it to its neighbours.
    package struct TextLine {
        package var text: String
        /// Zero denotes ordinary text. A line can change its role as the
        /// print and outline are compared. Only the level needs updating.
        package var headingLevel = 0
        package var isHeading: Bool { headingLevel > 0 }
        package var fontSize: CGFloat
        /// Further printed lines covered by this heading. Keep the original
        /// line numbers for inserting picture text between paragraphs.
        var followingLines = 0
        /// Outline entries after this title with no printed line of their own.
        var followingHeadings = ""
        /// A moved note or figure and the text after it stand apart.
        var startsParagraph = false

        /// A heading has its own emphasis. Keep a star preceded by a
        /// backslash, unless that backslash is itself part of the print.
        var withoutEmphasis: String {
            guard text.utf8.contains(UInt8(ascii: "*")) else { return text }
            var escaped = false
            return String(text.unicodeScalars.filter { scalar in
                defer { escaped = scalar == "\\" && !escaped }
                return scalar != "*" || escaped
            })
        }

        /// The Markdown written when the printed line starts a heading.
        var heading: String {
            String(repeating: "#", count: max(1, min(headingLevel, 6))) + " " + text + followingHeadings
        }
    }

    /// A change of typeface can fall inside a word. PDFKit already reports the
    /// spaces between words, sometimes as a run of their own. Take spaces from
    /// that string and use the attributes only for emphasis and heading level.
    private static func formattedLines(in attributed: NSAttributedString, detectsHeadings: Bool) -> [TextLine] {
        let body = detectBodyFontSize(in: attributed)
        let text = attributed.string as NSString
        let empty = TextLine(text: "", fontSize: body)
        var lines: [TextLine] = []
        var line = empty
        var emphasis = ""
        var run = ""
        var space = false
        var lastFont: PlatformFont?
        let offset = NSAttributedString.Key(kCTBaselineOffsetAttributeName as String)
        var lastBaseline: CGFloat = 0
        var previousRunHasSpace = false
        var escapes = 0

        /// A size change can split printed code such as “&nbsp;”. Escape
        /// the complete run once its words and emphasis are settled.
        func finishRun() {
            guard !run.isEmpty else { return }
            let literal = MarkdownLiteral.minimallyEscaped(run)
            // Escapes must not count against a title's length.
            if literal.utf8.count != run.utf8.count { escapes += literal.count - run.count }
            line.text += emphasis + literal + emphasis
            run = ""
        }

        /// End the line even when the newline has a run of its own. Outlined
        /// pages have always used the size at the break to decide paragraphs.
        func finishLine(at size: CGFloat) {
            finishRun()
            if !line.text.isEmpty {
                if !detectsHeadings { line.fontSize = size }
                // Long lines tend to be body text. A large ornament, quote
                // mark or attachment is no heading either, but a number can be.
                if line.isHeading && (line.text.count - escapes > 80 || line.text.rangeOfCharacter(from: .alphanumerics) == nil) {
                    line.headingLevel = 0
                }
                lines.append(line)
            }
            line = empty
            escapes = 0
            emphasis = ""
            space = false
            lastFont = nil
        }

        /// Called only for adjacent runs without a printed space. A change
        /// of family or a new capital can mark the start of another label.
        func continuesWord(_ words: String, font: PlatformFont?, size: CGFloat, baseline: CGFloat, spaced: Bool) -> Bool {
            guard let previous = run.last, previous.isLetter, let first = words.first, first.isLetter,
                  !previous.isLowercase || !first.isUppercase,
                  lastFont?.familyName == font?.familyName else { return false }
            let before = run.dropLast().last
            if size == line.fontSize {
                // A logo can stagger its letters, but a whole line's
                // displacement starts another word. A lone letter can
                // be a variable. A hyphen can belong to a word.
                return abs(baseline - lastBaseline) < size * 0.75
                    && (!previous.isLowercase || before?.isLetter == true || before == "-")
            }
            // Small capitals share a baseline to within rounding. A
            // subscript or exponent can also spell a whole word.
            guard abs(baseline - lastBaseline) < size * 0.05 else { return false }
            let several = words.dropFirst().first?.isLetter == true
            if abs(size - line.fontSize) <= 1 {
                // In prose both runs have spaces. Leave short words
                // alone unless adding just their final letter.
                return spaced && previous.isLowercase && before?.isLetter == true
                    && (!several || run.dropLast(2).last?.isLetter == true)
            }
            // Small capitals follow a full-size initial. A lone smaller
            // symbol might be a subscript.
            return several && previous.isUppercase && before?.isLetter != true
                && size < line.fontSize && size >= line.fontSize * 0.7
        }

        let range = NSRange(location: 0, length: attributed.length)
        attributed.enumerateAttributes(in: range, options: []) { attributes, range, _ in
            let font = attributes[.font] as? PlatformFont
            let size = font?.pointSize ?? body
            let large = detectsHeadings && body > 0 && size > body * 1.15
            let baseline = (attributes[offset] as? NSNumber)?.doubleValue ?? 0
            // Headings have their own emphasis.
            let traits = font?.fontDescriptor.symbolicTraits
            let bold = !large && traits?.contains(.bold) == true
            let italic = !large && traits?.contains(.italic) == true
            let mark = (bold ? "**" : "") + (italic ? "*" : "")
            for (index, part) in text.substring(with: range).components(separatedBy: "\n").enumerated() {
                if index > 0 { finishLine(at: size) }
                guard !part.isEmpty else { continue }
                let words = part.trimmingCharacters(in: .whitespaces)
                guard !words.isEmpty else {
                    space = true
                    continue
                }
                let hasSpace = part.utf8.contains(UInt8(ascii: " "))
                let separated = !run.isEmpty && (space || part.first?.isWhitespace == true
                    || !continuesWord(words, font: font, size: size, baseline: baseline, spaced: previousRunHasSpace && hasSpace))
                lastFont = font
                lastBaseline = baseline
                previousRunHasSpace = hasSpace
                if separated || emphasis != mark {
                    finishRun()
                    if separated { line.text += " " }
                    emphasis = mark
                }
                run += words
                space = part.last?.isWhitespace == true
                line.fontSize = size
                if large { line.headingLevel = max(line.headingLevel, headingLevelFromFontSize(size, bodySize: body)) }
            }
        }
        finishLine(at: body)
        return lines
    }

    /// One heading or paragraph of a page's Markdown, as the paragraph
    /// joiner writes it, with the line it begins with, so that text read
    /// from the page's pictures can be placed between whole paragraphs
    /// (TODO T09).
    package struct ParagraphBlock: Equatable {
        /// The block's Markdown with the line breaks around it, exactly as
        /// it is joined into the page.
        package var markdown: String
        /// The index, among the lines joined, of the block's first line.
        package var firstLine: Int
    }

    /// Join an array of text lines into Markdown, merging consecutive body-text
    /// lines into single paragraphs where appropriate.
    /// The reader of a whole book keeps divisions to settle against all its
    /// pages together. A single page can use only the spellings it holds.
    package static func joinLinesIntoParagraphs(_ lines: [TextLine], keepingDivisions: Bool = false) -> String {
        let text = markdown(of: paragraphBlocks(lines, keepingDivisions: true))
        if keepingDivisions { return text }
        var pages = [text]
        joinDividedWords(in: &pages, on: [1])
        return pages[0]
    }

    /// The Markdown of a page's `blocks`, joined in order.
    package static func markdown(of blocks: [ParagraphBlock]) -> String {
        blocks.map(\.markdown).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// No spelling longer than this contributes evidence. Looking one letter
    /// farther distinguishes a complete word from a truncated one.
    private static let spellingLimit = 128

    /// A hyphen at a visual line end may divide a word or belong to it. Ask
    /// the book, since the intact word can occur many pages after the break.
    /// One newline inside an embedded paragraph still marks such a break.
    /// Two or more separate blocks. Never interpret a recognizer's newlines.
    private static func joinDividedWords(in pages: inout [String], on embedded: [Int]) {
        let divided = embedded.compactMap { number -> Int? in
            let index = number - 1
            guard pages.indices.contains(index) else { return nil }
            let text = pages[index]
            // A newline has a single byte. Check its preceding character
            // once, avoiding a search through the page for each hyphen.
            let hasDivision = text.utf8.indices.contains {
                text.utf8[$0] == UInt8(ascii: "\n") && text[..<$0].last.map(isHyphen) == true
            }
            return hasDivision ? index : nil
        }
        guard !divided.isEmpty else { return }

        /// This pass visits every character in the book. Check an ASCII
        /// letter or hyphen directly, keeping accented letters intact.
        func separatesSpellings(_ character: Character) -> Bool {
            if let byte = character.asciiValue { return !Ascii.isLetter(byte) && byte != Ascii.dash }
            return !character.isLetter && !isHyphen(character)
        }

        // Bound the vocabulary, like the braille reader's. Never infer a
        // spelling from the absence of a word, even when the limit is hit.
        var words: Set<String> = []
        collect: for number in embedded where pages.indices.contains(number - 1) {
            let page = pages[number - 1]
            for word in page.split(whereSeparator: separatesSpellings) where word.utf8.count <= spellingLimit {
                // A fragment still ends in the printer's hyphen.
                if let last = word.last, !isHyphen(last) { words.insert(word.lowercased()) }
                if words.count >= 200_000 { break collect }
            }
        }

        for index in divided {
            var text = ""
            for (number, part) in pages[index].split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if number > 0 {
                    if let mark = division(after: text, before: part) {
                        joinDivision(mark, between: &text, and: part, spellings: words)
                    } else {
                        text += "\n"
                    }
                }
                text += part
            }
            pages[index] = text
        }
    }

    /// The marks that can fall between letters on adjacent printed lines.
    private static func isHyphen(_ character: Character) -> Bool {
        if let byte = character.asciiValue { return byte == Ascii.dash }
        return character == "‐" || character == "–" || character == "\u{AD}"
    }

    /// The paragraph and the later spelling check must agree on the break.
    /// Walk back from the end. Counting from the start of the growing text
    /// at every hyphen costs most on long paragraphs with accented letters.
    private static func division(after text: String, before next: some StringProtocol) -> Character? {
        guard let mark = text.last, isHyphen(mark), next.first?.isLetter == true,
              text.reversed().dropFirst().first?.isLetter == true else { return nil }
        return mark
    }

    /// Remove a soft hyphen. Otherwise require a complete spelling, keeping
    /// its hyphen if both spellings occur. Leave the space in a suspended
    /// compound ("short- and long-term") or before a separate table entry.
    private static func joinDivision(
        _ mark: Character, between text: inout String, and next: Substring, spellings: Set<String>
    ) {
        if mark == "\u{AD}" {
            text.removeLast()
            return
        }
        /// A sequence stops at the first non-letter without walking to
        /// the length limit first. Both halves use the same upper bound.
        func letters(_ part: some Sequence<Character>) -> [Character] {
            part.prefix(spellingLimit + 1).prefix(while: \.isLetter)
        }
        let first = String(letters(text.reversed().dropFirst()).reversed()).lowercased()
        let second = String(letters(next)).lowercased()
        // A single letter can be a name's initial or a variable in a formula.
        guard first.count > 1, second.count > 1 else {
            text += " "
            return
        }
        let compound = first + String(mark) + second
        if spellings.contains(compound) || spellings.contains(first + "-" + second) { return }
        if mark != "–" && spellings.contains(first + second) {
            text.removeLast()
        } else {
            text += " "
        }
    }

    /// Join an array of text lines into headings and paragraphs, merging
    /// consecutive body-text lines into single paragraphs where appropriate.
    /// PDF line breaks are visual, not semantic — a line that doesn't end
    /// with sentence-ending punctuation and is followed by another body line
    /// at the same font size is likely a continuation of the same paragraph.
    /// Keep a division until the book's vocabulary is known only for pages
    /// where every line came from the PDF itself.
    package static func paragraphBlocks(_ lines: [TextLine], keepingDivisions: Bool = false) -> [ParagraphBlock] {
        var blocks: [ParagraphBlock] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let firstLine = i

            if line.isHeading {
                // Headings always stand alone
                blocks.append(ParagraphBlock(markdown: "\n\(line.heading)\n\n", firstLine: firstLine))
                i += 1 + line.followingLines
                continue
            }

            // Body text — accumulate continuation lines into a single paragraph
            var paragraph = line.text
            while i + 1 < lines.count {
                let nextLine = lines[i + 1]

                // Keep headings and moves across columns separate.
                if nextLine.isHeading || nextLine.startsParagraph { break }

                // Stop joining if there's a significant font size change
                // (suggests a different text block)
                if abs(nextLine.fontSize - line.fontSize) > 1.0 { break }

                // Count characters only for a possible new sentence. A list
                // marker always starts a paragraph, including a number and dot.
                let next = nextLine.text
                if let last = paragraph.last, ".!?:;".contains(last),
                   next.first?.isUppercase == true, next.count < 40 { break }
                if let first = next.first, "•-–".contains(first) { break }
                let item = next.drop(while: \.isWhitespace)
                if item.first?.isNumber == true, item.drop(while: \.isNumber).first == "." { break }

                let divided = keepingDivisions && division(after: paragraph, before: next) != nil
                paragraph += (divided ? "\n" : " ") + next
                i += 1
            }

            // A printed list number or a chart's leading number sign
            // belongs in the reading, even at a paragraph boundary.
            let literal = MarkdownLiteral.guardingLineStart(paragraph)
            blocks.append(ParagraphBlock(markdown: "\n\(literal)\n", firstLine: firstLine))
            i += 1
        }

        return blocks
    }

    /// Detect the most common font size in an attributed string (the "body" size)
    private static func detectBodyFontSize(in attrString: NSAttributedString) -> CGFloat {
        var sizeCounts: [CGFloat: Int] = [:]
        let fullRange = NSRange(location: 0, length: attrString.length)

        attrString.enumerateAttribute(.font, in: fullRange, options: []) { value, range, _ in
            guard let font = value as? PlatformFont else { return }
            let roundedSize = (font.pointSize * 2).rounded() / 2 // Round to nearest 0.5
            let charCount = range.length
            sizeCounts[roundedSize, default: 0] += charCount
        }

        return mostCommonFontSize(in: sizeCounts)
    }

    /// At equal counts, take the larger body size. This keeps half a
    /// short page from becoming headings at the whim of dictionary order.
    package static func mostCommonFontSize(in sizeCounts: [CGFloat: Int]) -> CGFloat {
        sizeCounts.max { a, b in
            a.value == b.value ? a.key < b.key : a.value < b.value
        }?.key ?? 12
    }

    /// Map a font size to a heading level relative to the body font size.
    /// Thresholds calibrated against common PDF heading conventions:
    /// 24pt/11pt=2.18→h1, 18pt/11pt=1.64→h2, 14pt/11pt=1.27→h3
    package static func headingLevelFromFontSize(_ fontSize: CGFloat, bodySize: CGFloat) -> Int {
        guard bodySize > 0 else { return 2 }
        let ratio = fontSize / bodySize

        if ratio >= 1.9 { return 1 }       // ~2x body size → h1 (e.g. 24pt/11pt)
        if ratio >= 1.5 { return 2 }       // ~1.5x+ → h2 (e.g. 18pt/11pt)
        if ratio >= 1.2 { return 3 }       // ~1.2x+ → h3 (e.g. 14pt/11pt)
        if ratio >= 1.15 { return 4 }      // barely larger → h4
        return 5
    }

    // MARK: - Outline / Table of Contents

    /// Outline entry extracted from PDF bookmarks
    package struct OutlineEntry {
        package var title: String
        package var level: Int     // 0-based depth in the outline tree
        package var pageIndex: Int // zero-based page index

        /// The literal words of the bookmark, with or without a match.
        var printedTitle: String {
            // A line break in the label must not start another Markdown block.
            let line = title.contains(where: \.isNewline) ? title.whitespaceCollapsed : title
            return MarkdownLiteral.minimallyEscaped(line)
        }

        /// An entry with no corresponding printed title.
        var heading: String {
            String(repeating: "#", count: min(level + 1, 6)) + " " + printedTitle
        }
    }

    /// Extract the table of contents from a PDF's outline/bookmarks.
    /// Reading every entry leaves PDFKit holding them all, which
    /// `extract(from:)` takes apart before it releases the document
    /// (`takeApartOutline(of:)`).
    package static func extractOutline(from document: PDFDocument) -> [OutlineEntry] {
        guard let root = document.outlineRoot else { return [] }

        var entries: [OutlineEntry] = []
        traverseOutline(root, depth: -1, document: document, entries: &entries)
        return entries
    }

    /// Append the entries below `outline`, whose own depth is `depth` (the
    /// root's is -1), to `entries` in document order: each labelled entry
    /// with a destination, at its depth.
    ///
    /// The walk keeps its own stack of the entries still to visit, each with
    /// its depth, rather than calling itself for every level: PDFKit serves
    /// an outline of any depth, and imports run on a worker thread's 512 KiB
    /// stack, which such a call chain overflowed. Children are pushed last
    /// first, so they are visited in document order.
    private static func traverseOutline(
        _ outline: PDFOutline,
        depth: Int,
        document: PDFDocument,
        entries: inout [OutlineEntry]
    ) {
        /// The entries directly below `parent`, last first, each with
        /// `depth`, the depth they are at.
        func pending(under parent: PDFOutline, depth: Int) -> [(outline: PDFOutline, depth: Int)] {
            (0..<parent.numberOfChildren).reversed().compactMap { index in
                parent.child(at: index).map { ($0, depth) }
            }
        }
        var stack = pending(under: outline, depth: depth + 1)
        while let (child, childDepth) = stack.popLast() {
            let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if !label.isEmpty, let page = child.destination?.page {
                let pageIndex = document.index(for: page)
                entries.append(OutlineEntry(
                    title: label,
                    level: max(0, childDepth),
                    pageIndex: pageIndex
                ))
            }

            stack += pending(under: child, depth: childDepth + 1)
        }
    }

    /// Take `document`'s outline apart, deepest entries first, so that
    /// releasing the document never recurses. PDFKit makes an outline's
    /// entries as they are read, and `extractOutline(from:)` reads them all;
    /// it then releases them one nested call per level, about 480 bytes of
    /// stack each, so a PDF whose outline nests some 1,100 levels deep
    /// overflowed the 512 KiB stack of the worker thread an import runs on
    /// when the document was released, ending TextMouth. The file is never
    /// written, so it keeps its outline.
    ///
    /// Every entry is gathered with an explicit stack, parents before their
    /// children; in the reverse of that order each entry comes after all of
    /// its descendants, so removing the entries from their parents in that
    /// order leaves none holding another by the time they are released.
    private static func takeApartOutline(of document: PDFDocument) {
        guard let root = document.outlineRoot else { return }
        var entries: [PDFOutline] = []
        var stack = [root]
        while let entry = stack.popLast() {
            entries.append(entry)
            stack += (0..<entry.numberOfChildren).compactMap { entry.child(at: $0) }
        }
        for entry in entries.reversed() where entry !== root {
            entry.removeFromParent()
        }
    }

    // MARK: - Outline-Based Markdown Assembly

    /// Write the marker of the page at `pageIndex` (PG06) as a block of its
    /// own, so it adds no reading text: the page's label from `pageLabels`,
    /// or its number when the label is empty. An index outside `pageLabels`
    /// gets its number too, so no index can trap.
    private static func writePageMarker(pageIndex: Int, pageLabels: [String], into markdown: inout String) {
        let label = pageLabels.indices.contains(pageIndex)
            ? plainNumberLabel(pageLabels[pageIndex], ordinal: pageIndex + 1)
            : ""
        let marker = MarkdownPageMarker(label: label, ordinal: pageIndex + 1)
        MarkdownMarkerWriter.write(marker.markdown, inline: false, into: &markdown)
    }

    /// The characters a locale may put between the thousands of a number:
    /// comma, period, apostrophe, right single quotation mark, space,
    /// no-break space, and narrow no-break space.
    private static let groupingSeparators: Set<Unicode.Scalar> = [
        ",", ".", "'", "\u{2019}", " ", "\u{00A0}", "\u{202F}",
    ]

    /// A page label PDFKit wrote by formatting the page's own number for a
    /// locale ("1,000", "1.000", "1 000": the thousandth page of a PDF that
    /// names no labels), as plain ASCII digits ("1000"). Page 1,000 of 2,000
    /// would not count as a whole number among the book's pages, so "Page
    /// 1,000 of 999" would be spoken.
    ///
    /// Only a label that is the page's own number, `ordinal` (its 1-based
    /// place in the PDF), is changed: PDFKit writes that number with the
    /// locale's grouping only when the PDF names no labels (checked on this
    /// Mac: the thousandth page reads "1,000" in en_US, "1.000" in de_DE, and
    /// "1" and a narrow no-break space and "000" in fr_FR, while a PDF's own
    /// decimal labels, such as 1000 from `/St 1000`, come out plain in en_US
    /// and de_DE). A label the PDF gave that looks like a grouped number is
    /// not that number: "1.100" on page 100, from the prefix "1." and the
    /// number 100, stays as it is, and is not the whole number 1100 that
    /// "of N" would take the book to run to.
    ///
    /// The label must also be one to three ASCII digits followed by one or
    /// more groups of a grouping separator and exactly three ASCII digits,
    /// whatever the locale; any other label (roman numerals, "A-1", "12",
    /// "1,5", "1,00") is returned as PDFKit gave it.
    package static func plainNumberLabel(_ label: String, ordinal: Int) -> String {
        var digits = ""
        var leadingDigits = 0         // digits before the first separator
        var digitsSinceSeparator = 0  // digits since the last separator
        var separators = 0
        for scalar in label.unicodeScalars {
            if (Unicode.Scalar("0")...Unicode.Scalar("9")).contains(scalar) {
                digits.unicodeScalars.append(scalar)
                digitsSinceSeparator += 1
                if separators == 0 { leadingDigits += 1 }
            } else if groupingSeparators.contains(scalar), digitsSinceSeparator > 0,
                      separators > 0 ? digitsSinceSeparator == 3 : leadingDigits <= 3 {
                // A separator ends a group: the first of one to three digits,
                // then only groups of exactly three.
                separators += 1
                digitsSinceSeparator = 0
            } else {
                return label
            }
        }
        // The label must end on a complete group of three digits, and say
        // the page's own number, written as numbers are written: "0.100" on
        // page 100 is not that number with its leading zero kept.
        guard separators > 0, digitsSinceSeparator == 3, digits == String(ordinal) else { return label }
        return digits
    }

    /// The outline can use straight apostrophes and quotation marks and
    /// the page curly ones. Keep other punctuation so that C and C++ differ.
    private static func outlineKey(_ text: String) -> String {
        text.whitespaceCollapsed.foldingCaseApostrophesAndSpaces()
    }

    /// Match complete printed titles before the paragraph joiner can attach a
    /// title to what follows it. Match a given outline entry only once. Later
    /// lines with the same words may be part of the book, e.g. in a poem.
    private static func placeHeadings(
        _ entries: [OutlineEntry], on page: PDFPage, in lines: inout [TextLine]
    ) -> [OutlineEntry] {
        guard !entries.isEmpty, let text = page.string else { return entries }

        // Use the plain print, without Markdown emphasis.
        let keys = text.components(separatedBy: "\n").map(outlineKey).filter { !$0.isEmpty }
        guard keys.count == lines.count else { return entries }

        var pending = Dictionary(grouping: entries.indices.reversed()) { outlineKey(entries[$0].title) }
        lazy var exact = Set(keys)
        var placed: [Int: Int] = [:]
        var layout = Layout(page: page, count: lines.count, known: [])
        /// A shadow repeats a line almost exactly on top of itself. The
        /// second drawing can follow each line or the title as a whole.
        func overprinted(_ index: Int, from start: Int) -> Bool {
            guard let original = keys[start..<index].firstIndex(of: keys[index]),
                  let a = layout.box(original), let b = layout.box(index) else { return false }
            let shared = a.intersection(b)
            return shared.width > 0.9 * max(a.width, b.width) && shared.height > 0.9 * max(a.height, b.height)
        }

        var start = 0
        while start < lines.count && !pending.isEmpty {
            // Try a whole line first. A narrow column can wrap a title
            // over four lines. Bound the work even for a very long outline.
            var key = ""
            var end = start
            let limit = min(lines.count, start + 4)
            for index in start..<limit {
                if index > start && overprinted(index, from: start) { continue }
                if index > start { key += " " }
                key += keys[index]
                // The section number can stand on its own line with no
                // space after its dot in the outline. Never join decimals.
                if index > start, keys[start].last == ".", keys[start + 1].first?.isLetter == true,
                   pending[key] == nil {
                    let closed = keys[start] + keys[(start + 1)...index].joined(separator: " ")
                    if pending[closed] != nil { key = closed }
                }
                // Different sizes on one row can come out right half first.
                // Require the full title and a small gap on that same row.
                if index == start + 1, pending[key] == nil {
                    let swapped = keys[index] + " " + keys[start]
                    if pending[swapped] != nil, let left = layout.box(index), let right = layout.box(start),
                       max(left.minY, right.minY) < min(left.maxY, right.maxY),
                       left.maxX <= right.minX, right.minX - left.maxX < min(left.height, right.height) {
                        key = swapped
                    }
                }
                // The outline may omit a section number printed with the
                // title. A number on its own line could be a page number.
                var prefix = ""
                if index == start, key.first?.isNumber == true, pending[key] == nil,
                   let space = key.firstIndex(of: " ") {
                    let number = key[..<space]
                    let title = String(key[key.index(after: space)...])
                    // Prefer an exact line elsewhere on the page. A
                    // quantity such as "4 Orders" can precede "Orders".
                    if pending[title] != nil, !exact.contains(title),
                       sectionDepth(number.last == "." ? number.dropLast() : number) != nil {
                        prefix = String(key[...space])
                        key = title
                    }
                }
                guard let match = pending[key]?.popLast() else { continue }
                if pending[key]?.isEmpty == true { pending[key] = nil }
                let entry = entries[match]
                lines[start].text = prefix + entry.printedTitle
                lines[start].headingLevel = min(6, entry.level + 1)
                end = index
                while end + 1 < limit && overprinted(end + 1, from: start) { end += 1 }
                lines[start].followingLines = end - start
                placed[match] = start
                break
            }
            start = end + 1
        }
        // A bookmark without a printed title belongs after its predecessor.
        // Only the ones before the first match belong at the page's head.
        var leading: [OutlineEntry] = []
        var preceding: Int?
        for (index, entry) in entries.enumerated() {
            if let match = placed[index] {
                preceding = match
            } else if let preceding {
                lines[preceding].followingHeadings += "\n\n\n" + entry.heading
            } else {
                leading.append(entry)
            }
        }
        return leading
    }

    /// A destination without a matching printed title still belongs in
    /// navigation, at the top of its page. Keep the blank before its marker
    /// that a page retained from a scan also has (B225).
    private static func addingHeadings(_ entries: [OutlineEntry], to text: String) -> String {
        guard !entries.isEmpty, !text.isEmpty else { return text }
        var body = text
        var blocks: [String] = []
        for entry in entries {
            blocks.append("\n" + entry.heading)
            body = removeHeadingDuplicate(entry.title, from: body)
        }
        body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty { blocks.append(body) }
        return blocks.joined(separator: "\n\n")
    }

    /// A missing space at a change of type or a recognized line on a scan
    /// can reveal a title only after the lines are joined. A numbered part may
    /// stand alone before the subtitle that the outline adds after a colon.
    /// A substring such as "I" or "In" is no evidence of a duplicate.
    package static func removeHeadingDuplicate(_ heading: String, from text: String) -> String {
        let key = outlineKey(heading)
        // Scans supply plain words. A printed line has already been
        // protected from the Markdown reader, including its leading sign.
        let printed = outlineKey(literalLine(heading))
        let label = key.prefix(while: { $0 != ":" })
        let words = label.split(separator: " ")
        let numbered = label.count < key.count && words.count >= 2 && words.last.map {
            Int($0) != nil || MarkdownPageMarker.romanNumeralValue($0.uppercased()) != nil
        } == true
        var lines = text.components(separatedBy: "\n")
        if let index = lines.firstIndex(where: {
            // A bookmark can be shorter than every paragraph on its page.
            // Reject an unlike initial before folding the whole paragraph.
            // Use the full comparison for spaces, signs and accented letters.
            if let first = $0.first?.asciiValue, Ascii.isLetter(first) {
                let initial = Ascii.lowercased(first)
                if initial != key.utf8.first && initial != printed.utf8.first { return false }
            }
            let line = outlineKey($0)
            return line == key || line == printed
        }) {
            lines.remove(at: index)
        } else if numbered, lines.first.map(outlineKey) == String(label) {
            lines.removeFirst()
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Metadata

/// Basic metadata extracted from PDF document attributes
package struct PDFMetadata {
    package var title: String
    package var author: String
}

// MARK: - Pictures on Pages

extension PDFTextParser {
    /// The same regions as for recognition, without running it. Nil means
    /// that the page cannot safely be rendered, an empty list that it has
    /// no image large enough to read. A full-page scan with a transcript
    /// already has its words and does not need a second reading.
    fileprivate static func pictureRegions(on page: PDFPage) -> [CGRect]? {
        guard let pdf = page.pageRef, let images = PDFPageImageScanner.checkedImageRects(on: pdf) else { return nil }
        guard !images.isEmpty else { return [] }
        let lines = embeddedLines(of: page, detectsHeadings: false)
        return PDFRecognitionPlan.regions(
            images: images, visibleBounds: visibleBounds(of: page),
            embeddedLines: bounds(of: lines, on: page).compactMap { $0 }, rotation: page.rotation
        )
    }

    /// Tell apart a scanned sheet and a picture on a text page.
    fileprivate static func isScan(_ region: CGRect, on page: PDFPage) -> Bool {
        let visible = visibleBounds(of: page)
        return region.width * region.height >= 0.9 * visible.width * visible.height
            && (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// A PDF picture or a page of a picture file has no independent file.
/// Only a request for its bytes renders it. The original file and the
/// page's region in reading order identify it on both devices.
package struct RenderedPictures: PagePictureSource {
    private enum Pages {
        case pdf(PDFDocument)
        case image(PageImageSource)
    }
    private let pages: Pages
    package let renderingSourceDigest: String?
    package let pageCount: Int

    /// Open without recognition and hash the original in bounded chunks.
    /// A carried iWork preview never needs a temporary file.
    package init(at url: URL, format: BookFormat, preview: Data? = nil) throws {
        if format == .pdf {
            let document = if let preview { PDFDocument(data: preview) } else { UnlockedSources.openPDF(at: url) }
            guard let pdf = document else { throw PDFParserError.cannotOpenPDF }
            guard !pdf.isLocked else { throw PDFParserError.passwordProtected }
            pages = .pdf(pdf)
            pageCount = pdf.pageCount
        } else {
            let source = try PageImageSource(url: url)
            pages = .image(source)
            pageCount = source.pageIndexes.count
        }
        renderingSourceDigest = try FileDigest.sha256(of: url)
    }

    /// A name for a refused page lets the command report it too.
    package func names(onPage number: Int, hasText: Bool) -> [String] {
        guard number > 0, number <= pageCount else { return [] }
        let name = "#page-\(number)"
        switch pages {
        case .image: return hasText ? [] : [name]
        case .pdf(let pdf):
            guard let page = pdf.page(at: number - 1), let regions = PDFTextParser.pictureRegions(on: page)
            else { return [name] }
            return regions.enumerated().compactMap { index, region in
                hasText && PDFTextParser.isScan(region, on: page) ? nil : "\(name)-\(index + 1)"
            }
        }
    }

    /// Never trust coordinates from the Markdown. Resolve the page and
    /// region again and bound the bitmap to four million pixels.
    package func bytes(atPath path: String) -> Data? {
        guard path.utf8.count < 48 else { return nil }
        let parts = path.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.first == "#page", let key = parts.dropFirst().first, let number = Int(key),
              number > 0, number <= pageCount else { return nil }
        let image: CGImage
        switch pages {
        case .pdf(let pdf):
            guard parts.count == 3, let last = parts.last, let region = Int(last), region > 0,
                  let page = pdf.page(at: number - 1), let pdfPage = page.pageRef,
                  let regions = PDFTextParser.pictureRegions(on: page), region <= regions.count,
                  let drawing = PDFRegionRendering(page: pdfPage, region: regions[region - 1], maximumSide: 2_000)
            else { return nil }
            image = drawing.image
        case .image(let source):
            guard parts.count == 2, let page = try? source.decodedPage(
                at: source.pageIndexes[number - 1], within: .phone, forDescription: true
            ) else { return nil }
            image = page.image
        }
        return PageImageDecoding.png(image)
    }
}
