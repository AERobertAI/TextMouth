import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds
@testable import TextMouthParsers

/// Add from URL… and Reload from end to end (FR67): a page is added in
/// reader mode with its address; an address already added, and a failure,
/// stay in the sheet; a reload finds the copy unchanged by a 304 or by its
/// digest, replaces it with a changed one, and never replaces it with an
/// error, a file of another kind, or, unasked, a page of far less text; and
/// an edit of the text survives a reload as a copy. Every request is
/// answered by a stub server: none reaches the network.
@MainActor
final class WebReloadTests: CloudMaintenanceTestCase {
    /// The stub server of one test: XCTest makes a case of its own for each
    /// test, so each test has a server of its own. Constants that are
    /// `Sendable`, so the nonisolated set-up and tear-down reach them.
    private nonisolated let server = FeedStubServer()
    /// A network whose requests the stub servers answer.
    private nonisolated let network = FeedNetwork.stubbed(protocolClasses: [FeedStubProtocol.self])
    /// What the sheet said aloud.
    private var said: [String] = []

    override func tearDownWithError() throws {
        server.stop()
        try super.tearDownWithError()
    }

    // MARK: - Fixtures

    /// An answer serving `html` as a web page, with `headers` besides.
    private func page(_ html: String, headers: [String: String] = [:]) -> StubResponse {
        var all = ["Content-Type": "text/html; charset=utf-8"]
        all.merge(headers) { _, given in given }
        return StubResponse(headers: all, body: Data(html.utf8))
    }

    /// A page that asks its visitor to sign in: a few words, no article.
    private static let signIn = "<html><head><title>Sign in - Harbour Gazette</title></head><body><h1>Sign in</h1><p>Enter your password to go on reading.</p></body></html>"

    /// A library model with no books, whose deletions stay out of the Trash.
    private func makeLibrary() -> LibraryViewModel {
        keepDeletionsOutOfTheTrash()
        return makeModel(with: [], folders: [BookFolder(name: folderPath)])
    }

    /// The sheet's model adding to `model`, speaking into `said`; with
    /// `addsToReadingList`, as at the Reading List, its book joins that list (FU64).
    private func makeSheet(for model: LibraryViewModel, addsToReadingList: Bool = false) -> AddFromURLModel {
        AddFromURLModel(
            library: model, folderPath: folderPath, addsToReadingList: addsToReadingList,
            network: network, notePause: .milliseconds(50),
            announce: { [weak self] in self?.said.append($0) }
        )
    }

    /// Adds the page or file at `path` through the sheet's model and waits
    /// for the import of the `count` books it brings; the last of them as
    /// the library holds it.
    @discardableResult
    private func addPage(
        _ path: String, to model: LibraryViewModel, addsToReadingList: Bool = false, bringing count: Int = 1
    ) async throws -> Book {
        let before = model.library.books.count
        let sheet = makeSheet(for: model, addsToReadingList: addsToReadingList)
        sheet.address = server.url(path).absoluteString
        await sheet.add()?.value
        XCTAssertTrue(sheet.isAdded, sheet.failureMessage ?? "the sheet added nothing")
        await waitFor("the page is imported", timeout: 60) { model.library.books.count == before + count }
        return try XCTUnwrap(model.library.books.last)
    }

    /// The text cached for `book`: its content.md, Markdown in which every
    /// ASCII punctuation mark is escaped (`MarkdownLiteral`), so a test
    /// looks for words with punctuation in their escaped form.
    private func cachedText(of book: Book) throws -> String {
        try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
    }

    /// The book `book` as the library holds it now.
    private func current(_ book: Book, in model: LibraryViewModel) throws -> Book {
        try XCTUnwrap(model.bookByID(book.id), "the book left the library")
    }

    // MARK: - Adding

    /// A pasted link stays in the sheet when the chosen folder has gone.
    /// The listener should hear why before a request leaves the device.
    func testRemovingTheFolderBeforeAddSkipsTheRequest() {
        let model = makeLibrary()
        let address = server.url("/harbour")
        let sheet = AddFromURLModel(
            library: model, folderPath: folderPath, address: address, network: network,
            announce: { [weak self] in self?.said.append($0) }
        )
        model.library.folders.removeAll()

        XCTAssertNil(sheet.add())
        XCTAssertTrue(server.requests.isEmpty)
        XCTAssertFalse(sheet.isWorking)
        XCTAssertFalse(sheet.isAdded)
        XCTAssertEqual(sheet.address, address.absoluteString)
        XCTAssertEqual(sheet.failureMessage, MoveToLibraryError.folderMissing.localizedDescription)
        XCTAssertEqual(said, [MoveToLibraryError.folderMissing.localizedDescription])
    }

    /// Replace the folder on the main actor before the download can return
    /// to it. A second folder at the old path must receive no book.
    func testReplacingTheFolderAfterAddStopsTheImport() async throws {
        let model = makeLibrary()
        server.serve("/harbour", page(WebTestPages.article()))
        let sheet = makeSheet(for: model)
        sheet.address = server.url("/harbour").absoluteString
        let work = try XCTUnwrap(sheet.add())
        model.library.folders = [BookFolder(name: folderPath)]
        await work.value

        XCTAssertEqual(server.requests(to: "/harbour").count, 1)
        XCTAssertFalse(sheet.isAdded)
        XCTAssertFalse(sheet.isWorking)
        XCTAssertTrue(model.library.books.isEmpty)
        XCTAssertEqual(sheet.failureMessage, MoveToLibraryError.folderMissing.localizedDescription)
        XCTAssertEqual(said.last, sheet.failureMessage)
    }

