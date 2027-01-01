import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Building the Package (FMT28)

/// One file of an EPUB's package that is a document of the book: where it is
/// in the ZIP and in the package document.
package struct EPUBChapterFile {
    /// The file's name, inside the package's folder.
    package var name: String
    /// EPUB 3 declares MathML per file, even when a chapter was split.
    var hasMathML = false
}

/// What the words at a book's pictures are to a person who cannot see them,
/// for the package's accessibility metadata.
package enum EPUBPictureText: Equatable, Sendable {
    /// The book has no pictures.
    case noPictures
    /// Every picture has words that say what it shows, wherever it stands.
    case everyPicture
    /// One picture or more has none: it has no alternative text, or only
    /// TextMouth's word that it found nothing to say
    /// (`ExportPicture.isUndescribed`).
    case notEveryPicture

    /// What the words of `pictureRuns`, the runs of a document that are
    /// pictures, are.
    package init(of pictureRuns: [ExportRun]) {
        guard !pictureRuns.isEmpty else {
            self = .noPictures
            return
        }
        let everyPictureHasWords = pictureRuns.allSatisfy {
            XMLEscaping.hasVisibleText($0.text) && $0.picture?.isUndescribed != true
        }
        self = everyPictureHasWords ? .everyPicture : .notEveryPicture
    }
}

