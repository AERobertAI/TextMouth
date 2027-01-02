import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds
@testable import TextMouthParsers

/// A book that reloads by itself from its web address, and whose package is gone, is fetched from there again and keeps the
/// listener's place (B196); a book that may only be on its way somewhere stays as it is.
///
/// Every test has a data directory of its own, and a server of its own answers every request (`OnePageServer`): none reaches
/// the network. Shared with the iPhone's unit bundle.
@MainActor
final class LostWebBookTests: XCTestCase {

    // MARK: Fixtures

    private static let address = URL(string: "https://harbour.example/ferry") ?? URL(fileURLWithPath: "/")
    /// The article's paragraphs, each with words of its own.
    private static let paragraphs = [
        "The ferry waits at the north slip until the last cart is aboard, and the mate counts the passengers twice before she casts off.",
        "Gulls follow the wake as far as the bar, where the water turns from green to brown, and the swell lifts the bow again and again.",
        "A bell on the wheelhouse rings at every landing, so that those who wait in the shed, out of the wind, know that she has come.",
        "The far shore is low and grey, with one white house on it, and most people look for that house first, whatever they came for.",
    ]
    private let network = FeedNetwork.stubbed(protocolClasses: [OnePageServer.self])

    override func setUp() async throws {
        OnePageServer.page.value = nil
        OnePageServer.validators.value = []
        OnePageServer.started.value = false
        OnePageServer.stopped.value = false
    }

    /// The page as its server has it, called `title`, with the paragraph `news` before the others.
    private static func page(news: String? = nil, titled title: String = "The Harbour Ferry") -> OnePageServer.Page {
        let text = ([news].compactMap { $0 } + paragraphs).map { "<p>\($0)</p>" }.joined(separator: "\n")
        return OnePageServer.Page(type: "text/html; charset=utf-8", body: """
        <!DOCTYPE html><html><head><title>\(title)</title></head>
        <body><main><article><h1>\(title)</h1>
        \(text)
        </article></main></body></html>
        """)
    }

    /// A page that isn't the article: what a hotel's network answers with.
    private static let signIn = OnePageServer.Page(
        type: "text/html", body: "<html><head><title>Sign in</title></head><body><h1>Sign in</h1><p>Enter your room number.</p></body></html>"
    )

    /// A library without books in a data directory of the test's own.
    private func makeLibrary() throws -> LibraryViewModel {
        _ = try makeCurrentDataDirectory("lost-web-books")
        keepDeletionsOutOfTheTrash()
        let model = LibraryViewModel(initializeServices: false)
        model.recentlyDeleted = nil
        return model
    }

    /// Adds the web book whose file is named `name` and holds `text`, read as far as "Gulls follow", with a bookmark at "A
    /// bell on", and reloaded every `hours`.
    private func addBook(
        to model: LibraryViewModel, named name: String = "Ferry.html", holding text: String = LostWebBookTests.page().body, every hours: Int? = 6
    ) throws -> Book {
        let file = try makeSandboxDirectory("lost-web-page").appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        var source = WebSource(address: Self.address)
        source.reloadHours = hours
        source.etag = OnePageServer.etag
        source.lastChecked = Date(timeIntervalSince1970: 1_790_000_000)
        var book = try FileImportService.importFileWithReport(from: file, checksum: nil, toFolder: "Coast", web: WebImportOrigin(source: source)).book
        let content = try openedContent(of: book)
        let here = try place(of: "Gulls follow", in: content), bell = try place(of: "A bell on", in: content)
        book.readingPosition = ReadingPosition(
            chapterIndex: here.place.chapter, characterOffset: here.place.offset,
            globalCharacterOffset: content.chapterStartOffset(here.place.chapter) + here.place.offset, anchor: here.anchor
        )
        book.bookmarks = [Bookmark(
            number: 1, chapterIndex: bell.place.chapter, characterOffset: bell.place.offset, label: "The bell",
            dateCreated: Date(timeIntervalSince1970: 1_790_000_000), anchor: bell.anchor
        )]
        try book.saveBookInfoThrowing(inPackageAt: book.tmbDirectory)
        model.library.books.append(book)
        return book
    }

    // MARK: - Damaged replacements