    /// A page added from its address is an HTML book read in reader mode,
    /// which records the address and what the server said of its copy; its
    /// working file is gone, and it names no source file.
    func testAPageIsAddedInReaderModeWithItsAddress() async throws {
        server.serve("/harbour/ferry", page(WebTestPages.article(), headers: ["ETag": "\"v1\""]))
        let model = makeLibrary()

        let book = try await addPage("/harbour/ferry", to: model)

        XCTAssertEqual(book.format, .html)
        XCTAssertEqual(book.title, "The Morning Ferry - Harbour Gazette")
        XCTAssertEqual(book.folderPath, folderPath)
        XCTAssertEqual(book.htmlReading, .article)
        XCTAssertNil(book.sourceFilePath)
        let source = try XCTUnwrap(book.webSource)
        XCTAssertEqual(source.address, server.url("/harbour/ferry"))
        XCTAssertEqual(source.etag, "\"v1\"")
        XCTAssertEqual(source.digest?.count, 64)
        XCTAssertNotNil(source.lastChecked)
        XCTAssertNil(source.lastProblem)
        let text = try cachedText(of: book)
        XCTAssertTrue(text.contains(MarkdownLiteral.escaped("Paragraph 6: the harbour ferry")))
        XCTAssertTrue(text.contains(MarkdownLiteral.escaped("From \(server.host)")))
        XCTAssertFalse(text.contains("Most read"), "the sidebar was read")
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.webSource?.address, server.url("/harbour/ferry"))
        // The page as fetched is the book's file, so Whole page needs no network.
        XCTAssertTrue(try String(contentsOf: book.bookFileURL, encoding: .utf8).contains("Most read"))
        XCTAssertEqual(said.first, "Checking the address…")
        XCTAssertEqual(debugLogLines(containing: "WEB_ADDED: \(server.host): fetched html").count, 1)
    }

    /// A page added while the Reading List is shown also joins the end of the
    /// reading list, as a file chosen there does; one added anywhere else
    /// does not (FU64).
    func testAPageAddedAtTheReadingListJoinsIt() async throws {
        server.serve("/harbour/ferry", page(WebTestPages.article()))
        server.serve("/harbour/tram", page(WebTestPages.article(about: "the evening tram", title: "The Evening Tram")))
        let model = makeLibrary()

        let elsewhere = try await addPage("/harbour/tram", to: model)
        XCTAssertTrue(model.readingList.bookIDs.isEmpty, "a page added away from the list joined it")
        let atList = try await addPage("/harbour/ferry", to: model, addsToReadingList: true)

        XCTAssertEqual(model.readingList.bookIDs, [atList.id])
        XCTAssertFalse(model.readingList.bookIDs.contains(elsewhere.id))
    }

    /// Add from URL hands an ordinary download to the web import and a
    /// ZIP to the file import. Both must pass on the sheet's destination.
    func testDownloadedFileAndArchiveJoinTheReadingListInOrder() async throws {
        useAfterImportingBehavior(.keepOriginal)
        let zip = try makeTemporaryZip(prefix: "WebReadingList", entries: [
            "Invoices.txt": Data("Four cartons arrived on Monday.".utf8)
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        server.serve("/orders.txt", StubResponse(headers: ["Content-Type": "text/plain"], body: Data("Order 78.".utf8)))
        server.serve("/records.zip", StubResponse(headers: ["Content-Type": "application/zip"], body: try Data(contentsOf: zip)))
        let model = makeLibrary()

        let file = try await addPage("/orders.txt", to: model, addsToReadingList: true)
        let member = try await addPage("/records.zip", to: model, addsToReadingList: true)

        XCTAssertNotNil(file.webSource)
        XCTAssertNil(member.sourceFilePath, "the working copy is swept after import")
        // The library's row and the book's own record both name the file inside the archive.
        for source in [member.webSource, try BookInfo.load(from: member.tmbDirectory).metadata.webSource] {
            XCTAssertEqual(source?.address, server.url("/records.zip"))
            XCTAssertEqual(source?.archiveMember, ["Invoices.txt"])
        }
        XCTAssertEqual([file.folderPath, member.folderPath], [folderPath, folderPath])
        XCTAssertEqual(model.readingList.bookIDs, [file.id, member.id])
    }

    /// A ZIP in a server reply. A nested archive's temporary directory
    /// changes between requests, even when every member has the same name.
    private func archive(_ entries: [String: Data]) throws -> StubResponse {
        let file = try makeTemporaryZip(prefix: "WebReload", entries: entries)
        defer { try? FileManager.default.removeItem(at: file) }
        return StubResponse(headers: ["Content-Type": "application/zip"], body: try Data(contentsOf: file))
    }

    /// Only the book asked for is reloaded, by its whole path through
    /// both archives. A namesake must never take a missing book's place.
    func testReloadFindsOneBookInsideTheSameNestedArchive() async throws {
        let path = "/rounds.zip"
        let first = try archive(["Shop/Orders.txt": Data("Seven parcels arrived.".utf8)])
        let second = try archive(["Shop/Orders.txt": Data("Nine parcels arrived.".utf8)])
        let other = Data("Four crates on order.".utf8)
        server.serve(path,
            try archive(["North.zip": first.body]),
            try archive(["North.zip": second.body, "Shop/Orders.txt": other]),
            try archive(["South.zip": first.body, "Shop/Orders.txt": other]))
        let model = makeLibrary()
        let book = try await addPage(path, to: model)
        XCTAssertEqual(book.webSource?.address, server.url(path))
        let result = await model.reloadFromWeb(bookID: book.id, network: network)
        guard case .updated = result else { return XCTFail("the new orders were not read: \(result)") }
        let updated = try current(book, in: model)
        XCTAssertTrue(try cachedText(of: updated).contains("Nine parcels arrived"))
        XCTAssertEqual(model.library.books.map(\.id), [book.id])

        let missing = await model.reloadFromWeb(bookID: book.id, network: network)
        guard case .kept = missing else { return XCTFail("another file replaced the missing book") }
        let kept = try current(book, in: model)
        XCTAssertEqual(kept.webSource?.lastProblem, WebSourceWording.missingArchiveBook)
        XCTAssertEqual(kept.tmbDirectoryName, updated.tmbDirectoryName)
        XCTAssertEqual(kept.webSource?.digest, updated.webSource?.digest)
        XCTAssertTrue(try cachedText(of: kept).contains("Nine parcels arrived"))
        XCTAssertEqual(model.library.books.map(\.id), [book.id])
    }

    /// An archive changes with any of its books. One whose own file is the
    /// same keeps its package, with an edit of its text, and isn't said to
    /// be updated. The next request sends the new archive's validators.
    func testABookStaysWhenOnlyAnotherInItsArchiveChanged() async throws {
        let path = "/rounds.zip", orders = Data("Seven parcels arrived.".utf8)
        var changed = try archive(["Orders.txt": orders, "Rota.txt": Data("Late shift on Friday.".utf8)])
        changed.headers["ETag"] = "\"v2\""
        server.serve(path, try archive(["Orders.txt": orders, "Rota.txt": Data("Early shift on Friday.".utf8)]), changed, changed)
        let model = makeLibrary()
        try await addPage(path, to: model, bringing: 2)
        let same = try XCTUnwrap(model.bookAdded(fromWebAddress: server.url(path), archiveMember: ["Orders.txt"]))
        let other = try XCTUnwrap(model.bookAdded(fromWebAddress: server.url(path), archiveMember: ["Rota.txt"]))

        let kept = await model.reloadFromWeb(bookID: same.id, network: network)
        XCTAssertEqual(kept, .unchanged(WebSourceWording.unchanged(bookTitle: same.title)))
        let after = try current(same, in: model)
        XCTAssertEqual(after.tmbDirectoryName, same.tmbDirectoryName, "the same file took the book's place")
        XCTAssertEqual(after.webSource?.etag, "\"v2\"")
        XCTAssertNotEqual(after.webSource?.digest, same.webSource?.digest, "the archive's new digest was not kept")
        XCTAssertEqual(after.webSource?.lastChanged, same.webSource?.lastChanged)

        let updated = await model.reloadFromWeb(bookID: other.id, network: network)
        XCTAssertEqual(updated, .updated(WebSourceWording.updated(bookTitle: other.title)))
        XCTAssertTrue(try cachedText(of: try current(other, in: model)).contains("Late shift"))
        XCTAssertEqual(model.library.books.count, 2)
    }

    /// A reload already cancelled in the queue must not try to open the
    /// downloaded file. It may already have been swept.
    func testCancelledArchiveReloadStopsBeforeOpeningTheFile() throws {
        let file = try makeSandboxDirectory("Cancelled archive").appendingPathComponent("gone.zip")
        let origin = try WebImportOrigin(source: WebSource(address: server.url("/gone.zip"))).inArchive(at: [])
        let cancellation = ImportCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) {
            try FileImportService.reloadArchive(at: file, web: origin, toFolder: "", observer: nil)
        }) { XCTAssertTrue($0 is ImportCancelled) }
    }

    /// A whole DAISY ZIP and a batch of books are different sources,
    /// including when one of the batch's books is another DAISY book.
    func testAnArchiveOfOneDAISYBookKeepsItsAddressAndRefusesABatch() async throws {
        let daisy = try archive(DAISYPackageFixtures.packageBook.mapValues { Data($0.utf8) })
        server.serve("/times.zip", daisy, daisy, try archive(["Notes.txt": Data("Office hours.".utf8)]))
        let model = makeLibrary()
        let book = try await addPage("/times.zip", to: model)
        XCTAssertEqual(book.format, .daisy)
        XCTAssertEqual(book.webSource?.address, server.url("/times.zip"))
        let same = await model.reloadFromWeb(bookID: book.id, network: network)
        guard case .unchanged = same else { return XCTFail("the same archive was read again: \(same)") }
        let batch = await model.reloadFromWeb(bookID: book.id, network: network)
        guard case .kept = batch else { return XCTFail("a batch replaced the DAISY book: \(batch)") }
        XCTAssertEqual(try current(book, in: model).tmbDirectoryName, book.tmbDirectoryName)
        XCTAssertEqual(model.library.books.map(\.id), [book.id])
    }

    /// A page is named by its own title, its white space run together, not
    /// by the name its file was given from the address; a page that names
    /// no title is named by its address, as any file is.
    func testAPageIsNamedByItsOwnTitleOrElseByItsAddress() async throws {
        let title = "<title>The Morning Ferry - Harbour Gazette</title>"
        server.serve("/harbour/spaced", page(WebTestPages.article().replacingOccurrences(of: title, with: "<title>\n  The Morning\n   Ferry </title>")))
        server.serve("/harbour/untitled", page(WebTestPages.article().replacingOccurrences(of: title, with: "")))
        let model = makeLibrary()

        let spaced = try await addPage("/harbour/spaced", to: model)
        let untitled = try await addPage("/harbour/untitled", to: model)

        XCTAssertEqual(spaced.title, "The Morning Ferry")
        XCTAssertEqual(untitled.title, "untitled")
    }

    /// A digest reads the same bytes as the book, even when the article's
    /// heading differs from the page title or the search finds no article.
    func testWebReadingKeepsTheOriginalTitleAndMarkdownBytes() throws {
        let request = HTMLArticleRequest(sourceURL: WebTestPages.address)
        for (html, title) in [(WebTestPages.article(), "The Morning Ferry - Harbour Gazette"), (WebTestPages.links, "Links")] {
            for choice in [request, nil] {
                let page = try HTMLReaderMode.webReading(of: html, as: choice)
                let expected = try HTMLToMarkdownConverter.convert(
                    HTMLReaderMode.reading(of: html, as: choice), stripDuplicateNavigation: true, includesPages: false
                )
                XCTAssertEqual(page.title, title)
                XCTAssertEqual(Data(page.text.utf8), Data(expected.utf8))
            }
        }
    }

    /// An address a book already came from is the same address however it
    /// is written, and is no longer refused (FU24): the sheet fetches it,
    /// and its import asks what a duplicate file asks, naming that book
    /// (`WebReloadScheduleTests` answers the question). Keeping neither
    /// leaves the library as it was.
    func testAnAddressAlreadyAddedAsksAsADuplicate() async throws {
        server.serve("/harbour/ferry", page(WebTestPages.article()))
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)
        for written in [server.url("/harbour/ferry").absoluteString, server.insecureURL("/harbour/ferry/").absoluteString + "#comments"] {
            let url = try XCTUnwrap(FeedAddress.normalized(written), written)
            XCTAssertEqual(model.bookAdded(fromWebAddress: url)?.id, book.id, written)
            XCTAssertNil(model.bookAdded(fromWebAddress: url, besides: book.id), written)
        }

        let sheet = makeSheet(for: model, addsToReadingList: true)
        sheet.address = server.url("/harbour/ferry").absoluteString
        await sheet.add()?.value
        XCTAssertNil(sheet.failureMessage)
        XCTAssertTrue(sheet.isAdded)
        await waitFor("the duplicate's question", timeout: 60) { model.importDecisions.current != nil }
        let decision = try XCTUnwrap(model.importDecisions.current)
        guard case .duplicate(let duplicate) = decision.kind else {
            return XCTFail("the import asked something else")
        }
        XCTAssertEqual(duplicate.existing.id, book.id)
        XCTAssertEqual(model.answerImportDecision(decision.id, with: .cancel).failureMessage, nil)
        XCTAssertEqual(model.library.books.map(\.id), [book.id])
        XCTAssertTrue(model.readingList.bookIDs.isEmpty)
    }

    /// A failure stays in the sheet, in the one wording, said once; nothing
    /// is added. An address that names none can't be added at all.
    func testAFailureStaysInTheSheet() async throws {
        server.serve("/gone", StubResponse(status: 404))
        server.serve("/setup", StubResponse(headers: ["Content-Type": "application/x-msdownload"], body: Data(count: 64)))
        let model = makeLibrary()

        let sheet = makeSheet(for: model, addsToReadingList: true)
        XCTAssertFalse(sheet.canAdd)
        sheet.address = "not an address at all"
        XCTAssertFalse(sheet.canAdd)
        XCTAssertNil(sheet.add())

        sheet.address = server.url("/gone").absoluteString
        XCTAssertTrue(sheet.canAdd)
        await sheet.add()?.value
        XCTAssertEqual(sheet.failureMessage, "The server says nothing is at that address (error 404).")
        XCTAssertEqual(said.last, "The server says nothing is at that address (error 404).")
        XCTAssertFalse(sheet.isAdded)
        XCTAssertFalse(sheet.isWorking)

        sheet.address = server.url("/setup").absoluteString
        await sheet.add()?.value
        XCTAssertEqual(sheet.failureMessage, "TextMouth can't read the kind of file at that address.")
        XCTAssertEqual(model.library.books.count, 0)
        XCTAssertTrue(model.readingList.bookIDs.isEmpty)
        XCTAssertEqual(debugLogLines(containing: "WEB_ADD_FAILED: \(server.host):").count, 2)
    }

    /// The sheet warns of plain http and of the listener's own network, and
    /// says each warning once typing pauses: never while an address is still
    /// being typed (its first letter alone reads as a name on that network),
    /// and not again for the next address that calls for it.
    func testTheSheetWarnsOfPlainHTTPAndLocalAddresses() async {
        let sheet = makeSheet(for: makeLibrary())
        XCTAssertEqual(sheet.notes, [])
        sheet.address = "example.com/essay"
        XCTAssertEqual(sheet.url?.absoluteString, "https://example.com/essay")
        XCTAssertEqual(sheet.notes, [])

        sheet.address = "e"
        XCTAssertEqual(sheet.notes, [AddFromURLWording.localNote])
        sheet.addressChanged()
        sheet.address = "example.com"
        await sheet.addressChanged().value
        XCTAssertEqual(said, [], "a warning was said while the address was typed")

        sheet.address = "http://nas.local/books/ledger.epub"
        XCTAssertEqual(sheet.notes, [AddFromURLWording.insecureNote, AddFromURLWording.localNote])
        await sheet.addressChanged().value
        XCTAssertEqual(said, [AddFromURLWording.insecureNote + " " + AddFromURLWording.localNote])
        sheet.address = "http://nas.local/books/other.epub"
        await sheet.addressChanged().value
        XCTAssertEqual(said.count, 1, "the same warnings were said again: \(said)")
    }

    /// An archive downloaded by Add from URL skips "After Importing a Book"
    /// when the setting is Ask Each Time: no original-file question is queued
    /// for TextMouth's own working copy (only the folder question for several
    /// books), while a chosen file imported through `importFiles` still asks (B43).
    func testAnArchiveFromAddFromURLSkipsAfterImportingWithAsk() async throws {
        useAfterImportingBehavior(.askEachTime)
        let model = makeLibrary()
        let zip = try makeTemporaryZip(prefix: "WebArchiveAsk", entries: [
            "Harbour Notes.txt": Data("High water at noon on Friday.".utf8),
            "Lightship Log.txt": Data("Clear visibility across the channel.".utf8),
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        server.serve("/shelf-ask.zip", StubResponse(headers: ["Content-Type": "application/zip"], body: try Data(contentsOf: zip)))

        guard case .download(let download) = try await WebFetcher.fetch(
            WebSource(address: server.url("/shelf-ask.zip")), conditional: false, network: network
        ) else {
            return XCTFail("no archive download")
        }
        defer { WebFetcher.discard(download) }
        XCTAssertTrue(download.isArchive)

        model.importWebDownload(download, toFolder: folderPath)
        await waitFor("the archive's books are imported", timeout: 60) {
            model.library.books.count == 2 && !model.isImporting
        }

        XCTAssertFalse(
            model.importDecisions.waiting.contains { $0.originalFile != nil },
            "Add from URL's working archive raised an After Importing a Book question"
        )
        XCTAssertEqual(model.importDecisions.waiting.count, 1, "only the multi-book folder question should wait")
        XCTAssertNotNil(model.importDecisions.current?.zipBatch)
        XCTAssertTrue(FileManager.default.fileExists(atPath: download.file.path))
        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)

        // A file chosen by the listener still asks under Ask Each Time.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("WebReloadChosenAsk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let chosen = scratch.appendingPathComponent("Pilot Almanac.txt")
        try Data("Soundings for the outer bar.".utf8).write(to: chosen)

        model.importFiles(urls: [chosen], toFolder: folderPath)
        await waitFor("the chosen file is imported", timeout: 60) {
            model.library.books.count == 3 && !model.isImporting
        }
        XCTAssertEqual(model.importDecisions.current?.originalFile?.url, chosen)
        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)
    }

    /// An archive downloaded by Add from URL skips "After Importing a Book"
    /// when the setting is Delete After Import: TextMouth's working copy is
    /// not deleted by the setting (it waits for Add from URL's own cleanup),
    /// while a chosen file imported through `importFiles` is still deleted (B43).
    func testAnArchiveFromAddFromURLSkipsAfterImportingWithDelete() async throws {
        useAfterImportingBehavior(.deleteAfterImport)
        let model = makeLibrary()
        let zip = try makeTemporaryZip(prefix: "WebArchiveDelete", entries: [
            "Tide Register.txt": Data("Low water at dusk in the basin.".utf8),
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        server.serve("/shelf-delete.zip", StubResponse(headers: ["Content-Type": "application/zip"], body: try Data(contentsOf: zip)))

        guard case .download(let download) = try await WebFetcher.fetch(
            WebSource(address: server.url("/shelf-delete.zip")), conditional: false, network: network
        ) else {
            return XCTFail("no archive download")
        }
        defer { WebFetcher.discard(download) }
        XCTAssertTrue(download.isArchive)

        model.importWebDownload(download, toFolder: folderPath)
        await waitFor("the archive's book is imported", timeout: 60) {
            model.library.books.count == 1 && !model.isImporting
        }

        XCTAssertTrue(model.importDecisions.isEmpty, "Delete After Import should ask nothing")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: download.file.path),
            "After Importing a Book deleted Add from URL's working archive"
        )

        // A file chosen by the listener is still deleted under Delete After Import.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("WebReloadChosenDelete-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let chosen = scratch.appendingPathComponent("Buoyage Notes.txt")
        try Data("Red buoys to starboard returning from sea.".utf8).write(to: chosen)

        model.importFiles(urls: [chosen], toFolder: folderPath)
        await waitFor("the chosen file is imported", timeout: 60) {
            model.library.books.count == 2 && !model.isImporting
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: chosen.path),
            "Delete After Import did not delete a chosen file"
        )
    }

    // MARK: - Reload: Unchanged

    /// A reload sends the copy's validators; a 304 leaves the book as it is
    /// and records the check.
    func testA304LeavesTheBookAndRecordsTheCheck() async throws {
        server.serve("/harbour/ferry", page(WebTestPages.article(), headers: ["ETag": "\"v1\""]), StubResponse(status: 304))
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)
        let text = try cachedText(of: book)
        let now = Date(timeIntervalSince1970: 1_900_000_000)

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network, now: now)

        XCTAssertEqual(outcome, .unchanged("“The Morning Ferry - Harbour Gazette” hasn't changed."))
        XCTAssertEqual(server.requests(to: "/harbour/ferry").last?.value(forHTTPHeaderField: "If-None-Match"), "\"v1\"")
        XCTAssertEqual(try current(book, in: model).webSource?.lastChecked, now)
        XCTAssertEqual(try cachedText(of: book), text)
    }

    /// A server without validators sends the page again: the same article
    /// under other furniture reads as the same text, so nothing is replaced.
    func testThePageAgainWithTheSameTextIsUnchanged() async throws {
        let later = WebTestPages.article().replacingOccurrences(of: "Storm warning for the strait", with: "Regatta results")
        server.serve("/harbour/ferry", page(WebTestPages.article()), page(later, headers: ["ETag": "\"v2\""]))
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)

        XCTAssertEqual(outcome, .unchanged("“The Morning Ferry - Harbour Gazette” hasn't changed."))
        let after = try current(book, in: model)
        XCTAssertEqual(after.tmbDirectoryName, book.tmbDirectoryName, "the package was replaced for the same text")
        XCTAssertEqual(after.webSource?.etag, "\"v2\"", "the new validator was not kept for the next reload")
        XCTAssertEqual(after.webSource?.digest, book.webSource?.digest)
    }

    /// The same page reloaded after the book's reading changed is unchanged:
    /// it is compared with the book's own copy read the same way, not with
    /// the digest of its text in the reading it was added in.
    func testThePageAgainAfterAnotherReadingIsUnchanged() async throws {
        server.serve("/harbour/ferry", page(WebTestPages.article()))
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)
        // Whole page now, as the Reading pop-up records it; the record keeps the article's digest.
        model.updateBook(id: book.id) { $0.htmlReading = .wholePage }

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)

        XCTAssertEqual(outcome, .unchanged("“The Morning Ferry - Harbour Gazette” hasn't changed."))
        XCTAssertEqual(try current(book, in: model).tmbDirectoryName, book.tmbDirectoryName, "the package was replaced for the same page")
    }

    // MARK: - Reload: Changed

    /// Cancel Download goes away when the transfer ends. The book must
    /// still turn away a second reload while the first copy is importing.
    func testASecondReloadWaitsThroughImport() async throws {
        let path = "/harbour/ferry"
        let changed = page(WebTestPages.article(about: "the return voyage"), headers: ["ETag": "\"v2\""])
        server.serve(path, page(WebTestPages.article()), changed, StubResponse(status: 304))
        let model = makeLibrary()
        let book = try await addPage(path, to: model)
        let gate = WorkGate()
        gate.arm()
        let queue = model.importOperationQueue
        queue.stepObserver = { step, _ in if step == .copying { gate.pass() } }
        defer { queue.stepObserver = nil }
        let first = Task { await model.reloadFromWeb(bookID: book.id, network: self.network) }
        await waitFor("the changed copy begins importing") { gate.wasReached }
        XCTAssertNil(model.cancelWebDownload(for: book.id))
        let second = await model.reloadFromWeb(bookID: book.id, network: network, origin: .scheduled)
        gate.release()
        let result = await first.value
        XCTAssertEqual(second, .kept(""))
        XCTAssertEqual(server.requests(to: path).count, 2, "only Add and the first reload should ask")
        guard case .updated = result else { return XCTFail("the first reload did not finish: \(result)") }
        let again = await model.reloadFromWeb(bookID: book.id, network: network)
        XCTAssertEqual(again, .unchanged(WebSourceWording.unchanged(bookTitle: book.title)))
    }

    /// The response carries the old schedule. It cannot put an hourly
    /// reload back after the listener asked for manual reloads.
    func testClearingAScheduleDuringDownloadKeepsItCleared() async throws {
        let gate = WorkGate()
        gate.arm()
        var changed = page(WebTestPages.article(about: "the return voyage"))
        changed.answerGate = gate
        server.serve("/harbour/ferry", page(WebTestPages.article()), changed)
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)
        let settings = WebReloadModel(book: book, library: model, network: network, announce: { _ in })
        settings.setReloadChoice(.everyHour)
        let first = Task { await model.reloadFromWeb(bookID: book.id, network: self.network, origin: .scheduled) }
        await waitFor("the hourly request arrives") { gate.wasReached }
        settings.setReloadChoice(.onlyWhenAsked)
        gate.release()
        let result = await first.value
        XCTAssertEqual(result, .kept(""))
        let after = try current(book, in: model)
        XCTAssertNil(after.webSource?.reloadHours)
        XCTAssertEqual(after.tmbDirectoryName, book.tmbDirectoryName)
    }

    /// A changed page replaces the book's copy under the same ID, read as
    /// the book was read, and the web record says when it changed.
    func testAChangedPageReplacesTheCopy() async throws {
        let changed = WebTestPages.article(paragraphs: 7, about: "the night mail boat")
        server.serve("/harbour/ferry", page(WebTestPages.article(), headers: ["ETag": "\"v1\""]), page(changed, headers: ["ETag": "\"v2\""]))
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)
        let now = Date(timeIntervalSince1970: 1_900_000_000)

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network, now: now)

        XCTAssertEqual(outcome, .updated("“The Morning Ferry - Harbour Gazette” was updated from the web."))
        XCTAssertEqual(model.library.books.count, 1)
        let after = try current(book, in: model)
        XCTAssertEqual(after.title, "The Morning Ferry - Harbour Gazette", "the new copy was named by its file")
        XCTAssertEqual(after.dateAdded, book.dateAdded)
        XCTAssertEqual(after.htmlReading, .article)
        XCTAssertEqual(after.webSource?.etag, "\"v2\"")
        XCTAssertEqual(after.webSource?.lastChanged, now)
        XCTAssertNotEqual(after.webSource?.digest, book.webSource?.digest)
        let text = try cachedText(of: after)
        XCTAssertTrue(text.contains(MarkdownLiteral.escaped("Paragraph 7: the night mail boat")))
        XCTAssertFalse(text.contains("the harbour ferry"))
        XCTAssertFalse(text.contains("Most read"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path), "the old copy was kept as an earlier version")
        XCTAssertEqual(debugLogLines(containing: "WEB_RELOADED: The Morning Ferry - Harbour Gazette (\(server.host))").count, 1)
    }

    /// An edit of the text survives a reload: it is kept beside the new
    /// text as a copy, as Replace Existing keeps one, and the outcome's one
    /// message says where (B85).
    func testAnEditOfTheTextSurvivesAReload() async throws {
        let changed = WebTestPages.article(paragraphs: 7, about: "the night mail boat")
        server.serve("/harbour/ferry", page(WebTestPages.article()), page(changed))
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)
        let edited = try cachedText(of: book) + "\n\nMy own note: check the winter timetable.\n"
        try edited.write(to: MarkdownCacheService.cacheURL(for: book), atomically: true, encoding: .utf8)

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)

        let after = try current(book, in: model)
        XCTAssertTrue(try cachedText(of: after).contains("the night mail boat"))
        let copies = LibraryIndexQuarantine.existingCopies(of: MarkdownCacheService.cacheURL(for: after), marker: TextMouthPaths.keptTextCopyMarker)
        XCTAssertEqual(copies.count, 1, "the edit was not kept beside the new text")
        let copy = try XCTUnwrap(copies.first)
        let kept = try String(contentsOf: copy, encoding: .utf8)
        XCTAssertTrue(kept.contains("My own note: check the winter timetable."))
        XCTAssertEqual(outcome, .updated(
            "“The Morning Ferry - Harbour Gazette” was updated from the web. "
                + "A copy of the text was saved in Book Settings under Kept Copies."
        ))
    }

    // MARK: - Reload: Never Replaced

    /// A reload whose import Cancel stops keeps the book and says so in
    /// words: it gave the bare error, "The operation couldn't be completed"
    /// with a name from the code in it (B85).
    func testAReloadThatCancelStopsSaysSoInWords() async throws {
        server.serve("/harbour/ferry", page(WebTestPages.article()), page(WebTestPages.article(paragraphs: 7, about: "the night mail boat")))
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)
        let queue = model.importOperationQueue
        queue.stepObserver = { step, _ in
            guard step == .copying else { return }
            DispatchQueue.main.sync { model.cancelImports() }
            try ImportCancellation.throwIfCancelled()
        }
        addTeardownBlock { queue.stepObserver = nil }

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)

        XCTAssertEqual(outcome, .kept("“The Morning Ferry - Harbour Gazette” stays as it was. Import cancelled."))
        let after = try current(book, in: model)
        XCTAssertEqual(after.webSource?.lastProblem, "Import cancelled.")
        XCTAssertEqual(after.tmbDirectoryName, book.tmbDirectoryName)
    }

    /// An error never replaces the copy: the book stays, and Book
    /// Settings can say why.
    func testAnErrorNeverReplacesTheCopy() async throws {
        server.serve("/harbour/ferry", page(WebTestPages.article()), StubResponse(status: 404, headers: ["Content-Type": "text/html"], body: Data("<html><body>Not here.</body></html>".utf8)), StubResponse(status: 503))
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)
        let text = try cachedText(of: book)

        let missing = await model.reloadFromWeb(bookID: book.id, network: network)

        let reason = "The server says nothing is at that address (error 404)."
        XCTAssertEqual(missing, .kept("“The Morning Ferry - Harbour Gazette” stays as it was. \(reason)"))
        XCTAssertEqual(try current(book, in: model).webSource?.lastProblem, reason)
        XCTAssertEqual(try cachedText(of: book), text)
        XCTAssertEqual(try current(book, in: model).tmbDirectoryName, book.tmbDirectoryName)

        let down = await model.reloadFromWeb(bookID: book.id, network: network)
        XCTAssertEqual(down, .kept("“The Morning Ferry - Harbour Gazette” stays as it was. \(server.host) couldn't send the file (error 503). Try again later."))
        XCTAssertEqual(try cachedText(of: book), text)
        XCTAssertEqual(debugLogLines(containing: "WEB_RELOAD_KEPT: The Morning Ferry - Harbour Gazette (\(server.host))").count, 2)
    }

    /// A file of another kind never replaces the copy.
    func testAFileOfAnotherKindNeverReplacesTheCopy() async throws {
        server.serve("/harbour/ferry", page(WebTestPages.article()), StubResponse(headers: ["Content-Type": "application/pdf"], body: Data("%PDF-1.7\n".utf8)))
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)
        let text = try cachedText(of: book)

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)

        let reason = "The address no longer gives a file of the same kind (HTML)."
        XCTAssertEqual(outcome, .kept("“The Morning Ferry - Harbour Gazette” stays as it was. \(reason)"))
        XCTAssertEqual(try current(book, in: model).webSource?.lastProblem, reason)
        XCTAssertEqual(try current(book, in: model).format, .html)
        XCTAssertEqual(try cachedText(of: book), text)
    }

    // MARK: - Narrated EPUBs (FMT46)

    /// An answer serving an EPUB that reads `words`, in one second of its
    /// publisher's narration when it `isNarrated`.
    private func epub(reading words: String, isNarrated: Bool) throws -> StubResponse {
        var book = NarratedEPUBFixture(documents: [
            .init("one", "<p id=\"a\">\(words)</p>", pars: isNarrated ? [.init("one.xhtml#a", 0, 1)] : nil),
        ])
        book.audio = [NarratedEPUBFixture.voice: ToneWriting.wave([.silence(1)], sampleRate: 8_000)]
        return epub(try Data(contentsOf: book.write(in: self)))
    }

    /// The audiobook made of a narrated EPUB takes the words of a changed
    /// copy, and stays an audiobook: a copy without the narration is another
    /// kind of file.
    func testANarratedEPUBReloadsAsAnAudiobook() async throws {
        server.serve(
            "/ferry.epub", try epub(reading: "The ferry left.", isNarrated: true),
            try epub(reading: "The ferry left late.", isNarrated: true), try epub(reading: "The ferry left late.", isNarrated: false)
        )
        let model = makeLibrary()
        let book = try await addPage("/ferry.epub", to: model)
        XCTAssertEqual(book.format, .audio)
        XCTAssertNil(book.sourceFilePath)

        let changed = await model.reloadFromWeb(bookID: book.id, network: network)

        guard case .updated = changed else { return XCTFail("the copy was refused: \(changed)") }
        XCTAssertEqual(try current(book, in: model).format, .audio)
        guard case .found(let transcript) = TranscriptStore.read(from: try current(book, in: model).tmbDirectory) else {
            return XCTFail("the reloaded audiobook has no transcript")
        }
        XCTAssertEqual(transcript.files.flatMap(\.sentences).map(\.text), ["The ferry left late."])

        let unread = await model.reloadFromWeb(bookID: book.id, network: network)

        XCTAssertEqual(unread, .kept(
            "“The Narrated Book” stays as it was. The address no longer gives a file of the same kind (Audio)."
        ))
        XCTAssertEqual(try current(book, in: model).format, .audio)
    }

    /// On the iPhone a played audiobook stays open behind the Library, so a
    /// reload closes its reader itself, once a changed copy is here (B192).
    /// The same copy, and one of another kind, leave it open. What the reload
    /// came to is said once the reader's screen has had time to leave.
    func testAChangedAudiobookClosesItsReaderOnTheIPhone() async throws {
        let first = try epub(reading: "The ferry left.", isNarrated: true)
        server.serve(
            "/ferry.epub", first, first, try epub(reading: "The ferry left late.", isNarrated: false),
            try epub(reading: "The ferry left late.", isNarrated: true)
        )
        let model = makeLibrary()
        let book = try await addPage("/ferry.epub", to: model)
        XCTAssertEqual(book.format, .audio)
        var closed: [UUID] = []
        model.openBookIDs = [book.id]
        model.closesReaders = true
        model.readerCloser = { [weak model] bookID in
            closed.append(bookID)
            model?.openBookIDs = []
        }

        let same = await model.reloadFromWeb(bookID: book.id, network: network)
        XCTAssertEqual(same, .unchanged(WebSourceWording.unchanged(bookTitle: book.title)))
        let unread = await model.reloadFromWeb(bookID: book.id, network: network)
        guard case .kept = unread else { return XCTFail("a copy without the narration was taken: \(unread)") }
        XCTAssertEqual(closed, [], "a reload that changed nothing closed the reader")

        let before = VoiceOverAnnouncer.recordedAnnouncements.count
        /// What was said since.
        func heard() -> [String] { VoiceOverAnnouncer.recordedAnnouncements.dropFirst(before).map(\.message) }
        let said = await model.reloadFromWebSayingOutcome(bookID: book.id, network: network)
        XCTAssertTrue(said.hasPrefix(WebSourceWording.updated(bookTitle: book.title)), said)
        XCTAssertEqual(closed, [book.id])
        XCTAssertNotEqual(try current(book, in: model).tmbDirectoryName, book.tmbDirectoryName, "the changed copy was not taken")
        XCTAssertTrue(heard().contains(WebSourceWording.menuWorking))
        XCTAssertFalse(heard().contains(said), "said while the reader's screen leaves")
        await waitFor("the outcome is said") { heard().contains(said) }
    }

    /// A book read as text stays one when its copy gains a narration.
    func testATextBookStaysOneWhenItsCopyGainsANarration() async throws {
        server.serve(
            "/ferry.epub", try epub(reading: "The ferry left.", isNarrated: false),
            try epub(reading: "The ferry left late.", isNarrated: true)
        )
        let model = makeLibrary()
        let book = try await addPage("/ferry.epub", to: model)
        XCTAssertEqual(book.format, .epub)

        let changed = await model.reloadFromWeb(bookID: book.id, network: network)

        guard case .updated = changed else { return XCTFail("the copy was refused: \(changed)") }
        XCTAssertEqual(try current(book, in: model).format, .epub)
        XCTAssertTrue(try cachedText(of: current(book, in: model)).contains("The ferry left late"))
    }

    // MARK: - eBraille Books Saved as .epub (B59)

    /// The bytes of an eBraille book saved with the extension `.epub`, which the import reads as a braille book.
    private func eBrailleEPUB() throws -> Data {
        let body = "<p>\(EBrailleFixtures.cells("THE SALT LEDGER"))</p>"
        let file = try EBrailleFixtures.archive(EBrailleFixtures.files(body: body), named: "Salt Ledger.epub", for: self)
        return try Data(contentsOf: file)
    }

    /// The bytes of a plain EPUB (no `dc:format` of eBraille) whose one
    /// chapter reads `text`. It lists the chapters `missing` besides, and has
    /// no file for them.
    private func plainEPUB(reading text: String = "Tides rose twice on Tuesday.", lacking missing: [String] = []) throws -> Data {
        let items = missing.map { "<item id=\"\($0)\" href=\"\($0).xhtml\" media-type=\"application/xhtml+xml\"/>" }.joined()
        let order = missing.map { "<itemref idref=\"\($0)\"/>" }.joined()
        let package = """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
            <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">urn:uuid:5d1c2f0e-7a3b-4c11-9d5e-0a1b2c3d4e5f</dc:identifier>
            <dc:title>The Quay Almanac</dc:title><dc:language>en</dc:language></metadata>
            <manifest><item id="c0" href="c0.xhtml" media-type="application/xhtml+xml"/>\(items)</manifest>
            <spine><itemref idref="c0"/>\(order)</spine></package>
            """
        let chapter = "<?xml version=\"1.0\"?><html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>x</title></head><body><p>\(text)</p></body></html>"
        let container = """
            <?xml version="1.0"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
            <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
            </container>
            """
        let zip = try makeTemporaryZip(prefix: "WebReloadEPUB", orderedEntries: [
            TestZIPEntry("mimetype", Data("application/epub+zip".utf8)),
            TestZIPEntry("META-INF/container.xml", Data(container.utf8)),
            TestZIPEntry("OEBPS/content.opf", Data(package.utf8)),
            TestZIPEntry("OEBPS/c0.xhtml", Data(chapter.utf8)),
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        return try Data(contentsOf: zip)
    }

    /// An answer serving `bytes` as an EPUB.
    private func epub(_ bytes: Data) -> StubResponse {
        StubResponse(headers: ["Content-Type": "application/epub+zip"], body: bytes)
    }

    /// A web book that is an eBraille `.epub` is a braille book, and reloads after its first load: its copy is
    /// weighed against the book, not refused as another kind of file.
    func testAnEBrailleEPUBReloadsAfterItsFirstLoad() async throws {
        let ebrl = try eBrailleEPUB()
        server.serve("/ledger.epub", epub(ebrl), epub(ebrl))
        let model = makeLibrary()
        let book = try await addPage("/ledger.epub", to: model)
        XCTAssertEqual(try current(book, in: model).format, .braille)

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)

        if case .kept = outcome { XCTFail("the copy was refused: \(outcome)") }
        XCTAssertNil(try current(book, in: model).webSource?.lastProblem)
    }

    /// An EPUB book whose copy turns into an eBraille `.epub` is another kind of file: it stays refused.
    func testAnEPUBBookWhoseCopyBecomesEBrailleIsRefused() async throws {
        server.serve("/almanac.epub", epub(try plainEPUB()), epub(try eBrailleEPUB()))
        let model = makeLibrary()
        let book = try await addPage("/almanac.epub", to: model)
        XCTAssertEqual(try current(book, in: model).format, .epub)

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)

        guard case .kept = outcome else { return XCTFail("the copy replaced the book: \(outcome)") }
        XCTAssertEqual(try current(book, in: model).format, .epub)
    }

    /// A publisher's EPUB that always lacks the same chapter is updated all the same, whether its book is closed or open in a
    /// reader. A copy that lacks another chapter too is refused, and the book keeps its text (B515).
    func testAnEPUBThatAlwaysLacksAChapterIsUpdated() async throws {
        server.serve(
            "/almanac.epub", epub(try plainEPUB(lacking: ["plates"])), epub(try plainEPUB(reading: "High water at nine.", lacking: ["plates"])),
            epub(try plainEPUB(reading: "High water at ten.", lacking: ["plates"])),
            epub(try plainEPUB(reading: "High water at noon.", lacking: ["plates", "notes"]))
        )
        let model = makeLibrary()
        let book = try await addPage("/almanac.epub", to: model)
        defer { model.unregisterOpenBook(book.id) }

        for (words, isOpen) in [("High water at nine", false), ("High water at ten", true)] {
            if isOpen { model.registerOpenBook(book.id) }
            let outcome = await model.reloadFromWeb(bookID: book.id, network: network)
            guard case .updated = outcome else { return XCTFail("\(words): \(outcome)") }
            XCTAssertTrue(try cachedText(of: current(book, in: model)).contains(words))
        }
        for isOpen in [true, false] {
            if !isOpen { model.unregisterOpenBook(book.id) }
            let outcome = await model.reloadFromWeb(bookID: book.id, network: network)
            guard case .kept(let reason) = outcome else { return XCTFail("a copy with less replaced the book: \(outcome)") }
            XCTAssertTrue(reason.contains("notes.xhtml"), reason)
            XCTAssertTrue(try cachedText(of: current(book, in: model)).contains("High water at ten"))
        }
    }

    /// A scan can have a page that text recognition never reads. Its new copy may lack the words of that page too, but of no
    /// other (B515).
    func testAScanTakesANewCopyWithoutThePageItNeverHad() throws {
        let scan = try makePackagedFile("Tide Tables", format: .pdf, fileExtension: "pdf") { try Data("a scan".utf8).write(to: $0) }
        let text = zip(1..., ["High water at nine.", "", "Low water at three."])
            .map { "\(MarkdownPageMarker(label: "", ordinal: $0).markdown)\n\n\($1)" }.joined(separator: "\n\n")
        try text.write(to: MarkdownCacheService.cacheURL(for: scan), atomically: true, encoding: .utf8)
        /// How a copy of `count` pages was read, of which recognition failed on `unread`.
        func report(unread: [Int], of count: Int = 3) -> ExtractionReport {
            ExtractionReport(pdf: PDFExtractionDiagnostics(pages: (1...count).map {
                unread.contains($0)
                    ? PDFPageDiagnosis(pageNumber: $0, source: .none, recognition: .couldNotRun("the picture could not be drawn"))
                    : PDFPageDiagnosis(pageNumber: $0, source: .recognized, recognition: .recognizedText)
            }))
        }

        XCTAssertNoThrow(try report(unread: [2]).requireCompleteForReload(of: scan))
        XCTAssertThrowsError(try report(unread: [2, 3]).requireCompleteForReload(of: scan))
        XCTAssertThrowsError(try report(unread: [2], of: 4).requireCompleteForReload(of: scan), "the pages are not the same")
        XCTAssertThrowsError(try report(unread: [2]).requireCompleteForReload(), "there is no copy to compare with")
    }

    /// A braille book whose copy turns into a plain EPUB is another kind of file: it stays refused.
    func testAnEBrailleBookWhoseCopyBecomesAPlainEPUBIsRefused() async throws {
        server.serve("/ledger.epub", epub(try eBrailleEPUB()), epub(try plainEPUB()))
        let model = makeLibrary()
        let book = try await addPage("/ledger.epub", to: model)
        XCTAssertEqual(try current(book, in: model).format, .braille)

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)

        guard case .kept = outcome else { return XCTFail("the copy replaced the book: \(outcome)") }
        XCTAssertEqual(try current(book, in: model).format, .braille)
    }

    /// A page of a quarter of the words or less asks first: Keep My Copy
    /// leaves the book, and Replace replaces it.
    func testAPageOfFarLessTextAsksBeforeItReplaces() async throws {
        server.serve("/harbour/ferry", page(WebTestPages.article()), page(Self.signIn))
        let model = makeLibrary()
        let book = try await addPage("/harbour/ferry", to: model)
        let text = try cachedText(of: book)

        guard case .asks(let first) = await model.reloadFromWeb(bookID: book.id, network: network) else {
            return XCTFail("a sign-in page replaced the book unasked")
        }
        XCTAssertEqual(first.title, "Replace “The Morning Ferry - Harbour Gazette” with the page as it is now?")
        XCTAssertEqual(first.download.page?.title, "Sign in - Harbour Gazette")
        XCTAssertEqual(first.download.page?.digest, first.download.source.digest)
        XCTAssertEqual(first.message, "The page now holds far less text than your copy, or looks like a sign-in or error page.")
        XCTAssertEqual(try cachedText(of: book), text, "the book changed before the answer")

        let kept = await model.finishReload(first, replacing: false)
        XCTAssertEqual(kept, .kept(""))
        XCTAssertEqual(try cachedText(of: book), text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.download.folder.path), "the refused copy stayed on disk")

        guard case .asks(let second) = await model.reloadFromWeb(bookID: book.id, network: network) else {
            return XCTFail("the second reload did not ask")
        }
        let replaced = await model.finishReload(second, replacing: true)
        XCTAssertEqual(replaced, .updated("“The Morning Ferry - Harbour Gazette” was updated from the web."))
        XCTAssertTrue(try cachedText(of: try current(book, in: model)).contains("Enter your password"))
    }

    /// What makes a reloaded page doubtful: a quarter of the words or less,
    /// or an error's title where the book had none.
    func testWhatMakesAReloadedPageDoubtful() {
        var book = Book(title: "The Morning Ferry", format: .html, filePath: "/Users/reader/f.html", md5Hash: "f")
        book.totalWordCount = 400
        func page(words: Int, title: String?) -> WebPageText.Reading {
            WebPageText.Reading(title: title, wordCount: words, digest: "d")
        }
        XCTAssertFalse(LibraryViewModel.isDoubtful(page(words: 101, title: "The Morning Ferry"), replacing: book))
        XCTAssertTrue(LibraryViewModel.isDoubtful(page(words: 100, title: "The Morning Ferry"), replacing: book))
        XCTAssertTrue(LibraryViewModel.isDoubtful(page(words: 0, title: nil), replacing: book))
        for title in ["404 Not Found", "Page not found", "Access Denied", "403 Forbidden"] {
            XCTAssertTrue(LibraryViewModel.isDoubtful(page(words: 400, title: title), replacing: book), title)
        }
        book.title = "Error 404: Not Found, a history"
        XCTAssertFalse(LibraryViewModel.isDoubtful(page(words: 400, title: "404 Not Found"), replacing: book), "the book's own title read so")
        book.totalWordCount = nil
        XCTAssertFalse(LibraryViewModel.isDoubtful(page(words: 3, title: "Notes"), replacing: book), "a book with no count yet")
    }

    /// A book that was added some other way has nothing to reload.
    func testABookWithoutAnAddressIsNotReloaded() async throws {
        let book = try commitCache(of: try makePackagedBook())
        let model = makeModel(with: [book])
        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)
        XCTAssertEqual(outcome, .kept("The book is no longer in the library, so it was not read again."))
        XCTAssertEqual(server.requests.count, 0)
        XCTAssertFalse(book.offersWebReload)
    }
}

