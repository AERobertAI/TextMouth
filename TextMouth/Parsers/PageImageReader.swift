import CoreGraphics
import Foundation
import os
import TextMouthBase

// MARK: - The Recognizer

/// Recognizes the text in a picture of a page. The reader asks it about each
/// page, decoded and flattened; tests supply their own to check what the
/// reader makes of what it finds without depending on Vision.
package protocol PageImageTextRecognizer: Sendable {
    /// The lines of text in `image`, in reading order.
    /// - Throws: `PDFTextRecognitionError.unavailable` when recognition
    ///   cannot run in this process at all, or `.failed` when it failed on
    ///   this picture; `ImportCancelled` when the import was cancelled
    ///   between two readings of it.
    func lines(in image: CGImage) throws -> [RecognizedTextLine]

    /// The lines of text in `image`, the next page of a book whose pages
    /// before it told what `scripts` holds (B224), and with this one tell more.
    /// A recognizer to which every script is alike needs none of it.
    /// - Throws: as `lines(in:)` does.
    func lines(in image: CGImage, scripts: inout PageScripts) throws -> [RecognizedTextLine]
}

extension PageImageTextRecognizer {
    package func lines(in image: CGImage, scripts: inout PageScripts) throws -> [RecognizedTextLine] {
        try lines(in: image)
    }
}

/// Reads a page with Vision's text recognition, exactly as a scanned PDF's
/// page is read (`VisionTextRecognition`), but for Cancel, which stops a
/// picture's reading and not a PDF's (`BookFormat.stopsAtCancelWhileReadingText`).
package struct VisionPageImageTextRecognizer: PageImageTextRecognizer {
    package func lines(in image: CGImage) throws -> [RecognizedTextLine] {
        var scripts = PageScripts()
        return try lines(in: image, scripts: &scripts)
    }

    package func lines(in image: CGImage, scripts: inout PageScripts) throws -> [RecognizedTextLine] {
        try VisionTextRecognition.lines(in: image, scripts: &scripts, checkCancellation: ImportCancellation.throwIfCancelled)
    }
}

// MARK: - Where the Pages Come From

/// The pages of a book of pictures, decoded one at a time: a picture file's
/// own (`PageImageFilePages`), or a comic book archive's pictures
/// (`PageImageArchive`).
package protocol PageImageBook {
    /// What the book is, as its sentences name it.
    var subject: PageImageWording.Subject { get }
    /// How many pages it has, at least one.
    var pageCount: Int { get }
    /// The side a comic's panels are read from; nil for a book that is no
    /// comic.
    var comicDirection: ComicPage.Direction? { get }
    /// The title of page `index`'s chapter (from 0) in a book of several
    /// pages.
    func title(ofPage index: Int) -> String
    /// The picture of page `index` (from 0), decoded and upright.
    /// - Throws: `PageImageError` for a page that cannot be read.
    func decodedPage(at index: Int) throws -> DecodedPage
}

/// The pages of a picture file: every page of a TIFF, or the one picture of
/// a PNG, JPEG, or HEIC file, each titled by its number.
package struct PageImageFilePages: PageImageBook {
    /// The picture, its pages listed and nothing decoded yet.
    package let source: PageImageSource

    /// The pages of the picture file at `url`.
    /// - Throws: `PageImageError` when it is no picture TextMouth reads.
    package init(url: URL) throws {
        source = try PageImageSource(url: url)
    }

    package var subject: PageImageWording.Subject { .picture }
    package var pageCount: Int { source.pageIndexes.count }
    package var comicDirection: ComicPage.Direction? { nil }

    package func title(ofPage index: Int) -> String {
        PageImageWording.pageTitle(index + 1)
    }

    package func decodedPage(at index: Int) throws -> DecodedPage {
        try source.decodedPage(at: source.pageIndexes[index])
    }
}

// MARK: - The Reader