    /// Start with a complete book. A new copy whose reader salvaged some
    /// words must leave both files and the server's earlier validators alone.
    private func checkIncompleteReload(
        of whole: URL, with partial: URL, naming part: String, inArchive: Bool = true, open: Bool = false
    ) async throws {
        let model = try makeLibrary()
        let name = whole.lastPathComponent
        let bytes = try Data(contentsOf: partial)
        var source = WebSource(address: Self.address.appendingPathComponent(inArchive ? "Books.zip" : name))
        if inArchive {
            let zip = try makeTemporaryZip(prefix: "Reload", entries: [name: bytes], compressionMethod: .deflate)
            defer { try? FileManager.default.removeItem(at: zip) }
            source.archiveMember = [name]
            OnePageServer.page.value = .init(type: "application/zip", body: "", data: try Data(contentsOf: zip))
        } else {
            OnePageServer.page.value = .init(type: "application/octet-stream", body: "", data: bytes)
        }
        source.etag = "\"earlier\""
        source.digest = try FileImportService.md5Hash(of: whole)
        let old = try FileImportService.importFileWithReport(from: whole, checksum: nil, web: WebImportOrigin(source: source))
        XCTAssertTrue(old.report.isComplete, old.report.message)
        let book = old.book
        model.library.books.append(book)
        if open { model.registerOpenBook(book.id) }
        defer { if open { model.unregisterOpenBook(book.id) } }
        let cache = try Data(contentsOf: MarkdownCacheService.cacheURL(for: book))
        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)
        guard case .kept(let reason) = outcome else { return XCTFail("replaced a complete book: \(outcome)") }
        XCTAssertTrue(reason.contains(part), reason)
        let kept = try row(book, in: model)
        XCTAssertTrue(kept.webSource?.lastProblem?.contains(part) == true)
        XCTAssertEqual(kept.webSource?.etag, source.etag)
        XCTAssertEqual(kept.webSource?.digest, source.digest)
        XCTAssertEqual(kept.tmbDirectoryName, book.tmbDirectoryName)
        XCTAssertEqual(try Data(contentsOf: kept.bookFileURL), try Data(contentsOf: whole))
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: kept)), cache)
        XCTAssertEqual(model.library.books.map(\.id), [book.id])
    }

    /// A Word document, and one cut off after an entire paragraph and part
    /// of the next.
    private func wordDocuments() throws -> (whole: URL, cut: URL) {
        let story = docxDocumentXML(docxParagraph(docxRun("At the desk.")) + docxParagraph(docxRun("Cut the cloth wider.")))
        let cut = try XCTUnwrap(story.range(of: " wider."))
        return (try makeDOCXPackage(document: story), try makeDOCXPackage(document: String(story[..<cut.lowerBound])))
    }

    /// Neither a direct download nor a member of a web archive may replace
    /// the book with the part of it that is left.
    func testReloadKeepsTheWholeWordDocument() async throws {
        let (whole, partial) = try wordDocuments()
        try await checkIncompleteReload(of: whole, with: partial, naming: DOCXParser.Part.document)
        try await checkIncompleteReload(of: whole, with: partial, naming: DOCXParser.Part.document, inArchive: false)
        // An open book takes the in-place re-read path.
        try await checkIncompleteReload(of: whole, with: partial, naming: DOCXParser.Part.document, inArchive: false, open: true)
    }

    /// Rich text is one piece, with no parts to miss. Its reader says that the
    /// file ends in the middle of its text (B505).
    func testReloadKeepsTheWholeRichTextDocument() async throws {
        let (whole, partial) = try wholeAndCut("rtf", #"{\rtf1\ansi\deff0 At the desk.\par Cut the cloth"#, rest: #" wider.\par}"#)
        let problem = "breaks off before its end"
        try await checkIncompleteReload(of: whole, with: partial, naming: problem)
        try await checkIncompleteReload(of: whole, with: partial, naming: problem, inArchive: false)
        try await checkIncompleteReload(of: whole, with: partial, naming: problem, inArchive: false, open: true)
    }

    /// Nor has a web page parts to miss. It ends inside a tag.
    func testReloadKeepsTheWholePage() async throws {
        let (whole, partial) = try wholeAndCut("html", "<html><body><p>At the desk.</p><p", rest: ">Cut the cloth wider.</p></body></html>")
        try await checkIncompleteReload(of: whole, with: partial, naming: "breaks off before its end")
    }

    /// A file of `start` and `rest`, and one of `start` alone.
    private func wholeAndCut(_ fileExtension: String, _ start: String, rest: String) throws -> (whole: URL, cut: URL) {
        let folder = try makeSandboxDirectory("Breaks off")
        let whole = folder.appendingPathComponent("Patterns.\(fileExtension)"), cut = folder.appendingPathComponent("Cut.\(fileExtension)")
        try Data((start + rest).utf8).write(to: whole)
        try Data(start.utf8).write(to: cut)
        return (whole, cut)
    }

    /// A device that has yet to fetch a synced book has no copy to protect.
    /// It takes the file as far as it can be read, as Add did on the other
    /// device, whether the address gives the file or an archive of it.
    func testTheFirstLoadTakesWhatAnIncompleteFileHas() async throws {
        let partial = try wordDocuments().cut
        let name = partial.lastPathComponent
        for inArchive in [false, true] {
            let model = try makeLibrary()
            let id = UUID()
            var source = WebSource(address: Self.address.appendingPathComponent(inArchive ? "Books.zip" : name))
            source.awaitsFirstLoad = true
            var bytes = try Data(contentsOf: partial)
            if inArchive {
                source.archiveMember = [name]
                let zip = try makeTemporaryZip(prefix: "First", entries: [name: bytes], compressionMethod: .deflate)
                defer { try? FileManager.default.removeItem(at: zip) }
                bytes = try Data(contentsOf: zip)
            }
            OnePageServer.page.value = .init(type: inArchive ? "application/zip" : "application/octet-stream", body: "", data: bytes)
            let waiting = try SyncPlaceholder.makeWebPackage(for: Book(
                id: id, title: "Patterns", format: .docx, filePath: "", md5Hash: "web-" + id.uuidString.lowercased(), webSource: source
            ))
            model.library.books.append(waiting)
            let refused = await refusal(of: waiting, in: model)
            XCTAssertNil(refused)
            let fetched = try row(waiting, in: model)
            XCTAssertFalse(fetched.awaitsFirstWebLoad, "in an archive: \(inArchive)")
            let chapters = try openedContent(of: fetched).chapters
            XCTAssertTrue(chapters.contains { $0.text.contains("At the desk.") }, "in an archive: \(inArchive)")
        }
    }

    /// Another device followed a permanent redirect, and sync brought the new
    /// address. The same file there is asked for without the old server's
    /// validator, and it changes nothing: an edit of the text stays.
    func testTheSameFileAtASyncedAddressLeavesAnEditedBookAlone() async throws {
        let model = try makeLibrary()
        let file = try wordDocuments().whole
        OnePageServer.page.value = .init(type: "application/octet-stream", body: "", data: try Data(contentsOf: file))
        var source = WebSource(address: Self.address.appendingPathComponent(file.lastPathComponent))
        source.etag = OnePageServer.etag
        source.digest = try FileDigest.sha256(of: file)
        let book = try FileImportService.importFileWithReport(from: file, checksum: nil, web: WebImportOrigin(source: source)).book
        model.library.books.append(book)
        let text = MarkdownCacheService.cacheURL(for: book)
        let edited = try String(contentsOf: text, encoding: .utf8) + "\n\nMind the selvedge"
        try edited.write(to: text, atomically: true, encoding: .utf8)

        let moved = SyncSourceValue(address: Self.address.appendingPathComponent("moved/" + file.lastPathComponent), reload: nil)
        model.updateBook(id: book.id) { row in XCTAssertTrue(SyncBookValues.set(.source, to: SyncValueCoding.json(moved), in: &row)) }
        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)
        guard case .unchanged = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(OnePageServer.validators.value, [nil])
        let kept = try row(book, in: model)
        XCTAssertEqual(kept.webSource?.address, moved.address)
        XCTAssertEqual(kept.tmbDirectoryName, book.tmbDirectoryName)
        XCTAssertEqual(try String(contentsOf: text, encoding: .utf8), edited)
    }

    /// Model the book's two files independently. A save changes only the
    /// reading text. Only a whole download can advance the source, and it
    /// must keep any edited text it replaces. Failures change neither.
    func testWordEditsAndFailedReloadsInSeededOrders() async throws {
        let model = try makeLibrary()
        let address = Self.address.appendingPathComponent("Workshop.docx")
        let first = try makeDOCXPackage(document: docxDocumentXML(docxParagraph(docxRun("Edition zero"))))
        let book = try FileImportService.importFileWithReport(
            from: first, checksum: nil, web: WebImportOrigin(source: WebSource(address: address))
        ).book
        model.library.books.append(book)
        var source = try Data(contentsOf: first)
        var text = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        var edit: String?
        var random = SeededGenerator(state: 457)
        enum Step { case edit, save, offline, cut, replace }
        let steps = Array(repeating: [Step.edit, .save, .offline, .cut, .replace], count: 3).flatMap { $0.shuffled(using: &random) }
        for (number, step) in steps.enumerated() {
            let current = try row(book, in: model)
            switch step {
            case .edit:
                text += "\n\nCheck stitching \(number)"
                try text.write(to: MarkdownCacheService.cacheURL(for: current), atomically: true, encoding: .utf8)
                edit = text
            case .save:
                try current.saveBookInfoThrowing(inPackageAt: current.tmbDirectory)
            case .offline, .cut, .replace:
                // Force a new answer even after a successful reload.
                model.updateBook(id: book.id) { $0.webSource?.etag = nil }
                let xml = docxDocumentXML(docxParagraph(docxRun("Edition \(number + 1)")))
                let file = try makeDOCXPackage(document: step == .cut ? String(xml.dropLast(15)) : xml)
                let bytes = try Data(contentsOf: file)
                OnePageServer.page.value = step == .offline ? nil : .init(type: "application/octet-stream", body: "", data: bytes)
                let result = await model.reloadFromWeb(bookID: book.id, network: network)
                if step == .replace {
                    guard case .updated = result else { return XCTFail("step \(number): \(result)") }
                    let updated = try row(book, in: model)
                    if let edit {
                        let copies = LibraryIndexQuarantine.existingCopies(
                            of: MarkdownCacheService.cacheURL(for: updated), marker: TextMouthPaths.keptTextCopyMarker
                        )
                        XCTAssertTrue(try copies.contains { try String(contentsOf: $0, encoding: .utf8) == edit })
                    }
                    source = bytes
                    text = try DOCXParser.extractMarkdown(from: file)
                    edit = nil
                } else {
                    guard case .kept = result else { return XCTFail("step \(number): \(result)") }
                }
            }
            let actual = try row(book, in: model)
            XCTAssertEqual(try Data(contentsOf: actual.bookFileURL), source, "step \(number)")
            XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: actual), encoding: .utf8), text, "step \(number)")
        }
    }

    /// The listed second slide is gone, but the first still reads on Add.
    func testReloadKeepsTheWholePresentation() async throws {
        let slides = [pptxSlideXML(pptxTitle("Drilling")), pptxSlideXML(pptxTitle("Binding"))]
        let part = "ppt/slides/slide2.xml"
        let whole = try makePPTXPackage(slides: slides)
        let partial = try makePPTXPackage(slides: slides, overrides: [part: nil])
        let recovered = try SlideBookReader.extract(from: partial, includesPages: true)
        XCTAssertTrue(recovered.markdown.contains("Drilling"))
        XCTAssertFalse(recovered.report.isComplete)
        try await checkIncompleteReload(of: whole, with: partial, naming: part)
    }

    /// A workbook that still lists both visible sheets cannot replace the
    /// installed one when only the first sheet came through.
    func testReloadKeepsTheWholeWorkbook() async throws {
        let part = "xl/worksheets/sheet2.xml"
        var sheets = xlsxParts(sheets: [
            XLSXTestSheet(name: "Cover", rows: "<row>\(xlsxText("A1", "Linen"))</row>"),
            XLSXTestSheet(name: "Pages", rows: "<row>\(xlsxText("A1", "Paper"))</row>")
        ])
        let whole = try makeSheetPackage(named: "Materials.xlsx", parts: sheets)
        sheets[part] = nil
        let partial = try makeSheetPackage(named: "Materials.xlsx", parts: sheets)
        try await checkIncompleteReload(of: whole, with: partial, naming: part)
    }

    // MARK: - Companion files in web archives

    /// Ask for one member of a mixed archive. Another member changes on
    /// every request so the archive checksum alone can never settle it.
    private func reloadMember(
        _ book: Book, in model: LibraryViewModel, beside sidecar: String, bytes: Data?
    ) async throws -> WebReloadOutcome {
        let current = try row(book, in: model)
        let name = try XCTUnwrap(current.webSource?.archiveMember?.first)
        var files = [name: try Data(contentsOf: current.bookFileURL), "Other.txt": Data(UUID().uuidString.utf8)]
        files[sidecar] = bytes
        let zip = try makeTemporaryZip(prefix: "Changed", entries: files, compressionMethod: .deflate)
        defer { try? FileManager.default.removeItem(at: zip) }
        OnePageServer.page.value = .init(type: "application/zip", body: "", data: try Data(contentsOf: zip))
        model.updateBook(id: book.id) { $0.webSource?.etag = nil }
        return await model.reloadFromWeb(bookID: book.id, network: network)
    }

    /// Start with a book from before companion checksums. Compare the
    /// installed pages and the last accepted archive after every operation.
    func testOnlyACompletePageFileCanChangeThePagesOfAWebBook() async throws {
        let model = try makeLibrary()
        let file = try makeSandboxDirectory("web-kindle").appendingPathComponent("Guide.mobi")
        var fixture = MOBIFixture()
        fixture.html = "<html><body><p>Setting up the bench.</p></body></html>"
        try Data(fixture.data()).write(to: file)
        /// A single page, numbered differently in each edition.
        func pages(_ first: Int) -> Data {
            Data(KindlePageFileTests.pageFile(pageMap: "(1,a,\(first))", positions: [0]))
        }
        var expected = pages(1)
        try expected.write(to: file.deletingPathExtension().appendingPathExtension("apnx"))
        var source = WebSource(address: Self.address.appendingPathComponent("Workshop.zip"))
        source.archiveMember = [file.lastPathComponent]
        let book = try FileImportService.importFileWithReport(from: file, checksum: nil, web: WebImportOrigin(source: source)).book
        model.library.books.append(book)
        enum Step { case change, identical, removed, damaged, save }
        var random = SeededGenerator(state: 435)
        let steps = [Step.identical, .change] + Array(repeating: [Step.change, .identical, .removed, .damaged, .save], count: 2)
            .flatMap { $0.shuffled(using: &random) }
        for (index, step) in steps.enumerated() {
            let before = try row(book, in: model)
            if step == .save {
                try before.saveBookInfoThrowing(inPackageAt: before.tmbDirectory)
                // All but the dates, of which the file keeps whole seconds.
                let saved = try BookInfo.load(from: before.tmbDirectory).metadata.webSource
                XCTAssertEqual(saved?.address, before.webSource?.address)
                XCTAssertEqual(saved?.archiveMember, before.webSource?.archiveMember)
                XCTAssertEqual(saved?.companionDigests, before.webSource?.companionDigests)
                XCTAssertEqual(saved?.digest, before.webSource?.digest)
                XCTAssertEqual(saved?.etag, before.webSource?.etag)
                continue
            }
            let next: Data? = switch step {
            case .change: pages(index + 2)
            case .identical: expected
            case .removed, .save: nil
            case .damaged: Data([1, 2])
            }
            let outcome = try await reloadMember(book, in: model, beside: "Guide.sdr/Guide.APNX", bytes: next)
            let after = try row(book, in: model)
            switch (step, outcome) {
            case (.change, .updated):
                expected = try XCTUnwrap(next)
            case (.identical, .unchanged):
                XCTAssertEqual(before.tmbDirectoryName, after.tmbDirectoryName)
            case (.removed, .kept(let reason)), (.damaged, .kept(let reason)):
                XCTAssertFalse(reason.isEmpty)
                XCTAssertEqual(before.webSource?.digest, after.webSource?.digest)
            default:
                return XCTFail("Step \(step) returned \(outcome)")
            }
            let kept = try XCTUnwrap(KindlePageFile.companion(of: after.bookFileURL))
            XCTAssertEqual(try Data(contentsOf: kept), expected)
        }
    }

    /// A new or corrected VTT belongs to the same recording. Missing or
    /// broken captions cannot take it away, nor can a correction erase edits.
    func testNewCaptionsInAMixedArchiveAndTheListenersOwnChanges() async throws {
        let model = try makeLibrary()
        let file = try makeSandboxDirectory("web-captions").appendingPathComponent("Lesson.wav")
        try ToneWriting.wave([.silence(1)], sampleRate: 8_000).write(to: file)
        var source = WebSource(address: Self.address.appendingPathComponent("Lessons.zip"))
        source.archiveMember = [file.lastPathComponent]
        let book = try FileImportService.importFileWithReport(from: file, checksum: nil, web: WebImportOrigin(source: source)).book
        model.library.books.append(book)
        /// One cue, shorter than the recording.
        func captions(_ words: String) -> Data {
            Data("WEBVTT\n\n00:00:00.000 --> 00:00:00.500\n\(words)\n".utf8)
        }
        /// The attached transcript after the last replacement.
        func attached() throws -> Transcript {
            try TranscriptStore.decoded(Data(contentsOf: TextMouthPaths.transcriptPath(in: row(book, in: model).tmbDirectory)))
        }
        for words in ["Press this.", "Press twice."] {
            let outcome = try await reloadMember(book, in: model, beside: "Lesson.vtt", bytes: captions(words))
            guard case .updated = outcome else { return XCTFail("\(outcome)") }
            XCTAssertEqual(try attached().files.first?.sentences.first?.text, words)
        }
        let same = try await reloadMember(book, in: model, beside: "Lesson.vtt", bytes: captions("Press twice."))
        guard case .unchanged = same else { return XCTFail("\(same)") }
        let digest = try row(book, in: model).webSource?.digest
        for bad: Data? in [nil, Data("WEBVTT".utf8)] {
            let outcome = try await reloadMember(book, in: model, beside: "Lesson.vtt", bytes: bad)
            guard case .kept = outcome else { return XCTFail("\(outcome)") }
            XCTAssertEqual(try row(book, in: model).webSource?.digest, digest)
            XCTAssertEqual(try attached().files.first?.sentences.first?.text, "Press twice.")
        }
        var edit = try attached()
        edit.editedAt = Date(timeIntervalSince1970: 1_790_000_025)
        try TranscriptStore.write(edit, into: row(book, in: model).tmbDirectory)
        let changed = try await reloadMember(book, in: model, beside: "Lesson.vtt", bytes: captions("Now press again."))
        guard case .updated = changed else { return XCTFail("\(changed)") }
        XCTAssertEqual(try attached(), edit)
    }

    /// The archive still lists both files, but zero bytes cannot restore
    /// the sound the listener has. Check before any conversion would run.
    func testAnEmptyCorrectionCannotReplaceLosslessSound() throws {
        let track = try makeSandboxDirectory("web-wavpack").appendingPathComponent("Lesson.wv")
        let side = track.deletingPathExtension().appendingPathExtension("wvc")
        try Data([1]).write(to: track)
        try Data([2]).write(to: side)
        var source = WebSource(address: Self.address.appendingPathComponent("Lessons.zip"))
        source.archiveMember = [track.lastPathComponent]
        var origin = try ArchiveCompanions.origin(for: track, web: WebImportOrigin(source: source), checksum: nil)
        XCTAssertEqual(origin.source.companionDigests?[side.lastPathComponent], try FileDigest.sha256(of: side))
        var held = Book(title: "Lesson", format: .audio, filePath: track.path, md5Hash: "original")
        held.webSource = origin.source
        origin.isReload = true
        origin.heldBook = held
        try Data().write(to: side)
        XCTAssertThrowsError(try ArchiveCompanions.origin(for: track, web: origin, checksum: nil)) { error in
            XCTAssertTrue(error.localizedDescription.contains(side.lastPathComponent))
        }
    }

    /// New captions for the same recording are no reason to undo the
    /// listener's cuts, nor new page numbers to put an edited text aside.
    func testNewCompanionsAloneLeaveAnEditedBookAsItIs() throws {
        let folder = try makeSandboxDirectory("web-edited")
        for (name, sidecar) in [("Guide.mobi", "Guide.apnx"), ("Lesson.wav", "Lesson.vtt")] {
            let file = folder.appendingPathComponent(name)
            try Data(name.utf8).write(to: file)
            try Data("WEBVTT\n\n00:00:00.000 --> 00:00:00.500\nPress twice.\n".utf8).write(to: folder.appendingPathComponent(sidecar))
            let format = try XCTUnwrap(BookFormat.detect(from: file))
            let checksum = try FileImportService.contentChecksum(of: file, format: format)
            var held = Book(title: name, format: format, filePath: file.path, md5Hash: checksum)
            held.webSource = WebSource(address: Self.address)
            held.webSource?.companionDigests = [sidecar: "earlier"]
            var web = WebImportOrigin(source: WebSource(address: Self.address), isReload: true, heldBook: held)
            XCTAssertNoThrow(try ArchiveCompanions.origin(for: file, web: web, checksum: checksum), name)
            if format.isAudio {
                held.takeEditedAudioHash("cut")
            } else {
                held.editedText = EditedText(cacheDigest: "edit", takenAt: Date())
            }
            web.heldBook = held
            XCTAssertThrowsError(try ArchiveCompanions.origin(for: file, web: web, checksum: checksum), name) { error in
                XCTAssertTrue(error is UnchangedArchiveBook, "\(name): \(error)")
            }
        }
    }

    // MARK: - Lost book fixtures

    /// Deletes the package of `book`, and the folder that held it, as Finder does.
    private func lose(_ book: Book) throws {
        try FileManager.default.removeItem(at: book.tmbDirectory.deletingLastPathComponent())
    }

    /// The place of the first `words` in `content`, with the words around it.
    private func place(of words: String, in content: DocumentContent) throws -> (place: TextPlace, anchor: TextAnchor?) {
        let chapter = try XCTUnwrap(content.chapters.firstIndex { $0.text.contains(words) }, "the page's text lacks “\(words)”")
        let place = TextPlace(chapter: chapter, offset: (content.chapters[chapter].text as NSString).range(of: words).location)
        return (place, content.anchor(at: place, measuredIn: nil))
    }

    /// The first words of `content` at the place `offset` of its chapter `chapter`.
    private func words(at offset: Int, inChapter chapter: Int, of content: DocumentContent) throws -> String {
        let text = try XCTUnwrap(content.chapters.indices.contains(chapter) ? content.chapters[chapter].text as NSString : nil)
        return text.substring(from: min(max(offset, 0), text.length)).split(separator: " ").prefix(3).joined(separator: " ")
    }

    /// `book` as the library lists it now.
    private func row(_ book: Book, in model: LibraryViewModel) throws -> Book {
        try XCTUnwrap(model.bookByID(book.id), "the book left the library")
    }

    /// Checks that `book` is here again, with `news` in its text, and that its place and its bookmark are at their words.
    /// It is reloaded every `hours`, as before.
    private func assertIsBack(
        _ book: Book, in model: LibraryViewModel, with news: String, every hours: Int? = 6, line: UInt = #line
    ) throws {
        let row = try row(book, in: model)
        XCTAssertEqual(model.library.books.count, 1, line: line)
        XCTAssertFalse(row.awaitsFirstWebLoad, line: line)
        XCTAssertNil(WebSourceWording.rowNote(for: row), line: line)
        XCTAssertEqual(row.webSource?.reloadHours, hours, line: line)
        XCTAssertEqual(row.folderPath, "Coast", line: line)
        let content = try openedContent(of: row)
        XCTAssertTrue(content.chapters.contains { $0.text.contains(news) }, "the page isn't the one the address has now", line: line)
        let position = try XCTUnwrap(row.readingPosition, line: line)
        XCTAssertEqual(try words(at: position.characterOffset, inChapter: position.chapterIndex, of: content), "Gulls follow the", line: line)
        let bookmark = try XCTUnwrap(row.bookmarks.first, line: line)
        XCTAssertEqual(try words(at: bookmark.characterOffset, inChapter: bookmark.chapterIndex, of: content), "A bell on", line: line)
        XCTAssertEqual([bookmark.id], book.bookmarks.map(\.id), line: line)
        XCTAssertEqual(bookmark.label, "The bell", line: line)
    }

    /// What a download of `book` is refused with, or nil when it brings the book.
    private func refusal(of book: Book, in model: LibraryViewModel) async -> BookCloudError? {
        do {
            try await model.loadWebBook(book.id, network: network)
            return nil
        } catch {
            return error as? BookCloudError
        }
    }

    /// The book's own record, copied to a second device, names the
    /// member to reload even when two books have the same file name.
    func testAnArchiveRestoresOnlyTheMemberNamedInTheBookRecord() throws {
        let model = try makeLibrary()
        let zip = try makeTemporaryZip(prefix: "Ledger", entries: [
            "North/Orders.txt": Data("Order for seven desks.".utf8),
            "South/Orders.txt": Data("Order for three chairs.".utf8)
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        let collection = try CollectionArchive(of: zip, questions: nil, isCancelled: { false })
        defer { collection.remove() }
        let imported = try FileImportService.importCollection(
            collection, chosen: zip, toFolder: "", observers: CollectionImportObservers(),
            existingBooks: { ([], []) }, isCancelled: { false }, web: WebImportOrigin(source: WebSource(address: Self.address))
        )
        guard case .batch(let batch) = imported else { return XCTFail("expected two individual books") }
        XCTAssertEqual(batch.books.count, 2)
        model.library.books = batch.books
        let chosen = try XCTUnwrap(model.bookAdded(fromWebAddress: Self.address, archiveMember: ["South/Orders.txt"]))
        let source = try XCTUnwrap(BookInfo.load(from: chosen.tmbDirectory).metadata.webSource)
        XCTAssertEqual(source.archiveMember, ["South/Orders.txt"])
        XCTAssertFalse(chosen.reloadsInPlace, "the archive cannot stand in for a text file in the reader")
        model.openBookIDs = [chosen.id]
        XCTAssertNotNil(model.webReloadRefusal(of: chosen), "the Mac's reader window is the listener's to close")
        // A played book stays open behind the iPhone's Library, where nothing closes it but another book.
        model.closesReaders = true
        XCTAssertNil(model.webReloadRefusal(of: chosen), "the iPhone asked for a book to be closed")
        model.openBookIDs = []
        let reloaded = try FileImportService.reloadArchive(at: zip, web: WebImportOrigin(source: source), toFolder: "", observer: nil)
        XCTAssertEqual(reloaded.md5Hash, chosen.md5Hash)
        XCTAssertEqual(try String(contentsOf: reloaded.bookFileURL, encoding: .utf8), "Order for three chairs.")
        XCTAssertNil(model.bookAdded(fromWebAddress: Self.address), "a loose file cannot match a member by address alone")
    }

    // MARK: A Lost Book

    private static let news = "From Monday the ferry sails at six, an hour earlier than before, until the days grow longer again in the spring."

    /// Cancel Import can stop a scheduled reload just as it copies the new page. The address worked, so this must
    /// neither add a third failure to its row nor make the next attempt wait a whole reload interval (FU75).
    func testCancellingAScheduledImportLeavesTheEarlierFailureRecordAlone() async throws {
        let model = try makeLibrary(), book = try addBook(to: model)
        model.updateBook(id: book.id) {
            $0.webSource?.etag = nil
            $0.webSource?.failedReloads = 2
            $0.webSource?.lastProblem = "Page unavailable."
        }
        let before = try row(book, in: model)
        OnePageServer.page.value = Self.page(news: Self.news)
        let queue = model.importOperationQueue
        let stopped = LockedValue(false)
        queue.stepObserver = { step, _ in
            guard step == .copying else { return }
            queue.cancelEnqueued()
            stopped.value = true
            try ImportCancellation.throwIfCancelled()
        }
        defer { queue.stepObserver = nil }

        var putOff = false
        let outcome = await model.reloadFromWeb(
            bookID: book.id, network: network, origin: .scheduled, putOffSchedule: { putOff = true }
        )

        XCTAssertTrue(stopped.value)
        XCTAssertTrue(putOff)
        XCTAssertEqual(outcome, .kept(""))
        let after = try row(book, in: model)
        XCTAssertEqual(after.webSource, before.webSource)
        XCTAssertEqual(after.tmbDirectoryName, book.tmbDirectoryName)
        XCTAssertEqual(after.readingPosition, book.readingPosition)
    }

    /// Reload from Web, and TextMouth's own reload, fetch a lost book without the validators of the copy that is gone: a
    /// server would answer them that nothing changed, and the book would stay as it couldn't be opened.
    func testAReloadFetchesALostBookAndKeepsThePlace() async throws {
        for origin in [WebReloadOrigin.listener, .scheduled] {
            let model = try makeLibrary()
            let book = try addBook(to: model)
            try lose(book)
            OnePageServer.page.value = Self.page(news: Self.news)
            OnePageServer.validators.value = []

            let outcome = await model.reloadFromWeb(bookID: book.id, network: network, origin: origin)

            XCTAssertEqual(outcome, .updated(WebSourceWording.updated(bookTitle: book.title)))
            XCTAssertEqual(OnePageServer.validators.value, [nil], "\(origin)")
            try assertIsBack(book, in: model, with: "sails at six")
            XCTAssertEqual(debugLogLines(containing: "WEB_BOOK_LOST: \(book.title)").count, 1)
        }
    }

    /// A reader opens a lost book by fetching its page, says from where, and opens at the words where the listener was,
    /// with sync off.
    func testOpeningALostBookFetchesItAndOpensAtThePlace() async throws {
        let model = try makeLibrary()
        let book = try addBook(to: model)
        try lose(book)
        OnePageServer.page.value = Self.page(news: Self.news)

        let reader = ReaderFixture(book: book, library: model, settings: settings(), network: network).makeReader()
        defer { reader.close() }
        let said = await saidUntil { reader.content != nil || reader.errorMessage != nil || reader.cloudPhase?.endsTheOpening == true }

        XCTAssertNil(reader.errorMessage)
        XCTAssertNil(reader.cloudPhase)
        let content = try XCTUnwrap(reader.content, "the book did not open")
        XCTAssertEqual(try words(at: reader.currentCharacterOffset, inChapter: reader.currentChapterIndex, of: content), "Gulls follow the")
        let started = ReaderCloudWording.downloadStarted(title: book.title, provider: .other("harbour.example"), chapterNumber: nil)
        XCTAssertTrue(said.contains(started), "\(said)")
        try assertIsBack(book, in: model, with: "sails at six")
    }

    /// Sync made a row, then stopped before this device saw the book.
    /// Even a schedule since set back to manual leaves the first load to
    /// the address. The reader must not report a missing local file.
    func testOpeningAWebBookForTheFirstTimeAfterSyncStops() async throws {
        let model = try makeLibrary()
        let id = UUID()
        var source = WebSource(address: Self.address)
        source.awaitsFirstLoad = true
        let waiting = try SyncPlaceholder.makeWebPackage(for: Book(
            id: id, title: "Crossings", format: .html, filePath: "", md5Hash: "web-" + id.uuidString.lowercased(),
            webSource: source
        ))
        model.library.books.append(waiting)
        XCTAssertTrue(waiting.wasNeverFetchedHere)
        OnePageServer.page.value = Self.page()

        // ReaderFixture gives StoreBookStorage a switch that is always off.
        let reader = ReaderFixture(book: waiting, library: model, settings: settings(), network: network).makeReader()
        defer { reader.close() }
        _ = await saidUntil { reader.content != nil || reader.errorMessage != nil || reader.cloudPhase?.endsTheOpening == true }
        XCTAssertNil(reader.errorMessage)
        XCTAssertNil(reader.cloudPhase)
        let content = try XCTUnwrap(reader.content)
        XCTAssertTrue(content.chapters.contains { $0.text.contains("Gulls follow") })
        let fetched = try row(waiting, in: model)
        XCTAssertFalse(fetched.awaitsFirstWebLoad)
        XCTAssertNil(fetched.webSource?.reloadHours)
        XCTAssertEqual(OnePageServer.validators.value, [nil])
    }

    /// Without a connection, opening a lost book says so. The book keeps its place, its row says that it isn't loaded, on
    /// disk too, and Try Again opens it once there is a connection.
    func testWithoutAConnectionOpeningALostBookSaysSo() async throws {
        let model = try makeLibrary()
        let book = try addBook(to: model)
        try lose(book)

        let reader = ReaderFixture(book: book, library: model, settings: settings(), network: network).makeReader()
        defer { reader.close() }
        let said = await saidUntil { reader.content != nil || reader.errorMessage != nil || reader.cloudPhase?.endsTheOpening == true }

        let offline = FeedFetchError.offline.message(for: .address(name: book.title))
        XCTAssertEqual(reader.cloudPhase, .failed(.download(.webAddress(offline), savedText: .notSaved)))
        XCTAssertTrue(said.last?.hasPrefix(offline) == true, "\(said)")
        let waiting = try row(book, in: model)
        XCTAssertEqual(waiting.readingPosition, book.readingPosition)
        XCTAssertEqual(waiting.bookmarks, book.bookmarks)
        XCTAssertEqual(WebSourceWording.rowNote(for: waiting), WebSourceWording.notLoadedYet())
        let saved = try XCTUnwrap(LibraryPersistenceService.load().library?.books.first)
        XCTAssertTrue(saved.awaitsFirstWebLoad, "not saved yet")
        XCTAssertEqual(saved.bookmarks.map(\.label), ["The bell"])

        OnePageServer.page.value = Self.page(news: Self.news)
        reader.retryOpening()
        let opened = await eventually(timeout: 60) { reader.content != nil }
        XCTAssertTrue(opened, reader.errorMessage ?? "\(String(describing: reader.cloudPhase))")
        try assertIsBack(book, in: model, with: "sails at six")
    }

    /// A lost book takes no file of another kind, which a sign-in page in its place would be, and no page that may be one:
    /// there the listener is told where to take it all the same.
    func testALostBookTakesNoSignInPage() async throws {
        OnePageServer.page.value = Self.signIn
        let text = try makeLibrary(), list = try addBook(to: text, named: "Ferry.txt", holding: Self.paragraphs.joined(separator: "\n\n"))
        try lose(list)
        let otherKind = await refusal(of: list, in: text)
        XCTAssertEqual(otherKind, .webAddress(WebSourceWording.kindChanged(formatName: list.format.displayName)))
        XCTAssertEqual(try row(list, in: text).bookmarks, list.bookmarks)

        let model = try makeLibrary(), book = try addBook(to: model)
        try lose(book)
        let doubtful = await refusal(of: book, in: model)
        XCTAssertEqual(doubtful, .webAddress("\(WebSourceWording.confirmMessage) \(WebSourceWording.askInBookInformation)"))
        XCTAssertEqual(try row(book, in: model).readingPosition, book.readingPosition)
        guard case .asks(let question) = await model.reloadFromWeb(bookID: book.id, network: network) else { return XCTFail("nothing was asked") }
        let taken = await model.finishReload(question, replacing: true)
        XCTAssertEqual(taken, .updated(WebSourceWording.updated(bookTitle: book.title)))
        XCTAssertEqual(try row(book, in: model).bookmarks.map(\.label), ["The bell"], "the page without its words lost the bookmark")
    }

    /// The page at a lost book's address that has neither the book's title nor its text may be another page. It never comes
    /// under the listener's place unasked, however many words it has, and whether or not the book's own words were counted
    /// (FU111). TextMouth's own reload leaves it, and Book Settings says why.
    func testALostBookTakesNoOtherPageUnasked() async throws {
        for words in [nil, 200] as [Int?] {
            let model = try makeLibrary(), book = try addBook(to: model)
            model.updateBook(id: book.id) { $0.totalWordCount = words }
            try lose(book)
            OnePageServer.page.value = Self.page(news: Self.news, titled: "Winter Timetable")

            let scheduled = await model.reloadFromWeb(bookID: book.id, network: network, origin: .scheduled)
            XCTAssertEqual(scheduled, .kept(WebSourceWording.mayBeAnotherPage))
            XCTAssertEqual(try row(book, in: model).webSource?.lastProblem, WebSourceWording.mayBeAnotherPage)
            let opened = await refusal(of: book, in: model)
            XCTAssertEqual(opened, .webAddress("\(WebSourceWording.mayBeAnotherPage) \(WebSourceWording.askInBookInformation)"))
            let waiting = try row(book, in: model)
            XCTAssertTrue(waiting.awaitsFirstWebLoad)
            XCTAssertEqual(waiting.readingPosition, book.readingPosition)
            XCTAssertEqual(waiting.bookmarks, book.bookmarks)

            guard case .asks(let question) = await model.reloadFromWeb(bookID: book.id, network: network) else {
                return XCTFail("nothing was asked")
            }
            XCTAssertEqual(question.message, WebSourceWording.mayBeAnotherPage)
            XCTAssertEqual(question.safeAnswer, "Cancel", "a book whose copy is gone has none to keep")
            let taken = await model.finishReload(question, replacing: true)
            XCTAssertEqual(taken, .updated(WebSourceWording.updated(bookTitle: book.title)))
            try assertIsBack(book, in: model, with: "sails at six")
        }
    }

    #if os(macOS)
    /// Escape and Return both leave the book as it is when a page is asked about, and only Replace takes the page (FU111).
    func testOnlyReplaceTakesAPageAskedAbout() throws {
        let folder = try makeSandboxDirectory("asked-about-page")
        let page = WebDownload(
            file: folder.appendingPathComponent("page.html"), folder: folder, source: WebSource(address: Self.address), isPage: true, isArchive: false
        )
        let book = Book(title: "The Harbour Ferry", format: .html, filePath: "/Users/reader/f.html", md5Hash: "f")
        // The library doesn't hold the book, so Replace ends in words at once, and the other answers in none.
        let reload = WebReloadModel(book: book, library: try makeLibrary(), network: network, announce: { _ in })
        let title = WebSourceWording.confirmTitle(bookTitle: book.title)

        try withHostedView(Text("The page").modifier(WebReloadQuestionAlert(reload: reload)), until: { _ in true }) { hostingView in
            try assertOnlyTheAnswerActs("Replace", to: title, over: hostingView, isDone: { reload.message != nil }) {
                let question = WebReloadQuestion(book: book, download: page, message: WebSourceWording.confirmMessage)
                reload.library.webReloadQuestions.add(question)
                reload.question = question
            }
        }
        XCTAssertNil(reload.question)
    }
    #endif

    /// A closed page used to take the new headline while an open one
    /// kept the library title. Test both on the same change of headline.
    func testAnEstablishedPageKeepsItsLibraryTitleOpenOrClosed() async throws {
        for open in [false, true] {
            let model = try makeLibrary(), book = try addBook(to: model)
            model.updateBook(id: book.id) { $0.webSource?.etag = nil }
            if open { model.registerOpenBook(book.id) }
            defer { if open { model.unregisterOpenBook(book.id) } }
            OnePageServer.page.value = Self.page(news: Self.news, titled: "New crossing times")
            let outcome = await model.reloadFromWeb(bookID: book.id, network: network)
            XCTAssertEqual(outcome, .updated(WebSourceWording.updated(bookTitle: book.title)))
            let after = try row(book, in: model)
            XCTAssertEqual(after.title, book.title)
            XCTAssertEqual(try BookInfo.load(from: after.tmbDirectory).metadata.title, book.title)
            XCTAssertTrue(try String(contentsOf: after.bookFileURL, encoding: .utf8).contains("New crossing times"))
            try assertIsBack(book, in: model, with: "sails at six")
        }
    }

    /// A lost book that the listener gave a title of its own takes the page it had without a question.
    func testALostBookOfAnotherTitleTakesThePageItHad() async throws {
        let model = try makeLibrary(), book = try addBook(to: model)
        // The page is fetched once, so that the row knows what its text was.
        OnePageServer.page.value = Self.page(news: Self.news)
        model.updateBook(id: book.id) { $0.webSource?.etag = nil }
        _ = await model.reloadFromWeb(bookID: book.id, network: network)
        model.updateBook(id: book.id) { $0.title = "Ferry times" }
        try lose(try row(book, in: model))

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)

        XCTAssertEqual(outcome, .updated(WebSourceWording.updated(bookTitle: "Ferry times")))
        try assertIsBack(book, in: model, with: "sails at six")
    }

    /// What tells a lost book's page from another: the title or the text its row recorded. A book whose files are here is
    /// asked about only as before, and one never fetched here takes any page.
    func testWhatTellsALostBooksPage() {
        var book = Book(title: "The Harbour Ferry", format: .html, filePath: "/Users/reader/f.html", md5Hash: "f")
        book.webSource = WebSource(address: Self.address)
        book.webSource?.digest = "own"
        func doubt(title: String?, digest: String) -> String? {
            LibraryViewModel.doubt(about: WebPageText.Reading(title: title, wordCount: 400, digest: digest), replacing: book)
        }
        XCTAssertNil(doubt(title: "Winter Timetable", digest: "other"), "the book is here")
        book.webSource?.awaitsFirstLoad = true
        XCTAssertNil(doubt(title: "Winter Timetable", digest: "other"), "it was never here")
        book.webSource?.lastChecked = Date(timeIntervalSince1970: 1_790_000_000)
        XCTAssertEqual(doubt(title: "Winter Timetable", digest: "other"), WebSourceWording.mayBeAnotherPage)
        XCTAssertEqual(doubt(title: nil, digest: "other"), WebSourceWording.mayBeAnotherPage)
        XCTAssertNil(doubt(title: nil, digest: "own"))
        XCTAssertNil(doubt(title: "The Harbour Ferry", digest: "other"))
        XCTAssertEqual(LibraryViewModel.doubt(about: nil, replacing: book), WebSourceWording.mayBeAnotherPage, "a page that can't be read")
    }

    /// A stop after the package was made and before the library was saved leaves a row that says the book is here. The next
    /// look puts that right.
    func testAStopBetweenThePackageAndTheRowIsMadeGood() async throws {
        let model = try makeLibrary()
        let book = try addBook(to: model)
        try lose(book)
        _ = try SyncPlaceholder.makeWebPackage(for: book)

        let files = await model.lookForWebBook(book.id)

        XCTAssertEqual(files, .atItsAddress)
        let waiting = try row(book, in: model)
        XCTAssertTrue(waiting.awaitsFirstWebLoad)
        XCTAssertTrue(waiting.recordsNoReadingHere)
        XCTAssertEqual(waiting.totalWordCount, book.totalWordCount)
        XCTAssertEqual(try BookInfo.load(from: waiting.tmbDirectory).metadata.webSource?.awaitsFirstLoad, true)
    }

    // MARK: What Is Left Alone

    /// A package that is missed at its place but may be somewhere isn't made anew: moved to another folder of the library,
    /// on its way there, or still to arrive in a library in a cloud folder. A reload waits, asks the address nothing, and
    /// says so only to the listener.
    func testAPackageThatMayNotBeLostIsLeftAlone() async throws {
        let model = try makeLibrary()
        let book = try addBook(to: model), place = book.tmbDirectory
        OnePageServer.page.value = Self.page(news: Self.news)

        /// Checks that the book stays as it is while `reason` holds.
        func assertWaits(_ reason: String, line: UInt = #line) async {
            let files = await model.lookForWebBook(book.id)
            XCTAssertEqual(files, .unclear, reason, line: line)
            let asked = await model.reloadFromWeb(bookID: book.id, network: network)
            XCTAssertEqual(asked, .kept("Try again in a moment."), reason, line: line)
            let scheduled = await model.reloadFromWeb(bookID: book.id, network: network, origin: .scheduled)
            XCTAssertEqual(scheduled, .kept(""), reason, line: line)
            XCTAssertEqual(OnePageServer.validators.value, [], reason, line: line)
            XCTAssertEqual(model.bookByID(book.id), book, reason, line: line)
            XCTAssertFalse(FileManager.default.fileExists(atPath: place.path), reason, line: line)
        }

        let elsewhere = TextMouthPaths.libraryDir.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let moved = elsewhere.appendingPathComponent(book.tmbDirectoryName, isDirectory: true)
        try FileManager.default.moveItem(at: place, to: moved)
        await assertWaits("the package is in another folder")
        try FileManager.default.moveItem(at: moved, to: place)
        let back = await model.lookForWebBook(book.id)
        XCTAssertEqual(back, .here)

        try lose(book)
        model.bookUpdates.packagesWillMove([book.id])
        await assertWaits("the package is moving")
        model.bookUpdates.packagesDidMove([book.id])
        let storage = CloudServices.bookStorage
        defer { CloudServices.bookStorage = storage }
        CloudServices.bookStorage = FakeBookCloudStorage(location: .cloud(.iCloudDrive))
        await assertWaits("the library is in a cloud folder")
        CloudServices.bookStorage = storage
        let lost = await model.lookForWebBook(book.id)
        XCTAssertEqual(lost, .atItsAddress, "something else kept the book from being fetched again")
    }

    /// One package in transit can still be in transit at the next pass.
    /// Neither wait counts as a failure, and both passes reach the other book.
    func testAnUnavailablePackageDoesNotHoldUpTheFollowingBook() async throws {
        let model = try makeLibrary()
        let first = try addBook(to: model)
        let second = try addBook(to: model, named: "Return.html", holding: Self.page(news: Self.news).body)
        OnePageServer.page.value = Self.page(news: Self.news)
        let elsewhere = TextMouthPaths.libraryDir.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let moved = elsewhere.appendingPathComponent(first.tmbDirectoryName, isDirectory: true)
        try FileManager.default.moveItem(at: first.tmbDirectory, to: moved)
        let clock = LockedValue(Date(timeIntervalSince1970: 1_790_000_000))
        let scheduler = WebReloadScheduler(.init(
            now: { clock.value }, sleep: { _ in }, isLowPowerMode: { false }, network: network, worksOnItsOwn: false
        ))
        for pass in 1...2 {
            clock.value = clock.value.addingTimeInterval(6 * 3_600)
            let tried = await scheduler.reloadDueBooks(in: model)
            XCTAssertEqual(tried.map(\.bookID), [first.id, second.id])
            XCTAssertEqual(tried.first?.outcome, .kept(""))
            XCTAssertEqual(OnePageServer.validators.value.count, pass)
            XCTAssertEqual(try row(first, in: model), first)
            XCTAssertEqual(try row(second, in: model).webSource?.lastChecked, clock.value)
            XCTAssertEqual(scheduler.dueBooks(in: model, at: clock.value).map(\.id), [first.id])
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
    }

    /// Repeating a failed connection for every book in the library would
    /// cost a full set of requests each time the network is unavailable.
    func testAnOfflinePassStillStopsAtItsFirstRequest() async throws {
        let model = try makeLibrary()
        let first = try addBook(to: model)
        let second = try addBook(to: model, named: "Return.html", holding: Self.page(news: Self.news).body)
        OnePageServer.page.value = nil
        let now = Date(timeIntervalSince1970: 1_790_100_000)
        let scheduler = WebReloadScheduler(.init(
            now: { now }, sleep: { _ in }, isLowPowerMode: { false }, network: network, worksOnItsOwn: false
        ))
        let tried = await scheduler.reloadDueBooks(in: model)
        XCTAssertEqual(tried.map(\.bookID), [first.id])
        XCTAssertEqual(tried.first?.outcome, .kept(""))
        XCTAssertEqual(scheduler.dueBooks(in: model, at: now).map(\.id), [first.id, second.id])
    }

    /// The files of a book that only the listener reloads are the sync's to bring back, also at a launch where sync hasn't
    /// begun yet. Where sync is off, only the address has them: the book comes from there, and stays one that the listener
    /// alone reloads (FU111).
    func testABookReloadedByHandIsFetchedOnlyWhereSyncIsOff() async throws {
        let model = try makeLibrary(), preferences = TextMouthRuntime.current.preferences, wasOn = SyncActivity.isOn
        let book = try addBook(to: model, every: nil)
        addTeardownBlock {
            SyncActivity.set(wasOn)
            SyncPreferences.storeID.write(nil, to: preferences)
        }
        try lose(book)
        OnePageServer.page.value = Self.page(news: Self.news)

        SyncActivity.set(false)
        for (storeID, isOn) in [(UUID(), false), (nil, true)] as [(UUID?, Bool)] {
            SyncPreferences.storeID.write(storeID, to: preferences)
            SyncActivity.set(isOn)
            let files = await model.lookForWebBook(book.id)
            XCTAssertEqual(files, .here)
            XCTAssertEqual(model.bookByID(book.id), book)
            XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
        }

        SyncActivity.set(false)
        let refused = await refusal(of: book, in: model)
        XCTAssertNil(refused)
        try assertIsBack(book, in: model, with: "sails at six", every: nil)
    }

    /// The new address serves a changed article with the exact same tag.
    /// The server would reply 304 if the earlier tag were sent to it.
    func testASyncedAddressIsAskedWithoutThePreviousServersTag() async throws {
        let model = try makeLibrary()
        var book = try addBook(to: model)
        let moved = Self.address.appendingPathComponent("new")
        let source = SyncSourceValue(address: moved, reload: 6)
        XCTAssertTrue(SyncBookValues.set(.source, to: SyncValueCoding.json(source), in: &book))
        model.library.books = [book]
        OnePageServer.page.value = Self.page(news: Self.news)

        let answer = await model.reloadFromWeb(bookID: book.id, network: network)
        guard case .updated = answer else { return XCTFail("\(answer)") }
        XCTAssertEqual(OnePageServer.validators.value, [nil])
        try assertIsBack(book, in: model, with: "sails at six")
        XCTAssertEqual(try row(book, in: model).webSource?.address, moved)

        // The second request can use the validator this address returned.
        let again = await model.reloadFromWeb(bookID: book.id, network: network)
        guard case .unchanged = again else { return XCTFail("\(again)") }
        XCTAssertEqual(OnePageServer.validators.value, [nil, OnePageServer.etag])
    }

    /// Two mirrors can serve the same archive today and differ tomorrow.
    /// A check of one must not count as a check of the other.
    func testAnArchiveCheckOnlyCoversTheSameURL() async throws {
        let model = try makeLibrary()
        let first = try addBook(to: model)
        let other = try addBook(to: model, named: "Return.html", holding: Self.page(news: Self.news).body)
        let address = Self.address.appendingPathComponent("Routes.zip")
        let mirror = try XCTUnwrap(URL(string: address.absoluteString + "/"))
        for (book, url, member) in [(first, address, "Ferry.html"), (other, mirror, "Return.html")] {
            model.updateBook(id: book.id) {
                $0.webSource?.address = url
                $0.webSource?.archiveMember = [member]
                $0.webSource?.digest = "same-archive"
            }
        }
        OnePageServer.page.value = Self.page()
        let now = Date(timeIntervalSince1970: 1_790_100_000)
        let answer = await model.reloadFromWeb(bookID: first.id, network: network, now: now)
        guard case .unchanged = answer else { return XCTFail("\(answer)") }
        XCTAssertEqual(try row(first, in: model).webSource?.lastChecked, now)
        XCTAssertEqual(try row(other, in: model).webSource?.lastChecked, other.webSource?.lastChecked)
    }

    // MARK: Stopping a download

    /// The scheduled reload must leave a waiting question to its listener.
    /// A later answer cannot take a copy after its source changed.
    func testAQuestionHoldsJustItsBookUntilAnswered() async throws {
        let model = try makeLibrary(), first = try addBook(to: model)
        let other = try addBook(to: model, named: "Return.html", holding: Self.page(news: Self.news).body)
        model.updateBook(id: first.id) { $0.webSource?.etag = nil }
        OnePageServer.page.value = Self.signIn
        guard case .asks(let question) = await model.reloadFromWeb(bookID: first.id, network: network) else {
            return XCTFail("the sign-in page should wait for an answer")
        }
        let second = await model.reloadFromWeb(bookID: first.id, network: network, origin: .scheduled)
        XCTAssertEqual(second, .kept(""))
        XCTAssertEqual(OnePageServer.validators.value.count, 1)
        let free = await model.reloadFromWeb(bookID: other.id, network: network)
        XCTAssertEqual(free, .unchanged(WebSourceWording.unchanged(bookTitle: other.title)))

        // Clearing the interval while the question waited must survive.
        model.updateBook(id: first.id) { $0.webSource?.reloadHours = nil }
        let answered = await model.finishReload(question, replacing: true)
        XCTAssertEqual(answered, .kept(WebSourceWording.changedWhileReloading(bookTitle: first.title)))
        XCTAssertEqual(try row(first, in: model).md5Hash, first.md5Hash)
        XCTAssertNil(try row(first, in: model).webSource?.reloadHours)
        XCTAssertFalse(FileManager.default.fileExists(atPath: question.download.folder.path))
        OnePageServer.page.value = Self.page()
        let again = await model.reloadFromWeb(bookID: first.id, network: network)
        XCTAssertEqual(again, .unchanged(WebSourceWording.unchanged(bookTitle: first.title)))
    }

    /// Book Settings can go away without answering its
    /// question. No other owner should then keep the book busy.
    func testClosingAnUnansweredQuestionLetsTheBookReloadAgain() async throws {
        let model = try makeLibrary(), book = try addBook(to: model)
        model.updateBook(id: book.id) { $0.webSource?.etag = nil }
        OnePageServer.page.value = Self.signIn
        let sheet = WebReloadModel(book: book, library: model, network: network, announce: { _ in })
        await sheet.reload()
        XCTAssertNotNil(sheet.question)
        sheet.question = nil
        OnePageServer.page.value = Self.page()
        let again = await model.reloadFromWeb(bookID: book.id, network: network)
        XCTAssertEqual(again, .unchanged(WebSourceWording.unchanged(bookTitle: book.title)))
        XCTAssertEqual(OnePageServer.validators.value.count, 2)
    }

    /// A page the server starts sending and never finishes.
    private func holdPageOpen() {
        var page = Self.page(news: Self.news)
        page.holdsOpen = true
        OnePageServer.page.value = page
    }

    /// Cancel in Add from URL must reach the same download session,
    /// without handing even the start of a file to the import.
    func testCancelWhileAddingAWebPageStopsTheRequest() async throws {
        let model = try makeLibrary()
        holdPageOpen()
        let sheet = AddFromURLModel(library: model, folderPath: "", network: network, announce: { _ in })
        sheet.address = Self.address.absoluteString
        let work = try XCTUnwrap(sheet.add())
        let started = await eventually { OnePageServer.started.value }
        sheet.cancel()
        await work.value
        let stopped = await eventually { OnePageServer.stopped.value }
        XCTAssertTrue(started)
        XCTAssertTrue(stopped)
        XCTAssertFalse(sheet.isWorking)
        XCTAssertFalse(sheet.isAdded)
        XCTAssertNil(sheet.failureMessage)
        XCTAssertNil(model.bookAdded(fromWebAddress: Self.address))
    }

    /// A server sends the first byte but never finishes. Stop it from
    /// Book Settings without losing the stored page, places or history.
    func testCancelDownloadStopsTheRequestAndKeepsTheLocalBook() async throws {
        let model = try makeLibrary()
        let book = try addBook(to: model)
        let before = try Data(contentsOf: book.bookFileURL)
        // Other books can be downloading at the same time. Create one
        // such folder so even an isolated run checks whose files go.
        let root = MachineLocalPaths.webDownloads
        let other = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: other) }
        let earlier = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
        holdPageOpen()
        var said: [String] = []
        let reload = WebReloadModel(book: book, library: model, network: network, announce: { said.append($0) })
        let work = Task { await reload.reload() }
        guard await eventually({ OnePageServer.started.value }) else {
            work.cancel()
            await work.value
            return XCTFail("The server never sent its first byte")
        }
        XCTAssertTrue(reload.canCancel)
        XCTAssertTrue(reload.isWorking)
        reload.cancelDownload()
        let stopped = await eventually { OnePageServer.stopped.value }
        if !stopped { work.cancel() }
        await work.value

        XCTAssertTrue(stopped)
        XCTAssertFalse(reload.isWorking)
        XCTAssertFalse(reload.canCancel)
        XCTAssertFalse(reload.messageIsFailure)
        XCTAssertEqual(said, [WebSourceWording.working, "The download was stopped."])
        XCTAssertEqual(reload.message, said.last)
        let kept = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(kept.webSource, book.webSource)
        XCTAssertEqual(kept.readingPosition, book.readingPosition)
        XCTAssertEqual(kept.bookmarks, book.bookmarks)
        XCTAssertEqual(try Data(contentsOf: kept.bookFileURL), before)
        let remaining = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
        XCTAssertTrue(remaining.contains(other.lastPathComponent))
        XCTAssertTrue(remaining.subtracting(earlier).isEmpty, "Cancelling left another download folder behind")

        // Another Reload must now make a fresh request.
        OnePageServer.page.value = Self.page()
        await reload.reload()
        XCTAssertEqual(reload.message, WebSourceWording.unchanged(bookTitle: book.title))
        XCTAssertEqual(OnePageServer.validators.value.count, 2)
    }

    /// Menu, key and VoiceOver actions share this command. A second press
    /// on the same book must cancel, never start another request.
    func testSecondReloadCommandCancelsOnlyItsBookAndSaysSoOnce() async throws {
        let model = try makeLibrary()
        let book = try addBook(to: model)
        holdPageOpen()
        var said: [String] = []
        let work = Task {
            await model.reloadFromWebSayingOutcome(bookID: book.id, network: self.network) { said.append($0) }
        }
        guard await eventually({ OnePageServer.started.value }) else {
            work.cancel()
            _ = await work.value
            return XCTFail("Reload did not reach the stub")
        }
        XCTAssertNil(model.cancelWebDownload(for: UUID()))
        // A mistaken second request would get a normal answer, so the
        // test can still finish and report it without waiting for a timeout.
        OnePageServer.page.value = Self.page()
        let result = await model.reloadFromWebSayingOutcome(bookID: book.id, network: network) { said.append($0) }
        let stopped = await eventually { OnePageServer.stopped.value }
        if !stopped { work.cancel() }
        _ = await work.value
        XCTAssertTrue(stopped)
        XCTAssertEqual(result, "The download was stopped.")
        XCTAssertEqual(said, ["Checking the address… To stop the download, choose Reload from Web again.", result])
        XCTAssertEqual(OnePageServer.validators.value.count, 1)
        XCTAssertEqual(model.bookByID(book.id)?.webSource, book.webSource)
    }

    /// Cancelling the scheduler's task must also stop its child transfer
    /// and leave the address eligible for the next turn.
    func testScheduledReloadPassesCancellationToTheDownload() async throws {
        let model = try makeLibrary()
        let book = try addBook(to: model)
        holdPageOpen()
        let work = Task {
            await model.reloadFromWeb(bookID: book.id, network: self.network, origin: .scheduled)
        }
        let started = await eventually { OnePageServer.started.value }
        work.cancel()
        let outcome = await work.value
        let stopped = await eventually { OnePageServer.stopped.value }
        XCTAssertTrue(started)
        XCTAssertTrue(stopped)
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertTrue(model.webDownloads.isEmpty)
        XCTAssertEqual(model.bookByID(book.id)?.webSource, book.webSource)
    }

    // MARK: Readers

    /// What VoiceOver is asked to say until `isOpened`, when a reader made just now shows its book, or why it can't.
    private func saidUntil(_ isOpened: @escaping @MainActor () -> Bool) async -> [String] {
        var said: [String] = []
        let poster = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in said.append(announcement.message) }
        defer { VoiceOverAnnouncer.poster = poster }
        let ended = await eventually(timeout: 60, isOpened)
        XCTAssertTrue(ended, "the reader never finished opening the book")
        return said
    }

    /// Settings of the test's own.
    private func settings() -> SettingsViewModel {
        SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: makeSandboxedPreferences("lost-web-books")
        )
    }

    /// Makes one stopped reader, which fetches from `network` as the app does through the sync's center.
    @MainActor
    private struct ReaderFixture {
        let book: Book
        let library: LibraryViewModel
        let settings: SettingsViewModel
        let network: FeedNetwork

        fileprivate func makeReader() -> ReaderViewModel {
            let library = library, network = network
            let storage = StoreBookStorage(wrapping: LocalBookStorage(), isSyncOn: { false }, fetcher: { package, _ in
                try await library.loadWebBook(package.bookID, network: network)
            })
            let reader = ReaderViewModel(
                book: book, libraryViewModel: library, settingsViewModel: settings, notificationCenter: NotificationCenter(),
                cloud: ReaderCloudServices(storage: storage, states: BookCloudStates())
            )
            reader.silenceSpeechForTesting()
            return reader
        }
    }
}