/// Makes one EPUB: adds its files to the ZIP one at a time, and keeps what
/// the navigation document and the package document need to know of them.
/// `EPUBExportWriter` is the one that makes it and checks what it made.
package struct EPUBPackageBuilder {
    /// The folder of the package inside the ZIP.
    package static let packageFolder = "OEBPS"
    /// The name of the package document, inside that folder.
    package static let packageDocumentName = "content.opf"
    /// The name of the navigation document, inside that folder.
    package static let navigationDocumentName = "nav.xhtml"
    /// What an untitled heading, chapter, or page list entry is called where
    /// a name must have words.
    /// It is written in the interface language at the time of the export
    /// (FR34, question 10), like every word this file writes itself.
    package static var untitled: String { BookExportWording.untitled }
    /// The language of the words this file writes itself (the contents'
    /// headings, the accessibility summary), whatever the book's: the
    /// interface language `InterfaceText.line` writes them in at the time of
    /// the export, as a language code. The bundle's would be the one at
    /// launch, though Settings can have changed it since (B429).
    package static var ownLanguage: String {
        InterfaceLanguage.current.language
    }
    /// The attribute that lets each block take its direction from its words:
    /// written on a book whose language is unknown.
    package static let automaticDirection = " dir=\"auto\""

    /// The ZIP the package is added to, which has the export's date and says
    /// whether the export is to stop.
    package private(set) var file: ExportZIPFile
    /// The book being written.
    package let document: ExportDocument
    /// How many bytes of markup a chapter's file holds before it goes on in another.
    package let maximumFileBytes: Int
    /// The book's language, when it is known (`ExportBookDetails.knownLanguage`).
    package let language: String?
    /// Whether the book's language is written from right to left.
    package let isRightToLeft: Bool

    /// The markup of the book's blocks: with the text direction guessed from
    /// the words (`dir="auto"`) when the book names no language, and a link
    /// only where its address is a URL. It knows which pictures could not be
    /// written (`writePictures()`).
    private var markup: XHTMLMarkup
    /// The pictures written, each once, in the order the book shows them first.
    private var pictures: [ExportPicture] = []
    /// The chapter files written so far, in reading order.
    private var files: [EPUBChapterFile] = []
    /// The contents: every heading, chapter, and target, in reading order,
    /// linking its file.
    private var contents: [ExportContentsEntry] = []
    /// The page list: every page, in reading order, linking its file.
    private var pages: [ExportContentsEntry] = []
    /// Whether any chapter holds a heading of the book's own.
    private var hasHeadings = false

    /// A builder that adds `document`'s package to `file`.
    package init(file: ExportZIPFile, document: ExportDocument, maximumFileBytes: Int) {
        self.file = file
        self.document = document
        self.maximumFileBytes = maximumFileBytes
        let language = document.book.knownLanguage
        self.language = language
        isRightToLeft = language.map(ExportTextDirection.isRightToLeft) ?? false
        markup = XHTMLMarkup(
            usesEPUBTypes: true,
            blockAttributes: language == nil ? Self.automaticDirection : "",
            writesEmptyHeadingsAsTargets: true,
            linkAddress: { EPUBLinkAddress.url(from: $0) }
        )
    }

    /// Writes every file of the package: the fixed ones first, then the
    /// pictures, the chapters that show them, and the two documents that list
    /// them all.
    package mutating func writePackage() throws {
        // `mimetype` first and stored; no file before it, no extra field.
        try file.add("mimetype", "application/epub+zip", compressed: false)
        try file.add("META-INF/container.xml", Self.containerDocument())
        try writePictures()
        for chapter in chapters() {
            try writeChapter(chapter)
        }
        // A contents list needs an entry: a book with none (it has no text
        // at all) names itself.
        if contents.isEmpty, let first = files.first {
            contents.append(ExportContentsEntry(level: 1, title: bookName, address: first.name))
        }
        try file.add("\(Self.packageFolder)/\(Self.navigationDocumentName)", navigationDocument())
        try file.add("\(Self.packageFolder)/\(Self.packageDocumentName)", packageDocument())
    }

    /// Adds the file of each of the book's pictures, read from the book only
    /// now and let go before the next, so a book of many pictures is never in
    /// memory together. They are stored: a picture's file is compressed
    /// already.
    ///
    /// A picture that was found when the book was read and can't be read now,
    /// since the book's file went away or changed meanwhile, never costs the
    /// book its other pictures or its words: the chapters, written after this,
    /// have its alternative text in its place.
    private mutating func writePictures() throws {
        try Self.readPictures(in: document.pictureRuns, cancellation: file.cancellation) { picture, bytes in
            guard let bytes else {
                markup.missingPictures.insert(picture.number)
                return
            }
            try file.add("\(Self.packageFolder)/\(picture.address)", bytes, compressed: false)
            pictures.append(picture)
        }
    }

    /// Read one file per picture, regardless of how many places it has.
    /// The receiver must finish with it before it asks for the next.
    static func readPictures(
        in runs: [ExportRun], cancellation: BookExportCancellation, write: (ExportPicture, Data?) throws -> Void
    ) throws {
        var met = Set<Int>()
        for run in runs {
            guard let picture = run.picture, met.insert(picture.number).inserted else { continue }
            try cancellation.checkCancelled()
            // Drain bridged image and ZIP buffers before the next load,
            // even when the export runs in one long background task.
            try autoreleasepool { try write(picture, picture.bytes()) }
        }
    }

    /// The book's name as the contents and the documents give it.
    private var bookName: String {
        Self.name(document.book.title) ?? Self.untitled
    }

    // MARK: Chapters

    /// A chapter of the book: its title and its blocks.
    private struct Chapter {
        var title: String
        var blocks: ArraySlice<ExportBlock>
        /// The titles of the chapters before it that held nothing but the
        /// starts of pages, which it took in so the pages land at its words.
        var absorbedTitles: [String] = []
    }

    /// Whether `block` is the start of a page.
    private static func isPage(_ block: ExportBlock) -> Bool {
        if case .pageBreak = block { return true }
        return false
    }

    /// Whether `block` has nothing to read: the start of a page, or pictures
    /// with no words.
    private static func isWordless(_ block: ExportBlock) -> Bool {
        isPage(block) || block.holdsOnlyPictures
    }

    /// The document's chapters in order, each with the blocks between its
    /// start and the next. A document that names none is one chapter, and a
    /// chapter with no block is left out: it has nothing to read. A chapter of
    /// nothing but the starts of pages joins the chapter after it (a file of
    /// only pages has no words, which the reader takes as a blank chapter and
    /// drops with its pages), or the one before it at the end. A book with no
    /// text at all is still one (empty) chapter, so the package has a spine.
    private func chapters() -> [Chapter] {
        let blocks = document.blocks
        let starts = document.chapterStarts.isEmpty
            ? [ExportChapterStart(blockIndex: 0, title: "")]
            : document.chapterStarts
        var result: [Chapter] = []
        var pendingLower: Int?
        var pendingTitles: [String] = []
        for (index, start) in starts.enumerated() {
            let lower = min(max(start.blockIndex, 0), blocks.count)
            let upper = index + 1 < starts.count ? min(max(starts[index + 1].blockIndex, lower), blocks.count) : blocks.count
            guard lower < upper else { continue }
            if blocks[lower..<upper].allSatisfy(Self.isPage) {
                pendingLower = pendingLower ?? lower
                pendingTitles.append(start.title)
                continue
            }
            result.append(Chapter(
                title: start.title, blocks: blocks[(pendingLower ?? lower)..<upper], absorbedTitles: pendingTitles
            ))
            pendingLower = nil
            pendingTitles = []
        }
        if let lower = pendingLower {
            if let last = result.indices.last {
                result[last].blocks = blocks[result[last].blocks.startIndex..<blocks.count]
            } else {
                result.append(Chapter(title: pendingTitles.first ?? "", blocks: blocks[lower..<blocks.count],
                                      absorbedTitles: Array(pendingTitles.dropFirst())))
            }
        }
        return result.isEmpty ? [Chapter(title: "", blocks: [])] : result
    }

    /// How many times `maximumFileBytes` a file may grow while no heading
    /// comes to end it at.
    private static let hardLimitFactor = 4

    /// The name of the next chapter file.
    private var nextFileName: String {
        "chapter-\(files.count + 1).xhtml"
    }

    /// Writes `chapter` as one file, or more when it passes
    /// `maximumFileBytes`. A file is ended after the block that passes the
    /// limit when a heading comes next (past the starts of pages, which then
    /// begin the next file), so a heading begins each file that follows (the
    /// reader gives a file that begins with other text an entry of its own);
    /// a chapter with no heading to end a file at goes on until
    /// `hardLimitFactor` times the limit.
    ///
    /// The contents get an entry for a chapter that does not open at a heading
    /// or a target: the chapter's title, or the book's, linking its first
    /// file (S7), so the opening words can be reached from the contents; and
    /// one for each chapter of only pages that this one took in. A chapter
    /// with nothing to read, only pictures, is there by its title or not at
    /// all.
    private mutating func writeChapter(_ chapter: Chapter) throws {
        let all = Array(chapter.blocks)
        if !all.isEmpty {
            for title in chapter.absorbedTitles {
                if let name = Self.name(title) {
                    contents.append(ExportContentsEntry(level: 1, title: name, address: nextFileName))
                }
            }
            let spareName = all.allSatisfy(Self.isWordless) ? nil : bookName
            if !Self.opensAtAPlace(all), let name = Self.name(chapter.title) ?? spareName {
                contents.append(ExportContentsEntry(level: 1, title: name, address: nextFileName))
            }
        }

        var lines: [String] = []
        var byteCount = 0
        // What the lines so far hold, for the contents and the page list.
        var items: [ExportContentsItem] = []
        var pageBreaks: [ExportPageBreak] = []

        let following = Self.followingText(in: chapter.blocks)
        for (offset, block) in chapter.blocks.enumerated() {
            try file.cancellation.checkCancelled()
            let blockLines = markup.blockLines(block)
            lines += blockLines
            byteCount += blockLines.reduce(0) { $0 + $1.utf8.count + 1 }
            items += ExportBlock.contentsItems(in: [block])
            pageBreaks += ExportBlock.pageBreaks(in: [block])
            let upcoming = following[offset]
            let mustEnd = byteCount >= maximumFileBytes * Self.hardLimitFactor
            // Not after a start of a page that a heading's page follows: the
            // file ends before the pages, so they begin the next one.
            let endsAtHeading = byteCount >= maximumFileBytes && upcoming == .heading && !Self.isPage(block)
            if upcoming != .nothing, endsAtHeading || mustEnd {
                try writeChapterFile(titled: chapter.title, lines: lines, items: items, pages: pageBreaks)
                lines = []
                byteCount = 0
                items = []
                pageBreaks = []
            }
        }
        try writeChapterFile(titled: chapter.title, lines: lines, items: items, pages: pageBreaks)
    }

    /// Whether the first block of `blocks` that has something to read is a
    /// heading or a target: the chapter opens at a place the contents link.
    private static func opensAtAPlace(_ blocks: [ExportBlock]) -> Bool {
        switch blocks.first(where: { !isWordless($0) }) {
        case .heading?, .navigationTarget?: return true
        default: return false
        }
    }

    /// What comes after a block, past the starts of pages.
    private enum Following {
        /// Nothing but, at most, starts of pages.
        case nothing
        /// A heading.
        case heading
        /// Any other text.
        case other
    }

    /// For each block of `blocks`, what follows it past the starts of pages,
    /// found in one pass from the end so a long run of pages costs nothing
    /// more than any other run.
    private static func followingText(in blocks: ArraySlice<ExportBlock>) -> [Following] {
        var result = [Following](repeating: .nothing, count: blocks.count)
        var next = Following.nothing
        for (index, block) in blocks.enumerated().reversed() {
            result[index] = next
            switch block {
            case .pageBreak: break
            case .heading: next = .heading
            default: next = .other
            }
        }
        return result
    }

    /// Writes one file of `lines`, and notes its contents and pages for the
    /// navigation document.
    private mutating func writeChapterFile(
        titled title: String,
        lines: [String],
        items: [ExportContentsItem],
        pages pageBreaks: [ExportPageBreak]
    ) throws {
        let name = nextFileName
        let text = Self.xhtmlDocument(
            title: Self.name(title) ?? bookName,
            language: language,
            isRightToLeft: isRightToLeft,
            body: lines
        )
        try file.add("\(Self.packageFolder)/\(name)", text)
        // Only generated markup has an unescaped opening math tag here.
        files.append(EPUBChapterFile(name: name, hasMathML: text.contains("<math ")))
        if items.contains(where: \.isHeading) { hasHeadings = true }
        contents += items.map {
            ExportContentsEntry(level: $0.level, title: Self.name($0.text) ?? Self.untitled, address: "\(name)#\($0.id)")
        }
        // A page whose label has no word is the page's number among the pages.
        let before = pages.count
        pages += pageBreaks.enumerated().map { offset, page in
            ExportContentsEntry(
                level: 1, title: Self.name(page.label) ?? String(before + offset + 1), address: "\(name)#\(page.id)"
            )
        }
    }

    // MARK: Documents

    /// The XHTML document that holds `body` (lines of markup), titled
    /// `title`, in `language` when the book names one: with `lang` and
    /// `xml:lang`, which EPUB's XHTML and HTML's readers read respectively,
    /// and `dir="rtl"` for a language written from right to left.
    /// Reading systems read XML, so the declaration and the namespaces are
    /// there; `epub` is what `epub:type` needs.
    private static func xhtmlDocument(title: String, language: String?, isRightToLeft: Bool, body: [String]) -> String {
        var lines = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>", // l10n: no (EPUB file syntax)
            "<!DOCTYPE html>", // l10n: no (EPUB file syntax)
        ]
        var root = "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\""
        if let language {
            let escaped = XMLEscaping.attribute(language)
            root += " lang=\"\(escaped)\" xml:lang=\"\(escaped)\""
        }
        if isRightToLeft {
            root += " dir=\"rtl\""
        }
        lines.append(root + ">")
        lines.append("<head>")
        lines.append("<title>\(XMLEscaping.text(title))</title>")
        lines.append("</head>")
        lines.append("<body>")
        lines += body
        lines.append("</body>")
        lines.append("</html>")
        return lines.joined(separator: "\n") + "\n"
    }

    /// `META-INF/container.xml`: where the package document is.
    private static func containerDocument() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles>
        <rootfile full-path="\(packageFolder)/\(packageDocumentName)" media-type="application/oebps-package+xml"/>
        </rootfiles>
        </container>

        """ // l10n: no (EPUB file syntax)
    }

    /// The navigation document: the contents nested by level, and the page
    /// list when the book has pages. The page list is `hidden`, as EPUB
    /// intends: it is for the reading system's page navigation, not for the
    /// page. The headings of the two lists are in the interface language of the
    /// export (this file's own words, marked with that language); their
    /// entries are the book's.
    private func navigationDocument() -> String {
        let direction = language == nil ? Self.automaticDirection : ""
        let own = "lang=\"\(Self.ownLanguage)\" xml:lang=\"\(Self.ownLanguage)\""
        var body = [
            "<nav epub:type=\"toc\" role=\"doc-toc\" id=\"toc\"\(direction)>", // l10n: no (EPUB file syntax)
            "<h1 \(own)>\(XMLEscaping.text(BookExportWording.contentsHeading))</h1>",
        ]
        body += ExportContentsList.lines(of: contents)
        body.append("</nav>")
        if !pages.isEmpty {
            body.append("<nav epub:type=\"page-list\" role=\"doc-pagelist\" id=\"page-list\" hidden=\"hidden\"\(direction)>") // l10n: no (EPUB file syntax)
            body.append("<h1 \(own)>\(XMLEscaping.text(BookExportWording.pagesHeading))</h1>")
            body += Self.pageListLines(of: pages)
            body.append("</nav>")
        }
        return Self.xhtmlDocument(title: bookName, language: language, isRightToLeft: isRightToLeft, body: body)
    }

    /// The page list's `<ol>`: one flat item for each page, linking its
    /// target and named by its label.
    private static func pageListLines(of pages: [ExportContentsEntry]) -> [String] {
        ["<ol>"]
            + pages.map { "<li><a href=\"\(XMLEscaping.attribute($0.address))\">\(XMLEscaping.text($0.title))</a></li>" }
            + ["</ol>"]
    }

    /// The package document: the metadata, the manifest of every file, and
    /// the spine in reading order.
    ///
    /// The accessibility metadata says only what is true of the file:
    /// - the text is the only way in (`accessMode` and `accessModeSufficient`
    ///   are textual), with no image, sound, or flashing (`accessibilityHazard`
    ///   none);
    /// - for a book with pictures, that there is something to see
    ///   (`accessMode` visual too); that its text is enough, and
    ///   `alternativeText`, only when every picture's words say what it shows;
    ///   and that nothing flashes only when every picture is sure to be still
    ///   (`ExportPicture.isStill`), "unknown" otherwise;
    /// - `tableOfContents` and `readingOrder` always (the navigation document
    ///   and the spine), `structuralNavigation` only when the book has
    ///   headings, `pageNavigation` and `pageBreakMarkers` only when it has
    ///   pages;
    /// - no claim of conformance to any standard, because nothing here
    ///   checks the book against one.
    private func packageDocument() -> String {
        let book = document.book
        // The book's language where it names one; "und", which is how a
        // language tag says "undetermined", where it does not. The chapters
        // then carry no `lang`, rather than a language they may not be in.
        let languageTag = XMLEscaping.attribute(language ?? "und")
        var features = ["tableOfContents", "readingOrder"]
        if hasHeadings { features.append("structuralNavigation") }
        if !pages.isEmpty { features += ["pageNavigation", "pageBreakMarkers"] }
        let pictureText = EPUBPictureText(of: document.pictureRuns.filter { markup.picture(of: $0) != nil })
        if pictureText == .everyPicture { features.append("alternativeText") }
        let accessModes = pictures.isEmpty ? ["textual"] : ["textual", "visual"]
        let sufficientModes = pictureText == .notEveryPicture ? "textual,visual" : "textual" // l10n: no (EPUB metadata)
        let hazard = pictures.allSatisfy(\.isStill) ? "none" : "unknown" // l10n: no (EPUB metadata)
        let summary = Self.accessibilitySummary(
            hasHeadings: hasHeadings, entryCount: contents.count, hasPages: !pages.isEmpty, pictureText: pictureText
        )

        var lines = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>", // l10n: no (EPUB file syntax)
            "<package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\" unique-identifier=\"book-id\">",
            "<metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\">",
            "<dc:identifier id=\"book-id\">\(XMLEscaping.text(EPUBExportWriter.identifier(of: book)))</dc:identifier>",
            "<dc:title>\(XMLEscaping.text(bookName))</dc:title>",
        ]
        // One creator per author lets another reader recover name boundaries.
        for author in book.authors {
            guard let creator = Self.name(author) else { continue }
            lines.append("<dc:creator>\(XMLEscaping.text(creator))</dc:creator>")
        }
        lines.append("<dc:language>\(languageTag)</dc:language>")
        lines += book.publicationLines
        lines += Self.seriesLines(of: book)
        lines.append("<meta property=\"dcterms:modified\">\(EPUBExportWriter.timestamp(file.date))</meta>") // l10n: no (EPUB file syntax)
        lines += accessModes.map { "<meta property=\"schema:accessMode\">\($0)</meta>" } // l10n: no (EPUB file syntax)
        lines.append("<meta property=\"schema:accessModeSufficient\">\(sufficientModes)</meta>") // l10n: no (EPUB file syntax)
        lines += features.map { "<meta property=\"schema:accessibilityFeature\">\($0)</meta>" } // l10n: no (EPUB file syntax)
        lines.append("<meta property=\"schema:accessibilityHazard\">\(hazard)</meta>") // l10n: no (EPUB file syntax)
        lines.append("<meta property=\"schema:accessibilitySummary\" xml:lang=\"\(Self.ownLanguage)\">\(XMLEscaping.text(summary))</meta>") // l10n: no (EPUB file syntax)
        lines.append("</metadata>")

        lines.append("<manifest>")
        lines.append("<item id=\"nav\" href=\"\(Self.navigationDocumentName)\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>")
        for (index, file) in files.enumerated() {
            let property = file.hasMathML ? " properties=\"mathml\"" : ""
            lines.append("<item id=\"chapter-\(index + 1)\" href=\"\(XMLEscaping.attribute(file.name))\" media-type=\"application/xhtml+xml\"\(property)/>")
        }
        lines += pictures.map {
            "<item id=\"picture-\($0.number)\" href=\"\(XMLEscaping.attribute($0.address))\" media-type=\"\($0.kind.mediaType)\"/>" // l10n: no (EPUB file syntax)
        }
        lines.append("</manifest>")
        lines.append(isRightToLeft ? "<spine page-progression-direction=\"rtl\">" : "<spine>") // l10n: no (EPUB file syntax)
        for index in files.indices {
            lines.append("<itemref idref=\"chapter-\(index + 1)\"/>") // l10n: no (EPUB file syntax)
        }
        lines.append("</spine>")
        lines.append("</package>")
        return lines.joined(separator: "\n") + "\n"
    }

    /// The accessibility summary, a plain statement of what the book holds
    /// and does not, for a person choosing whether it suits them. What it says
    /// of the contents follows the entries really written: `entryCount` of
    /// them, and whether any is a heading of the book's own. `pictureText`
    /// says whether there are pictures, and whether each has its words.
    package static func accessibilitySummary(
        hasHeadings: Bool, entryCount: Int, hasPages: Bool, pictureText: EPUBPictureText = .noPictures
    ) -> String {
        // Written into the file for the people who read it, so it follows
        // the interface language of the export (question 10).
        var sentences = [
            pictureText == .noPictures
                // Translators: First sentence of exported EPUB accessibility summary.
                ? InterfaceText.line("epubPackageBuilder.accessibilitySummary.exported", "This book was exported from TextMouth as text only.")
                // Translators: First sentence of exported EPUB accessibility summary (with pictures).
                : InterfaceText.line("epubPackageBuilder.accessibilitySummary.pictures", "This book was exported from TextMouth as text and pictures."),
        ]
        if hasHeadings {
            // Translators: Sentence in exported EPUB accessibility summary.
            sentences.append(InterfaceText.line("epubPackageBuilder.accessibilitySummary.links", "Its headings are real headings, and the contents list links them."))
        } else if entryCount == 1 {
            // Translators: Sentence in exported EPUB accessibility summary.
            sentences.append(InterfaceText.line("epubPackageBuilder.accessibilitySummary.entry", "It has no headings, so the contents list has one entry for the whole book."))
        } else {
            // Translators: Sentence in exported EPUB accessibility summary. %lld: contents list entries.
            sentences.append(InterfaceText.line("epubPackageBuilder.accessibilitySummary.chapters", "It has no headings, so the contents list has \(number: entryCount) entries for its chapters and the places it marks."))
        }
        if hasPages {
            // Translators: Sentence in exported EPUB accessibility summary.
            sentences.append(InterfaceText.line("epubPackageBuilder.accessibilitySummary.marked", "It has a page list, and the start of each page is marked in the text."))
        }
        switch pictureText {
        case .noPictures:
            // Translators: Last sentence of exported EPUB accessibility summary.
            sentences.append(InterfaceText.line("epubPackageBuilder.accessibilitySummary.noMedia", "It has no pictures, sound, or video, and the text of a picture's description is kept as text."))
        case .everyPicture:
            // Translators: End of exported EPUB accessibility summary (with pictures). Alternative text describes a picture.
            sentences.append(InterfaceText.line("epubPackageBuilder.accessibilitySummary.allHave", "Every picture has alternative text. The book has no sound or video."))
        case .notEveryPicture:
            // Translators: End of exported EPUB accessibility summary (with pictures). Alternative text describes a picture.
            sentences.append(InterfaceText.line("epubPackageBuilder.accessibilitySummary.someLack", "Not every picture has alternative text. The book has no sound or video."))
        }
        return SentenceWording.joined(sentences)
    }

    /// The metadata that names `book`'s series and its number there (EPUB
    /// 3.3, D.3), as TextMouth and other readers read them (FU100); none for a
    /// book of no series. A number that `group-position` can't hold, such as
    /// "1-3", is left out: it takes digits with points between them.
    private static func seriesLines(of book: ExportBookDetails) -> [String] {
        guard let series = book.series.flatMap(name) else { return [] }
        var lines = [
            "<meta property=\"belongs-to-collection\" id=\"series\">\(XMLEscaping.text(series))</meta>", // l10n: no (EPUB file syntax)
            "<meta refines=\"#series\" property=\"collection-type\">series</meta>", // l10n: no (EPUB file syntax)
        ]
        if let number = book.seriesNumber, number.wholeMatch(of: /[0-9]+(\.[0-9]+)*/) != nil {
            lines.append("<meta refines=\"#series\" property=\"group-position\">\(number)</meta>") // l10n: no (EPUB file syntax)
        }
        return lines
    }

    // MARK: Text

    /// `text` as a name on one line: the characters XML forbids dropped (a
    /// forbidden white space character is a space), each run of white space,
    /// line feeds included, one space, and none at either end; nil when no
    /// word is left, so a name that has no words in the file is never
    /// written empty (nor one of only zero-width characters).
    private static func name(_ text: String) -> String? {
        guard XMLEscaping.hasVisibleText(text) else { return nil }
        let words = XMLEscaping.cleaned(text).split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
