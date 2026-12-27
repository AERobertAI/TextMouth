import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Book Information says how many pictures a book has, and how many of them
/// have no description (FR62): the words, where the count comes from, when
/// there is none, and that a book as it is imported holds the notes it counts.
@MainActor
final class BookPictureCountTests: XCTestCase {
    /// A book of `format` in a package of its own, with `text` as its stored
    /// text, read by its format's reader of now or by `reader`.
    private func book(_ format: BookFormat, text: String, readBy reader: String? = nil) throws -> Book {
        try TextMouthPaths.ensureDirectoryStructure()
        let name = "BookPictureCount-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        var book = Book(
            title: "Moorings", format: format, filePath: package.appendingPathComponent("source").path, md5Hash: "", tmbDirectoryName: name
        )
        book.pageReaderVersion = reader ?? PageReaderVersions.current(for: format)
        try Data(text.utf8).write(to: TextMouthPaths.contentMarkdownPath(in: package))
        return book
    }

    /// `markdown` with its notes, in the words the app writes.
    private func noted(_ markdown: String) -> String {
        PictureMarkdown.notingUndescribed(markdown, words: PictureWording.noDescription(ofPictures:)).markdown
    }

    // MARK: - The Words

    /// The row's value names both numbers, and there is none without a picture.
    func testTheWordsOfTheCount() {
        XCTAssertEqual(PictureWording.countRow, "Pictures")
        XCTAssertEqual(PictureWording.count(all: 1_200, undescribed: 3), "1,200, 3 without a description")
        XCTAssertEqual(PictureWording.count(all: 12, undescribed: 0), "12, none without a description")
        XCTAssertNil(PictureWording.count(all: 0, undescribed: 0))
        XCTAssertEqual(PictureWording.noDescription(ofPictures: 1), PictureWording.noDescription)
        XCTAssertEqual(PictureWording.noDescription(ofPictures: 4), "4 images, no descriptions.")
    }

    // MARK: - The Count

    /// The count is of the stored text: described pictures, and those the
    /// notes stand for. A book without pictures has none, and a text that can't
    /// tell gives none: one of a format whose reader leaves some pictures out,
    /// and one from a reader before the notes.
    func testTheCountIsReadFromTheStoredText() async throws {
        let text = noted("![Pier](<p.png>)\n\n![](<a.png>)![](<b.png>)\n\nWords.")
        let lines: [(Book, String?)] = [
            (try book(.epub, text: text), "3, 2 without a description"),
            (try book(.docx, text: "![Pier](<>)"), "1, none without a description"),
            (try book(.slides, text: text), "3, 2 without a description"),
            (try book(.epub, text: "Words."), nil),
            (try book(.markdown, text: text), nil),
            (try book(.rtfd, text: text), "3, 2 without a description"),
            (try book(.epub, text: text, readBy: "1.0.0"), nil),
            (try book(.fictionBook, text: text), "3, 2 without a description"),
            (try book(.fictionBook, text: "![Pier](<p.png>) ![](<a.png>)"), nil),
        ]
        for (book, line) in lines {
            let counted = await BookPictureCount.line(for: book)
            XCTAssertEqual(counted, line, "\(book.format.rawValue), \(book.pageReaderVersion ?? "no reader")")
        }
    }

    /// A picture that Describe Pictures looked at and found nothing to say of
    /// has no description, whatever words stand at it.
    func testAPictureTheComputerFoundNothingInHasNoDescription() async throws {
        let digest = String(repeating: "a", count: 64)
        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: PictureWording.noDescription))
        let book = try book(.epub, text: "![\(MarkdownLiteral.escaped(PictureWording.noDescription))](<a.png>)\(marker.markdown)")
        let before = await BookPictureCount.line(for: book)
        XCTAssertEqual(before, "1, none without a description")

        try PictureDescriptionStore.write(
            PictureDescriptionRecord(pictures: [PictureDescription(digest: digest, text: "", createdAt: Date(timeIntervalSince1970: 0))]),
            into: book.tmbDirectory
        )
        let after = await BookPictureCount.line(for: book)
        XCTAssertEqual(after, "1, 1 without a description")
    }

    // MARK: - A Book as It Is Read

    /// A web page's text has the note as it is written, and says so to a read
    /// for its pages alone: one without them gives the text of before, which
    /// the launch compares. The chapters it opens to hold the note's words.
    func testAWebPagesTextHasItsNotes() throws {
        var book = try book(.html, text: "")
        let page = "<html><body><h1>Moorings</h1><p>One.</p><p><img src=\"a.png\"></p><p><img src=\"b.png\" alt=\"\"></p><p>Two.</p></body></html>"
        try Data(page.utf8).write(to: book.bookFileURL)

        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))

        let stored = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        XCTAssertTrue(stored.contains(noted("![](<a.png>)")), stored)
        XCTAssertTrue(stored.contains("![](<b.png>)"), stored)
        let words = try MarkdownCacheService.loadFromCache(for: book).chapters.map(\.text).joined(separator: "\n\n")
        XCTAssertEqual(words.components(separatedBy: PictureWording.noDescription).count, 2, words)
        let plain = try XCTUnwrap(MarkdownCacheService.extractedMarkdown(for: book, includesPages: false))
        XCTAssertTrue(plain.contains("![](<a.png>)"), plain)
        XCTAssertFalse(plain.contains("picture:"), plain)
    }

    /// An EPUB whose chapters have folders of their own names each chapter's
    /// first figure alike: each says that it has no description. The ornament
    /// that every chapter shows says nothing, whatever its address is.
    func testAnEPUBsPicturesAreToldByTheirFiles() throws {
        var book = try book(.epub, text: "")
        let folders = ["", "one/", "two/", "three/"]
        let chapters = folders.enumerated().map { number, folder in
            let up = folder.isEmpty ? "" : "../"
            return IntegrationEPUBChapter(
                fileName: "\(folder)chapter.xhtml",
                body: "<h1>Mooring \(number)</h1><p>Words.</p><p><img src=\"fig1.png\"/></p><p>More.</p><p><img src=\"\(up)leaf.png\"/></p>"
            )
        }
        try IntegrationEPUB.write(
            title: "Moorings", chapters: chapters,
            contents: chapters.enumerated().map { IntegrationTOCEntry(label: "Mooring \($0)", target: $1.fileName) }, to: book.bookFileURL
        )

        XCTAssertNotNil(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))

        let stored = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        let pictures = PictureMarkdown.images(in: stored)
        XCTAssertEqual(pictures.filter { $0.destination == "fig1.png" }.map(\.hasAlternativeText), [true, true, true, true], stored)
        XCTAssertEqual(pictures.filter { $0.destination.hasSuffix("leaf.png") }.map(\.hasAlternativeText), [false, false, false, false], stored)
        let words = try MarkdownCacheService.loadFromCache(for: book).chapters.map(\.text)
        XCTAssertEqual(words.filter { $0.contains(PictureWording.noDescription) }.count, 4, "\(words)")
    }

    /// The note is spoken under the setting's first choice alone, without the
    /// sound that a description starts with: there is none.
    func testTheNoteIsSpokenWithoutTheSound() throws {
        let chapter = try MarkdownDocParser.parseChapter(markdown: noted("One.\n\n![](<a.png>)\n\nTwo."), title: "", includeNavigationHeadings: true)
        for (reading, spoken) in [
            (PictureReading.all, "One.\n\n\(PictureWording.noDescription)\n\nTwo."), (.authorOnly, "One.\n\n\n\nTwo."), (.none, "One.\n\n\n\nTwo."),
        ] {
            let speech = ChapterSpeechInputs(
                chapterIndex: 0, text: chapter.text, chapterHeadings: [], bookSkippedHeadingIDs: [], pictures: chapter.pictures,
                pictureReading: reading,
                repeatedSymbolRule: RepeatedSymbolRule(
                    style: .repeatEach, threshold: SettingsPolicy.repeatedSymbolThreshold.defaultValue,
                    symbols: SettingsPolicy.repeatedSymbolSet.defaultValue
                ),
                punctuationPauseLevel: 0, substitutions: .none
            ).prepare()
            XCTAssertEqual(speech.text, spoken, reading.rawValue)
            XCTAssertEqual(PictureNoteMark.places(of: chapter.pictures, in: chapter.text, under: reading), [], reading.rawValue)
        }
    }

    // MARK: - The Row

    /// Book Information on the Mac shows the count, whichever sheet the book
    /// has: the one of every text book, and an EPUB's editor.
    func testBothSheetsShowTheCount() throws {
        let text = noted("![Pier](<p.png>)\n\nWords.\n\n![](<a.png>)")
        let count = "2, 1 without a description"
        let page = try book(.html, text: text)
        assertShown(count, in: LibraryBookInfoSheet(book: page, libraryViewModel: LibraryViewModel(initializeServices: false)))
        let epub = try book(.epub, text: text)
        let editor = EPUBMetadataEditor(metadata: epub.storedEPUBMetadata, canWriteToFile: true) { _, _, _ in .success(nil) }
        assertShown(count, in: editor.countingPictures(of: epub))
    }

    /// Asserts that `sheet`, once drawn, has the row with `count`.
    private func assertShown(_ count: String, in sheet: some View, line: UInt = #line) {
        withHostedView(sheet, size: NSSize(width: 450, height: 640), until: { self.clientDump(in: $0).contains(count) }) { hosting in
            let dump = clientDump(in: hosting)
            XCTAssertTrue(dump.contains(count), dump, line: line)
            XCTAssertTrue(dump.contains(PictureWording.countRow), dump, line: line)
        }
    }
}