/// Reads pictures of pages (FMT34): a PNG, JPEG, HEIC, or TIFF picture, a
/// chapter for each page of a TIFF of several, and a comic book archive, its
/// pictures in order. Each page is decoded within `PageImageDecoding`'s
/// limits and read by text recognition, the same as a scanned PDF's
/// (`VisionTextRecognition`). Every page is a page of the book, its marker
/// written as a PDF's is.
///
/// A page takes up to seconds, so the import running on this thread is
/// told how many pages are read (`ImportPageProgress`), and its Cancel
/// stops the reading before the next page, or before the lost lines of one
/// are read again (`ImportCancellation`). A page that
/// cannot be read leaves the others to be read, and the report names it, as
/// a PDF's report names the pages OCR could not run on.
package enum PageImageReader {
    /// A book of pictures' Markdown and the report of how each page was read.
    package struct Extraction {
        /// The book's content.md.
        package var markdown: String
        /// The content.md with this reading's own text on every page, when
        /// `markdown` keeps the text the book had on some (B225); nil when the
        /// two are the same.
        package var wholeMarkdown: String?
        /// How each page was read, and those that could not be
        /// (`PDFExtractionDiagnostics`, which a PDF's pages share).
        package var report: ExtractionReport
    }

    /// The recognizer `extract(from:format:)` reads pages with when its caller
    /// names none, as imports and cache rebuilds do: Vision's in the app; nil
    /// when text recognition is not available. Tests replace it, and put it
    /// back, to see how a book is read without depending on Vision.
    package static var defaultRecognizer: (any PageImageTextRecognizer)? {
        get { defaultRecognizerStore.withLock { $0 } }
        set { defaultRecognizerStore.withLock { $0 = newValue } }
    }

    /// Holds `defaultRecognizer` under a lock, since readings on any thread
    /// read it.
    private static let defaultRecognizerStore = OSAllocatedUnfairLock<(any PageImageTextRecognizer)?>(
        initialState: VisionPageImageTextRecognizer()
    )

    /// What text recognition says when there is no recognizer to ask, as a
    /// PDF's reading says it.
    package static let recognitionNotAvailable = "text recognition is not available" // l10n: no (a parser's damage reason: finishes a page's reason, inside the pages' translated warning)

    // MARK: - Reading the Pages

    /// What reading one page came to.
    private enum PageOutcome {
        /// Text recognition ran: the page's paragraphs, none when no text
        /// was found.
        case read([[String]])
        /// The page could not be read, for a reason of its own.
        case unreadable(PageImageError)
        /// Text recognition failed on this page, for `reason`.
        case recognitionFailed(String)
        /// Text recognition cannot run at all, for `reason`.
        case recognitionUnavailable(String)
        /// Text recognition stopped working on this page, for `reason` (B252).
        case recognitionStopped(String)
    }

    /// `book`, read page by page.
    /// - Parameter earlierMarkdown: The content.md the book has, for a book
    ///   that is read again: a page keeps its text there where this reading is
    ///   clearly the poorer (`PageImagePageText.keep(_:)`), and the report
    ///   names it (`PDFExtractionDiagnostics.pagesKeepingEarlierText`).
    package static func extract(
        _ book: any PageImageBook,
        includesPages: Bool,
        recognizer: (any PageImageTextRecognizer)?,
        keeping earlierMarkdown: String? = nil
    ) throws -> Extraction {
        let total = book.pageCount
        var pages: [PageImagePageText] = []
        var diagnoses: [PDFPageDiagnosis] = []
        var firstUnreadable: PageImageError?
        var firstRecognitionFailure: String?
        // Once text recognition proves unavailable, no later page asks it.
        var unavailableReason: String?
        var stops = TextRecognitionStops()
        var scripts = PageScripts()

        try ImportPageProgress.pagesRead(0, of: total)
        for index in 0..<total {
            try ImportCancellation.throwIfCancelled()
            let number = index + 1
            let outcome: PageOutcome
            if let unavailableReason {
                outcome = .recognitionUnavailable(unavailableReason)
            } else {
                // Each page's pictures are large and temporary; draining them
                // page by page keeps a long book's memory flat.
                outcome = try autoreleasepool { try read(pageAt: index, of: book, with: recognizer, scripts: &scripts) }
            }

            var paragraphs: [[String]] = []
            let recognition: PDFPageDiagnosis.Recognition
            switch outcome {
            case .read(let found):
                if !found.isEmpty { stops.wordsWereRead() }
                paragraphs = found
                recognition = found.isEmpty ? .foundNothing : .recognizedText
            case .unreadable(let error):
                firstUnreadable = firstUnreadable ?? error
                recognition = .couldNotRun(error.pageReason)
            case .recognitionFailed(let reason):
                firstRecognitionFailure = firstRecognitionFailure ?? reason
                recognition = .couldNotRun(reason)
            case .recognitionUnavailable(let reason):
                unavailableReason = reason
                recognition = .couldNotRun(reason)
            case .recognitionStopped(let reason):
                stops.pageFailed()
                if stops.isSettled { unavailableReason = reason }
                recognition = .couldNotRun(reason)
            }
            pages.append(PageImagePageText(title: book.title(ofPage: index), paragraphs: paragraphs))
            diagnoses.append(PDFPageDiagnosis(
                pageNumber: number, source: paragraphs.isEmpty ? .none : .recognized, recognition: recognition
            ))
            try ImportPageProgress.pagesRead(number, of: total)
        }

        var diagnostics = PDFExtractionDiagnostics(
            pages: diagnoses, ocrUnavailableReason: unavailableReason, medium: .pictures, recognitionStop: stops.stop
        )
        if earlierMarkdown != nil {
            try diagnostics.checkLastPageStop { number in
                let outcome = try autoreleasepool { try read(pageAt: number - 1, of: book, with: recognizer, scripts: &scripts) }
                guard case .read(let words) = outcome else { return false }
                return !words.isEmpty
            }
        }
        guard pages.contains(where: \.hasText) else {
            throw refusal(of: book, diagnostics: diagnostics, firstUnreadable: firstUnreadable,
                          firstRecognitionFailure: firstRecognitionFailure)
        }
        let ownPages = pages
        let earlierTexts = earlierMarkdown.map { PageImageText.pageTexts(in: $0, includingPictures: false) } ?? []
        for index in earlierTexts.indices where earlierTexts.count == total {
            let isUnread = diagnostics.wasLeftByStop(pageAt: index)
            guard let missed = pages[index].keep(earlierTexts[index], isUnread: isUnread) else { continue }
            diagnostics.noteEarlierTextKept(onPageAt: index, missing: missed)
        }
        return Extraction(
            markdown: PageImageText.markdown(of: pages, includesPages: includesPages),
            wholeMarkdown: pages == ownPages ? nil : PageImageText.markdown(of: ownPages, includesPages: includesPages),
            report: ExtractionReport(container: book.subject.container, pdf: diagnostics)
        )
    }

    /// Reads the page at `index` of `book`: decoded, flattened onto white,
    /// and read; read again flattened onto black when nothing was found and
    /// the picture has transparency, where white would hide light print. A
    /// comic's page of panels or balloons has its words in the order of the
    /// story (`ComicPage`), and any other page from its top (`PageImageText`).
    /// `scripts` is what the pages before it told.
    /// - Throws: `ImportCancelled`, and no other error: any other is the
    ///   page's outcome.
    private static func read(
        pageAt index: Int,
        of book: any PageImageBook,
        with recognizer: (any PageImageTextRecognizer)?,
        scripts: inout PageScripts
    ) throws -> PageOutcome {
        do {
            let decoded = try book.decodedPage(at: index)
            guard let recognizer else { return .recognitionUnavailable(recognitionNotAvailable) }
            var picture = try decoded.flattened(onto: .white)
            var lines = try recognizer.lines(in: picture, scripts: &scripts)
            if lines.isEmpty, decoded.hasAlpha {
                picture = try decoded.flattened(onto: .black)
                lines = try recognizer.lines(in: picture, scripts: &scripts)
            }
            let story = book.comicDirection.flatMap { ComicPage.paragraphs(of: lines, on: picture, reading: $0) }
            return .read(story ?? PageImageText.paragraphs(of: lines))
        } catch let cancelled as ImportCancelled {
            throw cancelled
        } catch let error as PageImageError {
            return .unreadable(error)
        } catch PDFTextRecognitionError.unavailable(let reason) {
            return .recognitionUnavailable(reason)
        } catch PDFTextRecognitionError.failed(let reason) {
            return .recognitionFailed(reason)
        } catch PDFTextRecognitionError.stopped(let reason) {
            return .recognitionStopped(reason)
        } catch {
            return .recognitionFailed("text recognition failed: \(error.localizedDescription)") // l10n: no (a parser's damage reason: finishes a page's reason, inside the pages' translated warning)
        }
    }

    /// Why a book on none of whose pages text was found imports nothing, in
    /// the most telling words: text recognition stopped, or could not run; the one
    /// page's own refusal, for a book of one; the pages that could not be
    /// read, when some could not; or that no text was found.
    private static func refusal(
        of book: any PageImageBook,
        diagnostics: PDFExtractionDiagnostics,
        firstUnreadable: PageImageError?,
        firstRecognitionFailure: String?
    ) -> any Error {
        if let stop = diagnostics.recognitionStop { return TextRecognitionStopped(stop) }
        if let reason = diagnostics.ocrUnavailableReason {
            return PageImageError.recognitionUnavailable(book.subject, reason: reason)
        }
        if book.pageCount == 1 {
            if let firstUnreadable { return firstUnreadable }
            if let firstRecognitionFailure { return PageImageError.recognitionUnavailable(book.subject, reason: firstRecognitionFailure) }
        }
        if let problem = diagnostics.problem {
            return PageImageError.noPageReadable(problem)
        }
        return PageImageError.noText(book.subject, pageCount: book.pageCount)
    }
}