/// Answers every request with the page the test gives it, or with 304 to that page's own validator; without a page, as a
/// device without a connection. No request reaches the network.
private final class OnePageServer: URLProtocol, @unchecked Sendable {
    /// What the server has at every address.
    struct Page: Sendable {
        var type: String
        var body: String
        /// A document or archive has bytes that are not UTF-8.
        var data: Data?
        /// Hold the connection after the first byte for a Cancel test.
        var holdsOpen = false
    }

    static let etag = "\"v1\""
    static let page = LockedValue<Page?>(nil)
    /// The validator each request answered so far came with; nil for one without.
    static let validators = LockedValue<[String?]>([])
    /// Only the incomplete response records a start and stop.
    static let started = LockedValue(false)
    static let stopped = LockedValue(false)
    private let holding = LockedValue(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    /// A task cancellation must reach URLSession's request.
    override func stopLoading() {
        if holding.value { Self.stopped.value = true }
    }

    override func startLoading() {
        guard let page = Self.page.value, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let validator = request.value(forHTTPHeaderField: "If-None-Match")
        Self.validators.value.append(validator)
        let unchanged = validator == Self.etag && !page.holdsOpen
        let body = unchanged ? Data() : (page.data ?? Data(page.body.utf8))
        guard let response = HTTPURLResponse(
            url: url, statusCode: unchanged ? 304 : 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": page.type, "Content-Length": String(body.count), "ETag": Self.etag]
        ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if page.holdsOpen {
            holding.value = true
            client?.urlProtocol(self, didLoad: body.prefix(1))
            Self.started.value = true
            return
        }
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