/// Reload a book already in the library, independently of the sheet that
/// adds a new address. The only requests go to a stub server.
@MainActor
final class WebReloadAfterRemovalTests: CloudMaintenanceTestCase {
    /// A closed book takes a new package. The page can supply the missing
    /// file after Remove Download, but cannot supply a missing edit (FU76).
    func testReloadAfterRemoveDownloadWaitsOnlyForTheMissingEdit() async throws {
        let sandbox = try makeSandboxDirectory("reload-removed")
        let server = FeedStubServer()
        defer { server.stop() }
        let network = FeedNetwork.stubbed(protocolClasses: [FeedStubProtocol.self])
        let updated = WebTestPages.article(paragraphs: 7, about: "the night mail boat")
        let changed = StubResponse(headers: ["Content-Type": "text/html; charset=utf-8"], body: Data(updated.utf8))
        server.serve("/harbour/ferry", changed, changed)

        // Import the first page with the same address for both reloads.
        let page = sandbox.appendingPathComponent("ferry.html")
        try Data(WebTestPages.article().utf8).write(to: page)
        let web = WebImportOrigin(source: WebSource(address: server.url("/harbour/ferry")))
        let book = try FileImportService.importFileWithReport(from: page, checksum: nil, toFolder: folderPath, web: web).book
        keepDeletionsOutOfTheTrash()
        let model = makeModel(with: [book])
        let cache = MarkdownCacheService.cacheURL(for: book)
        let text = try Data(contentsOf: cache)
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("Drive"))
        let folder = SyncFolder(root: drive.root, access: drive)
        let storeID = UUID()
        let staging = sandbox.appendingPathComponent("Staging")
        let backup = StoreBackup(folder: folder, storeID: storeID, staging: staging)
        let prior = try backup.back(up: book.tmbDirectory, bookID: book.id)
        let removal = StoreRemoval(folder: folder, storeID: storeID, staging: staging)
        _ = try await removal.removeDownload(of: book.tmbDirectory, bookID: book.id, mayDownload: true)
        let removed = try XCTUnwrap(StoreFetch.pointer(in: book.tmbDirectory))
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }

        // A partly fetched copy also lacks the edit only the store has.
        var partial = removed
        var edit = try XCTUnwrap(removed.files.first { !$0.onThisDevice })
        edit.path = EditedTextTravel.fileName
        partial.files.append(edit)
        try StoreFetch.write(partial, in: book.tmbDirectory)
        let refused = await model.reloadFromWeb(bookID: book.id, network: network)
        // The reason names the button that was pressed, not Replace Existing (B361).
        let reason = DuplicateReplacement.Refusal.filesInCloud(title: book.title).sentence(toRepeat: WebSourceWording.reloadButton)
        XCTAssertFalse(reason.contains(DuplicateReplacement.replaceExistingName), reason)
        XCTAssertEqual(refused, .kept(WebSourceWording.notReloaded(bookTitle: book.title, reason: reason)))
        XCTAssertEqual(model.bookByID(book.id)?.tmbDirectory, book.tmbDirectory)
        XCTAssertEqual(try Data(contentsOf: cache), text)
        XCTAssertEqual(StoreFetch.pointer(in: book.tmbDirectory), partial)

        // With just the actual removal, the same response can take over.
        try StoreFetch.write(removed, in: book.tmbDirectory)
        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)
        XCTAssertEqual(outcome, .updated(WebSourceWording.updated(bookTitle: book.title)))
        let after = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(try Data(contentsOf: after.bookFileURL), Data(updated.utf8))
        XCTAssertFalse(StoreFetch.isMissingFiles(after.tmbDirectory))
        XCTAssertEqual(StoreFetch.pointer(in: after.tmbDirectory)?.manifest, prior.manifestName)
        XCTAssertNotEqual(try backup.back(up: after.tmbDirectory, bookID: book.id).manifestName, prior.manifestName)
    }
}
