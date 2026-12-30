import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Regression coverage for combined duplicate-finder criteria: the four
/// criteria, which combine when checked together, with no fifth that two of
/// them make, and the group headings that say what matched.
final class DuplicateFinderTests: XCTestCase {
    /// The criteria are the four that combine; none is offered that two
    /// others make together, as "Same Title & Author" was until October 6,
    /// 2026, when Same Title checked with Same Author grouped the same way.
    func testNoCriterionDuplicatesTwoOthersCheckedTogether() {
        XCTAssertEqual(DuplicateFilter.allCases, [.md5Hash, .isbn, .title, .author])
        XCTAssertEqual(
            DuplicateFilter.allCases.map(\.rawValue),
            ["Identical File (MD5)", "Same ISBN", "Same Title", "Same Author"]
        )
        XCTAssertEqual(DuplicateFilter.title.hint, "Books with the same title, regardless of author")
        XCTAssertEqual(DuplicateFilter.author.hint, "All books by the same author")
    }

    /// A group's heading says what matched: the criteria checked, named
    /// together, over the values the books share, a title and an author
    /// matched together read as one. Until October 6, 2026 a pair's heading
    /// began "Combined:" and kept the title and author apart.
    func testAGroupsHeadingSaysWhatMatched() {
        let first = makeBook(title: "Shared", author: "One Author", hash: "same")
        let second = makeBook(title: "shared", author: "one author", hash: "same")
        func headings(_ filters: Set<DuplicateFilter>) -> [String] {
            DuplicateFinderEngine.findDuplicates(books: [first, second], filters: filters, isbnCache: [:])
                .map { "\($0.matchDescription): \($0.matchKey)" }
        }

        XCTAssertEqual(headings([.title]), ["Same Title: Shared"])
        XCTAssertEqual(headings([.author, .title]), ["Same Title and Same Author: Shared by One Author"])
        XCTAssertEqual(headings([.md5Hash, .author]), ["Identical File (MD5) and Same Author: Shared; One Author"])
        // Three criteria are listed as the system lists them, with or
        // without a comma before the "and".
        let three = try? XCTUnwrap(headings([.md5Hash, .title, .author]).first)
        XCTAssertTrue(three?.hasPrefix("Identical File (MD5), Same Title") ?? false, three ?? "no group")
        XCTAssertTrue(three?.hasSuffix("and Same Author: Shared; Shared by One Author") ?? false, three ?? "no group")
    }

    /// The same title and author, one written with straight marks and a plain space and one with curly ones and a no-break
    /// space, make a group.
    func testAnotherKindOfApostropheMakesNoOtherTitle() {
        let first = makeBook(title: "The Cooper's \"Yard\"", author: "Ada O'Dell", hash: "one")
        let second = makeBook(title: "The Cooper\u{2019}s\u{A0}\u{201C}Yard\u{201D}", author: "Ada O\u{2019}Dell", hash: "two")
        let groups = DuplicateFinderEngine.findDuplicates(books: [first, second], filters: [.title, .author], isbnCache: [:])
        XCTAssertEqual(groups.map { $0.books.map(\.id) }, [[first.id, second.id]])
    }

    func testCombinedTitleAndAuthorRequiresBothFieldsToMatch() {
        let first = makeBook(title: "Shared", author: "First Author")
        let second = makeBook(title: "Shared", author: "Second Author")

        let groups = DuplicateFinderEngine.findDuplicates(
            books: [first, second],
            filters: [.title, .author],
            isbnCache: [:]
        )

        XCTAssertTrue(groups.isEmpty)
    }

    func testCombinedCriteriaGroupsBooksWhenEveryFieldMatches() {
        let first = makeBook(title: " Shared ", author: "Same Author", hash: "one")
        let second = makeBook(title: "shared", author: "same author", hash: "two")

        let groups = DuplicateFinderEngine.findDuplicates(
            books: [first, second],
            filters: [.title, .author],
            isbnCache: [:]
        )

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].books.map(\.id)), Set([first.id, second.id]))
        XCTAssertEqual(groups[0].matchTypes, [.title, .author])
    }

    /// Two editions of one title, each there twice, have the same heading by Identical File and are two groups. One name
    /// for both drew one of them twice, and let a question about one stand for the other (B254).
    func testTwoEditionsOfOneTitleAreTwoGroups() {
        let books = (0..<4).map { _ in makeBook(title: "Collected Letters", author: "R. Abara") }
        let digests = Dictionary(uniqueKeysWithValues: books.enumerated().map { ($1.id, $0 < 2 ? "one file" : "another") })
        let groups = DuplicateFinderEngine.findDuplicates(books: books, filters: [.md5Hash], isbnCache: [:], digests: digests)
        XCTAssertEqual(groups.map(\.matchKey), ["Collected Letters", "Collected Letters"])
        XCTAssertEqual(Set(groups.map(\.id)).count, 2)
    }

    func testMissingSelectedISBNExcludesBookFromCombinedMatch() {
        let first = makeBook(title: "Shared", author: "Author")
        let second = makeBook(title: "Shared", author: "Author")

        let groups = DuplicateFinderEngine.findDuplicates(
            books: [first, second],
            filters: [.title, .isbn],
            isbnCache: [first.id: "9780000000001"]
        )

        XCTAssertTrue(groups.isEmpty)
    }

    /// Same ISBN matches across ISBN-10 and ISBN-13, hyphens, prefixes,
    /// trailing X, and 979 numbers, while keeping different books, wrong check
    /// digits, and zero/repeated-digit placeholders apart (B179).
    func testSameISBNMatchesEquivalentFormsAndKeepsDifferentBooksApart() throws {
        // ISBN-10 with hyphens matches its urn:isbn: ISBN-13.
        let ten = makeBook(title: "First Edition", author: "Author A")
        let thirteen = makeBook(title: "Second Printing", author: "Author A")
        let matched = DuplicateFinderEngine.findDuplicates(
            books: [ten, thirteen],
            filters: [.isbn],
            isbnCache: [ten.id: "0-306-40615-2", thirteen.id: "urn:isbn:978-0-306-40615-7"]
        )
        let group = try XCTUnwrap(matched.first)
        XCTAssertEqual(matched.count, 1)
        XCTAssertEqual(Set(group.books.map(\.id)), Set([ten.id, thirteen.id]))

        // ISBN-10 ending in lowercase x matches ISBN-13 with ISBN-13: prefix and spaces.
        let withX = makeBook(title: "Edition X", author: "Author B")
        let withX13 = makeBook(title: "Edition 13", author: "Author B")
        let matchedX = DuplicateFinderEngine.findDuplicates(
            books: [withX, withX13],
            filters: [.isbn],
            isbnCache: [withX.id: "0-8044-2957-x", withX13.id: "ISBN-13: 978 0 8044 2957 3"]
        )
        XCTAssertEqual(matchedX.count, 1)

        // 979 ISBN-13 numbers match across prefix and hyphen differences.
        let nineFirst = makeBook(title: "Nine A", author: "Author C")
        let nineSecond = makeBook(title: "Nine B", author: "Author C")
        let matched979 = DuplicateFinderEngine.findDuplicates(
            books: [nineFirst, nineSecond],
            filters: [.isbn],
            isbnCache: [nineFirst.id: "979-10-323-0569-0", nineSecond.id: "urn:isbn:9791032305690"]
        )
        XCTAssertEqual(matched979.count, 1)

        // Different valid books, wrong check digit, and placeholders never match.
        let bookA = makeBook(title: "Book A", author: "Author D")
        let bookB = makeBook(title: "Book B", author: "Author E")
        let badCheck = makeBook(title: "Bad Check", author: "Author F")
        let zeroA = makeBook(title: "Zero A", author: "Author G")
        let zeroB = makeBook(title: "Zero B", author: "Author H")
        let onesA = makeBook(title: "Ones A", author: "Author I")
        let onesB = makeBook(title: "Ones B", author: "Author J")
        let apart = DuplicateFinderEngine.findDuplicates(
            books: [bookA, bookB, badCheck, zeroA, zeroB, onesA, onesB],
            filters: [.isbn],
            isbnCache: [
                bookA.id: "978-0-306-40615-7",
                bookB.id: "978-0-8044-2957-3",
                badCheck.id: "978-0-306-40615-8",
                zeroA.id: "0000000000",
                zeroB.id: "urn:isbn:0-000-00000-0",
                onesA.id: "1111111111",
                onesB.id: "1-111-11111-1",
            ]
        )
        XCTAssertTrue(apart.isEmpty)

        // Non-ISBN text that is not a placeholder still matches as written.
        let legacyA = makeBook(title: "Legacy A", author: "Author K")
        let legacyB = makeBook(title: "Legacy B", author: "Author K")
        let legacy = DuplicateFinderEngine.findDuplicates(
            books: [legacyA, legacyB],
            filters: [.isbn],
            isbnCache: [legacyA.id: "CUSTOM-ID-42", legacyB.id: " custom-id-42 "]
        )
        XCTAssertEqual(legacy.count, 1)
    }

    /// A duplicate's row is spoken whole: its title, author, format, folder,
    /// and the date it was added, which the row showed but, until October
    /// 6, 2026, left unspoken, though it is what tells two copies apart.
    func testARowIsSpokenWithTheDateItWasAdded() {
        let added = Date(timeIntervalSince1970: 1_790_000_000)
        let filed = Book(
            title: "Atlas", author: "Dorothy Vance", format: .epub, filePath: "/tmp/a.epub", md5Hash: "a",
            folderPath: "Travel", dateAdded: added
        )
        let atRoot = Book(title: "Atlas", author: "Dorothy Vance", format: .pdf, filePath: "/tmp/b.pdf", md5Hash: "b", dateAdded: added)
        let date = added.formatted(date: .long, time: .omitted)

        /// The row of `book`, which has no transcript.
        func row(_ book: Book) -> String { DuplicateFinderWording.bookLabel(book, isTranscribed: false) }
        XCTAssertEqual(row(filed), "Atlas, by Dorothy Vance, EPUB, in Travel, added \(date)")
        XCTAssertEqual(row(atRoot), "Atlas, by Dorothy Vance, PDF, in Library Root, added \(date)")
        XCTAssertEqual(DuplicateFinderWording.libraryRoot, "Library Root")

        // The same file, and yet the only copy that holds the listener's work.
        var worked = filed
        worked.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 4)]
        worked.editedText = EditedText(cacheDigest: "edited", takenAt: added)
        XCTAssertEqual(row(worked), "Atlas, by Dorothy Vance, EPUB, in Travel, added \(date), 1 bookmark, edited text")
        XCTAssertEqual(DuplicateFinderWording.bookLabel(worked, isTranscribed: true), row(worked) + ", Transcribed")
    }

    /// A duplicate's row on the iPhone also says which copy is the one being
    /// read: what the Library's rows say of the reading list, the open book,
    /// its files, and its progress, after the Mac's row. A copy never opened
    /// is "New".
    func testARowSaysWhichCopyIsBeingRead() {
        let added = Date(timeIntervalSince1970: 1_790_000_000)
        func copy(opened: Bool, at offset: Int?) -> Book {
            Book(
                title: "Atlas", author: "Dorothy Vance", format: .epub, filePath: "/nowhere/atlas.epub", md5Hash: "atlas",
                dateAdded: added, lastOpened: opened ? added : nil,
                readingPosition: offset.map { ReadingPosition(chapterIndex: 0, characterOffset: $0, globalCharacterOffset: $0) },
                totalCharacterCount: 1_000
            )
        }
        let macRow = "Atlas, by Dorothy Vance, EPUB, in Library Root, added \(added.formatted(date: .long, time: .omitted))"
        func phoneRow(
            _ book: Book, transcribed: Bool = false, inList: Bool = false, open: Bool = false, cloud: BookCloudState? = nil
        ) -> String {
            let notes = DuplicateFinderWording.readingNotes(book, isInReadingList: inList, isOpen: open, cloudState: cloud)
            return DuplicateFinderWording.rowLabel(book, isTranscribed: transcribed, notes: notes)
        }

        XCTAssertEqual(phoneRow(copy(opened: false, at: nil)), macRow + ", New")
        XCTAssertEqual(phoneRow(copy(opened: true, at: nil)), macRow)
        XCTAssertEqual(
            phoneRow(copy(opened: true, at: 420), inList: true, open: true), macRow + ", In reading list, Now Reading, 42 percent"
        )
        XCTAssertEqual(
            phoneRow(copy(opened: true, at: 420), transcribed: true, cloud: .inCloud), macRow + ", Transcribed, In Cloud, 42 percent"
        )
        XCTAssertEqual(phoneRow(copy(opened: true, at: 1_000)), macRow + ", Finished")
    }

    /// The Mac's row and the iPhone's say what the library holds of a copy
    /// now: that it is on the reading list and open, and how far it has been
    /// read, as `current(_:in:)` gives them (FU115).
    @MainActor
    func testARowTakesTheCopyAsTheLibraryHoldsItNow() {
        let added = Date(timeIntervalSince1970: 1_790_000_000)
        let found = Book(
            title: "Atlas", author: "Dorothy Vance", format: .epub, filePath: "/nowhere/atlas.epub", md5Hash: "atlas",
            dateAdded: added, totalCharacterCount: 1_000
        )
        var held = found
        held.lastOpened = added
        held.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 420, globalCharacterOffset: 420)
        let library = LibraryViewModel(initializeServices: false)
        library.library.books = [held]
        _ = library.library.readingList.append([held.id])
        library.openBookIDs = [held.id]

        let current = DuplicateFinderWording.current(found, in: library)

        XCTAssertEqual(current.notes, ["In reading list", "Now Reading", "42 percent"])
        XCTAssertEqual(current.book.readingPosition, held.readingPosition)
    }

    /// What a scan found is said in the right number; until October 6, 2026
    /// one group was "1 duplicate groups found". A scan that skipped books,
    /// or compared none, never says "No duplicates found" alone (FR91).
    func testAScansResultIsCounted() {
        XCTAssertEqual(DuplicateFinderWording.scanResult(groupCount: 0), "No duplicates found with the selected criteria")
        XCTAssertEqual(DuplicateFinderWording.scanResult(groupCount: 1), "1 duplicate group found")
        XCTAssertEqual(DuplicateFinderWording.scanResult(groupCount: 3), "3 duplicate groups found")
        XCTAssertEqual(DuplicateFinderWording.noDuplicates, "No duplicates found.")
        XCTAssertEqual(
            DuplicateFinderWording.scanResult(groupCount: 0, skipped: 12),
            "No duplicates found with the selected criteria. 12 books in the cloud were skipped."
        )
        XCTAssertEqual(
            DuplicateFinderWording.scanResult(groupCount: 0, compared: false),
            "No books could be compared by the selected criteria"
        )
    }

    // MARK: - Pages of Groups (REV13)

    /// A page holds whole groups, in the scan's order, of at most 40 books
    /// in all; a group of more books than that has a page of its own; and
    /// a scan that found nothing has no page.
    func testAPageHoldsWholeGroupsOfAtMostFortyBooks() {
        XCTAssertEqual(DuplicateGroupPages.rowsPerPage, 40)
        XCTAssertEqual(DuplicateGroupPages(rowCounts: []).ranges, [])
        XCTAssertEqual(DuplicateGroupPages(rowCounts: [2, 3]).ranges, [0..<2])
        XCTAssertEqual(DuplicateGroupPages(rowCounts: [10, 10, 10, 10]).ranges, [0..<4], "exactly 40 books fit")
        XCTAssertEqual(DuplicateGroupPages(rowCounts: [10, 10, 10, 10, 1]).ranges, [0..<4, 4..<5])
        XCTAssertEqual(DuplicateGroupPages(rowCounts: [30, 20, 2]).ranges, [0..<1, 1..<3])
        XCTAssertEqual(
            DuplicateGroupPages(rowCounts: [2, 45, 2]).ranges,
            [0..<1, 1..<2, 2..<3],
            "a group of 45 books has a page of its own"
        )
    }

    /// An author scan of a 700-book library, 116 groups of 688 books, is
    /// shown in pages that hold every group once, in order, each listing
    /// at most 40 books; until October 10, 2026 the sheet drew all 688
    /// books' checkboxes at once.
    func testAnAuthorScanOfALargeLibraryIsShownInPages() {
        let books = DuplicateFinderFixtures.authorLibrary(bookCount: 700)
        let groups = DuplicateFinderEngine.findDuplicates(books: books, filters: [.author], isbnCache: [:])
        XCTAssertEqual(groups.count, 116)
        XCTAssertEqual(groups.reduce(0) { $0 + $1.books.count }, 688)

        let pages = DuplicateGroupPages(groups: groups)
        XCTAssertGreaterThan(pages.count, 1)
        // Every group once, in the scan's order, with no page empty.
        XCTAssertEqual(pages.ranges.flatMap { Array($0) }, Array(groups.indices))
        for range in pages.ranges {
            let rows = groups[range].reduce(0) { $0 + $1.books.count }
            XCTAssertTrue(rows <= DuplicateGroupPages.rowsPerPage || range.count == 1, "\(range) lists \(rows) books")
        }
    }

    /// Turning past either end stays on the first or the last page, and a
    /// scan made again after a removal keeps the group that headed the
    /// page shown in view, on whatever page it now falls; with that group
    /// gone, the same page, or the last when there are fewer.
    func testTheListStaysWhereItWasThroughARemoval() {
        let groups = (0..<6).map { number in
            DuplicateGroup(
                matchKey: "Author \(number)",
                matchTypes: [.author],
                books: (0..<20).map { makeBook(title: "Book \(number).\($0)", author: "Author \(number)") }
            )
        }
        let pages = DuplicateGroupPages(groups: groups)
        XCTAssertEqual(pages.ranges, [0..<2, 2..<4, 4..<6])
        XCTAssertEqual(pages.clamped(-1), 0)
        XCTAssertEqual(pages.clamped(7), 2)
        XCTAssertEqual(pages.groupIndices(onPage: 9), 4..<6)

        // Group 0 is gone after a removal, so group 4, which headed the
        // third page, now heads the second.
        let rescanned = Array(groups.dropFirst())
        let after = DuplicateGroupPages(groups: rescanned)
        XCTAssertEqual(after.page(keeping: groups[4].id, of: rescanned, orElse: 2), 1)
        // The group that headed the page is gone itself: the same page.
        XCTAssertEqual(after.page(keeping: groups[0].id, of: rescanned, orElse: 1), 1)
        // Fewer pages than the page shown: the last.
        let fewer = Array(groups.prefix(2))
        XCTAssertEqual(DuplicateGroupPages(groups: fewer).page(keeping: "gone", of: fewer, orElse: 2), 0)
    }

    /// The line over a page says which groups it shows, as the screen shows
    /// it and VoiceOver reads and announces it, and the buttons turning
    /// the pages say what they show.
    func testThePagersWordsSayWhichGroupsAreShown() {
        XCTAssertEqual(DuplicateFinderWording.pageLine(groups: 0..<7, of: 116), "Showing groups 1 to 7 of 116")
        XCTAssertEqual(DuplicateFinderWording.pageLine(groups: 11..<12, of: 116), "Showing group 12 of 116")
        XCTAssertEqual(DuplicateFinderWording.previousPageTitle, "Previous Groups")
        XCTAssertEqual(DuplicateFinderWording.previousPageHint, "Shows the groups before these.")
        XCTAssertEqual(DuplicateFinderWording.nextPageTitle, "Next Groups")
        XCTAssertEqual(DuplicateFinderWording.nextPageHint, "Shows the groups after these.")
    }

    /// A page of the results draws a native checkbox for each of its books
    /// and no more, hosted at the sheet's fixed size.
    @MainActor
    func testAPageDrawsACheckboxForEachOfItsBooksAlone() {
        let books = DuplicateFinderFixtures.authorLibrary(bookCount: 700)
        let groups = DuplicateFinderEngine.findDuplicates(books: books, filters: [.author], isbnCache: [:])
        let firstPage = Array(groups[DuplicateGroupPages(groups: groups).groupIndices(onPage: 0)])
        let rows = firstPage.reduce(0) { $0 + $1.books.count }
        let box = DuplicateSelectionBox()
        let hosted = hostOffscreen(
            DuplicateSelectionHost(box: box, groups: firstPage).frame(width: 600, height: 550),
            size: NSSize(width: 600, height: 550)
        )
        defer { takeDown(hosted.window) }

        XCTAssertTrue(
            waitUntil { self.clientCheckboxes(in: hosted.hostingView).count == rows },
            "the page drew \(clientCheckboxes(in: hosted.hostingView).count) checkboxes for \(rows) books"
        )
        XCTAssertLessThanOrEqual(rows, DuplicateGroupPages.rowsPerPage)
    }

    // MARK: - What the Results Cost (REV13)

    /// Opt-in: what showing an author scan's results costs, for a 700-book
    /// library whose authors mostly hold 2 to 10 books, hosted at the
    /// sheet's fixed size: main-thread milliseconds and wall-clock
    /// milliseconds to lay the list out, the malloc it holds, and what
    /// checking one book costs, for every group at once, as the sheet drew
    /// them until October 10, 2026, and for the first page, as it draws
    /// them now. Prints one `DUPLICATEFINDER <label> <json>` line each. Set
    /// TEXTMOUTH_VIEW_BENCHMARKS=1 (TEST_RUNNER_… for xcodebuild).
    @MainActor
    func testMeasureWhatAnAuthorScansResultsCost() throws {
        guard ProcessInfo.processInfo.environment[ViewsAndWindowsBenchmarks.optInVariable] == "1" else {
            throw XCTSkip("Set \(ViewsAndWindowsBenchmarks.optInVariable)=1 to measure")
        }
        let books = DuplicateFinderFixtures.authorLibrary(bookCount: 700)
        let groups = DuplicateFinderEngine.findDuplicates(books: books, filters: [.author], isbnCache: [:])
        let firstPage = Array(groups[DuplicateGroupPages(groups: groups).groupIndices(onPage: 0)])
        // One small list first pays the frameworks' one-time costs.
        _ = measureList(Array(groups.prefix(3)))
        for (label, shown) in [("all", groups), ("firstPage", firstPage)] {
            var result = measureList(shown)
            result["groups"] = shown.count
            result["rows"] = shown.reduce(0) { $0 + $1.books.count }
            result["libraryBooks"] = books.count
            result["allGroups"] = groups.count
            let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
            print("DUPLICATEFINDER list.\(label) \(String(decoding: data, as: UTF8.self))")
        }
    }

    /// Hosts the results list of `groups` at the sheet's size and returns
    /// what it cost: the first layout's main-thread and wall-clock
    /// milliseconds, the malloc held once it settled, and the main-thread
    /// milliseconds of checking one book.
    @MainActor
    private func measureList(_ groups: [DuplicateGroup]) -> [String: Any] {
        let box = DuplicateSelectionBox()
        let mallocBefore = mallocBytesInUse()
        let cpuStart = ThreadCPUClock.nanoseconds()
        let wallStart = Date()
        let hosted = hostOffscreen(
            DuplicateSelectionHost(box: box, groups: groups).frame(width: 600, height: 550),
            size: NSSize(width: 600, height: 550)
        )
        let firstLayoutCPU = ThreadCPUClock.seconds(since: cpuStart) * 1_000
        let firstLayoutWall = Date().timeIntervalSince(wallStart) * 1_000
        settle(hosted.hostingView, seconds: 0.5)
        let heldMB = Double(mallocBytesInUse() - mallocBefore) / 1_048_576
        // Checking a book redraws the list: what one check costs.
        var checkCPU = 0.0
        if let book = groups.first?.books.first {
            checkCPU = ThreadCPUClock.measure {
                box.selection.insert(book.id)
                flush(hosted.hostingView)
            }.seconds * 1_000
        }
        takeDown(hosted.window)
        settle(nil, seconds: 0.3)
        return [
            "firstLayoutCPUms": (firstLayoutCPU * 10).rounded() / 10,
            "firstLayoutWallms": (firstLayoutWall * 10).rounded() / 10,
            "heldMB": (heldMB * 10).rounded() / 10,
            "checkOneCPUms": (checkCPU * 10).rounded() / 10,
        ]
    }

    /// The ISBN cache reads each EPUB once, again only when its row changes
    /// or it is new, and forgets a book that is gone (B36): until November
    /// 28, 2026 the sheet read the ISBNs once and matched later books
    /// against that first read.
    func testTheISBNCacheFollowsTheLibrary() {
        var first = makeBook(title: "First", author: "One")
        first.tmbDirectoryName = "First.tmb"
        var second = makeBook(title: "Second", author: "Two")
        second.tmbDirectoryName = "Second.tmb"
        var unpacked = makeBook(title: "Unpacked", author: "Three")
        unpacked.tmbDirectoryName = ""
        var cache = DuplicateISBNCache()

        XCTAssertEqual(cache.booksToRead(in: [first, unpacked]).map(\.id), [first.id])
        cache.update(keeping: [first, unpacked], read: [first], isbns: [first.id: "978-0"])
        XCTAssertEqual(cache.booksToRead(in: [first, unpacked]), [], "an unchanged library read again")
        XCTAssertEqual(cache.isbns, [first.id: "978-0"])

        // A book added while the sheet is open is read; one read without an
        // ISBN is not read again.
        XCTAssertEqual(cache.booksToRead(in: [first, second]).map(\.id), [second.id])
        cache.update(keeping: [first, second], read: [second], isbns: [:])
        XCTAssertEqual(cache.booksToRead(in: [first, second]), [])

        // A changed row is read again, and a book that is gone is dropped.
        second.title = "Second, edited"
        XCTAssertEqual(cache.booksToRead(in: [first, second]).map(\.id), [second.id])
        cache.update(keeping: [second], read: [second], isbns: [second.id: "978-1"])
        XCTAssertEqual(cache.isbns, [second.id: "978-1"])

        // A sync that replaces the file takes its ISBN away until the new file is read; a new title alone doesn't.
        second.title = "Second, renamed"
        cache.update(keeping: [second])
        XCTAssertEqual(cache.isbns, [second.id: "978-1"])
        second.md5Hash = "another edition"
        cache.update(keeping: [second])
        XCTAssertEqual(cache.isbns, [:])
        XCTAssertEqual(cache.booksToRead(in: [second]).map(\.id), [second.id])

        // A row that has its ISBN, or says that the book has none, needs no read.
        first.epubISBN = "978-0"
        second.epubISBN = ""
        XCTAssertEqual(cache.booksToRead(in: [first, second]), [])
    }

    /// An ISBN doesn't travel with a synced book, so on a device that never
    /// opened it only its file names one. A scan reads the files that are
    /// here, and says how many books it skipped since theirs are in the
    /// cloud, or that it could compare none. Until December 21, 2026 it read
    /// the packages' records alone, found none of these books, and said "No
    /// duplicates found" (FR91).
    @MainActor
    func testAScanByISBNReadsTheFilesOfSyncedBooks() throws {
        let isbn = "9780000000002"
        let document = TextPipelineFixtures.packageDocument(
            metadata: #"<dc:title>Atlas</dc:title><dc:identifier opf:scheme="ISBN">\#(isbn)</dc:identifier>"#
        )
        let file = try TextPipelineFixtures.writeEPUB(
            TextPipelineFixtures.minimalEPUB(packageDocument: document), named: "atlas.epub", for: self
        )
        // One book was opened here, so its row has the ISBN. The files of two more have arrived, and one is away.
        var opened = makeBook(title: "Atlas", author: "One")
        opened.epubISBN = isbn
        let arrived = try [makeSyncedEPUB("World Atlas"), makeSyncedEPUB("Atlas, Revised")]
        for book in arrived { try FileManager.default.copyItem(at: file, to: book.bookFileURL) }
        let away = try makeSyncedEPUB("Pocket Atlas")
        // A damaged file has no ISBN to read, but it isn't in the cloud.
        let damaged = try makeSyncedEPUB("Torn Atlas")
        try FileManager.default.removeItem(at: damaged.tmbDirectory.appendingPathComponent(StorePointer.fileName))
        try Data("Not an EPUB".utf8).write(to: damaged.bookFileURL)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [away, damaged])
        // An outcome is said a moment late, when another test may be listening, so this finder keeps it to itself.
        let finder = DuplicateFinderModel(library: library, sayOutcome: { _ in })
        finder.setFilter(.md5Hash, isOn: false)
        finder.setFilter(.isbn, isOn: true)

        /// Scans, and returns what was said and the titles of each group.
        func scan() -> (said: [String], found: [Set<String>]) {
            let heard = recordingAnnouncements {
                finder.performScan()
                XCTAssertTrue(waitUntil(timeout: 10) { !finder.isLoadingISBNs }, "the ISBNs were never read")
            }
            return (heard.announcements.map(\.message), finder.scanResults.map { Set($0.books.map(\.title)) })
        }

        XCTAssertEqual(scan().said, ["No books could be compared by the selected criteria. 1 book in the cloud was skipped."])

        library.library = Library(books: [opened, away, damaged] + arrived)
        let first = scan()
        XCTAssertEqual(first.said, ["1 duplicate group found. 1 book in the cloud was skipped."])
        XCTAssertEqual(first.found, [["Atlas", "World Atlas", "Atlas, Revised"]])

        // Once its file is here, the next scan reads it.
        try FileManager.default.copyItem(at: file, to: away.bookFileURL)
        let second = scan()
        XCTAssertEqual(second.said, ["1 duplicate group found"])
        XCTAssertEqual(second.found, [["Atlas", "World Atlas", "Atlas, Revised", "Pocket Atlas"]])

        // A sync brings another edition of one. Nothing goes from its group, and the list then leaves it out: the ISBN
        // was the old file's, and by it the next removal could take the only copy of an edition.
        let replaced = try XCTUnwrap(library.library.books.firstIndex { $0.title == "World Atlas" })
        library.library.books[replaced].md5Hash = "another edition"
        finder.selectedForRemoval = [away.id]
        finder.requestRemoval(preferences: RemovalPreferences(confirmsFirst: false, movesToTrash: false))
        XCTAssertEqual(library.library.books.count, 5)
        XCTAssertEqual(finder.scanResults.map { Set($0.books.map(\.title)) }, [["Atlas", "Atlas, Revised", "Pocket Atlas"]])
    }

    /// A synced book whose file isn't here has only its row's checksum to go by, which can be an older file's. It is never
    /// called identical, and the scan says that it was skipped. Once its file is here, it is compared (B254).
    @MainActor
    func testAFileInTheCloudIsNeverCalledIdentical() throws {
        let away = try makeSyncedEPUB("Pocket Atlas")
        let library = LibraryViewModel(initializeServices: false)
        let finder = DuplicateFinderModel(library: library, sayOutcome: { _ in })
        /// Scans, and returns what was said.
        func scan() -> [String] {
            recordingAnnouncements {
                finder.performScan()
                XCTAssertTrue(waitUntil(timeout: 10) { !finder.isScanning }, "the scan never ended")
            }.announcements.map(\.message)
        }
        let here = try makeSyncedEPUB("Atlas")
        try Data("One and the same file".utf8).write(to: here.bookFileURL)
        library.library = Library(books: [here, away])
        for index in library.library.books.indices {
            library.library.books[index].md5Hash = try FileImportService.md5Hash(of: here.bookFileURL)
        }

        XCTAssertEqual(scan(), ["No duplicates found with the selected criteria. 1 book in the cloud was skipped."])
        XCTAssertTrue(finder.scanResults.isEmpty)

        try FileManager.default.copyItem(at: here.bookFileURL, to: away.bookFileURL)
        XCTAssertEqual(scan(), ["1 duplicate group found"])
        XCTAssertEqual(finder.scanResults.map { Set($0.books.map(\.id)) }, [[here.id, away.id]])
    }

    /// An audiobook of tracks is known by the archive it came from, so an edited copy keeps its first checksum. The tracks
    /// tell the two apart; the titles the listener gave, which are in the manifest, don't (B254).
    func testTracksAreComparedAndTheirManifestIsNot() throws {
        let folder = try makeSandboxDirectory("tracks-compared")
        /// An audiobook with `track` as its one track and `manifest` as its manifest.
        func book(_ name: String, track: String, manifest: String) throws -> Book {
            let audio = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
            try Data(track.utf8).write(to: audio.appendingPathComponent("01.mp3"))
            try Data(manifest.utf8).write(to: audio.appendingPathComponent(AudioManifest.fileName))
            return Book(title: name, format: .audio, filePath: audio.path, md5Hash: "the archive's")
        }
        /// The reading of `book`, which must succeed.
        func reading(_ book: Book) throws -> BookFileReading {
            guard case .read(let reading) = try BookFileReading.read(book) else { throw CocoaError(.fileReadUnknown) }
            return reading
        }
        let original = try book("Original", track: "sound", manifest: "{}")
        let renamed = try book("Renamed", track: "sound", manifest: #"{"title": "Mine"}"#)
        let cut = try book("Cut", track: "soun", manifest: "{}")

        XCTAssertEqual(try reading(original).digest, try reading(renamed).digest)
        XCTAssertNotEqual(try reading(original).digest, try reading(cut).digest)
        // Nothing says that the archive's checksum is wrong, so no row loses it.
        XCTAssertEqual(try reading(cut).verdict(on: cut, isHeldElsewhere: { true }), .isUnproven)
        XCTAssertTrue(try reading(cut).isCurrent(for: cut))
        XCTAssertFalse(try reading(cut).isCurrent(for: original))

        // The folder can survive its only track. The manifest alone is no copy to keep.
        XCTAssertTrue(BookFileReading.hasContent(original))
        try FileManager.default.removeItem(at: original.bookFileURL.appendingPathComponent("01.mp3"))
        XCTAssertFalse(BookFileReading.hasContent(original))
    }

    /// A picture can outlive the document it illustrated, and one track another named in the manifest.
    func testAnAttachmentOrOnlySomeOfTheNamedTracksCannotStandForTheBook() throws {
        let folder = try makeSandboxDirectory("missing-content")
        let package = folder.appendingPathComponent("Manual.rtfd")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let document = Book(title: "Manual", format: .rtfd, filePath: package.path, md5Hash: "document")
        try Data("picture".utf8).write(to: package.appendingPathComponent("Picture.png"))
        XCTAssertFalse(BookFileReading.hasContent(document))
        try Data(#"{\rtf1 Instructions}"#.utf8).write(to: package.appendingPathComponent("TXT.rtf"))
        XCTAssertTrue(BookFileReading.hasContent(document))

        let recording = Book(title: "Manual", format: .audio, filePath: folder.path, md5Hash: "recording")
        try Data(#"{"order":["01.mp3","02.mp3"]}"#.utf8).write(to: folder.appendingPathComponent(AudioManifest.fileName))
        try Data("first".utf8).write(to: folder.appendingPathComponent("01.mp3"))
        XCTAssertFalse(BookFileReading.hasContent(recording))
        try Data("second".utf8).write(to: folder.appendingPathComponent("02.mp3"))
        XCTAssertTrue(BookFileReading.hasContent(recording))
    }

    /// The second disc of an audiobook can't be listed now. It was passed over in silence, and the audiobook was the same
    /// as one that never had it. Nothing says so now, before the comparison or after it (B254).
    func testAnAudiobookWithADiscThatCannotBeListedIsNeverCalledIdentical() throws {
        let audio = try makeSandboxDirectory("unreadable-disc")
        let disc = audio.appendingPathComponent("CD2")
        try FileManager.default.createDirectory(at: disc, withIntermediateDirectories: true)
        try Data("one".utf8).write(to: audio.appendingPathComponent("01.mp3"))
        try Data("two".utf8).write(to: disc.appendingPathComponent("02.mp3"))
        let book = Book(title: "Two Discs", format: .audio, filePath: audio.path, md5Hash: "the archive's")
        guard case .read(let whole) = try BookFileReading.read(book) else { return XCTFail("a readable audiobook wasn't read") }
        XCTAssertEqual(Set(whole.stamps.keys), ["01.mp3", "CD2/02.mp3"])

        XCTAssertEqual(chmod(disc.path, 0), 0)
        defer { chmod(disc.path, 0o755) }

        XCTAssertEqual(try BookFileReading.read(book), .unreadable)
        XCTAssertFalse(whole.isCurrent(for: book))
    }

    // MARK: - The Question Before a Removal (FR91)

    /// A selection that takes every copy of a book is told first, by the
    /// group's heading, and one that empties several groups by their number.
    /// A group that keeps a copy is never named.
    func testTheQuestionSaysFirstThatNoCopyStays() throws {
        let atlas = [makeBook(title: "Atlas", author: "One", hash: "a"), makeBook(title: "Atlas", author: "One", hash: "a")]
        let primer = [makeBook(title: "Primer", author: "Two", hash: "b"), makeBook(title: "Primer", author: "Two", hash: "b")]
        let books = atlas + primer
        let groups = DuplicateFinderEngine.findDuplicates(books: books, filters: [.md5Hash], isbnCache: [:])
        XCTAssertEqual(groups.map(\.matchKey), ["Atlas", "Primer"])

        /// The question for removing `selected`, on the Mac and on the iPhone.
        func questions(removing selected: [Book]) -> [String] {
            let emptied = DuplicateRemoval.emptiedGroups(
                by: Set(selected.map(\.id)), among: groups, present: Set(books.map(\.id))
            )
            return [false, true].map { isPhone in
                DuplicateRemoval.question(
                    for: RemovalWording(.deletePermanently, books: selected), emptying: emptied, syncIsOn: false, isPhone: isPhone
                )
            }
        }

        for question in questions(removing: atlas + primer.prefix(1)) {
            XCTAssertTrue(
                question.hasPrefix("You selected every book in the group “Atlas”, so none of them stays in your library.\n"),
                question
            )
            XCTAssertFalse(question.contains("Primer"), question)
        }
        for question in questions(removing: books) {
            XCTAssertTrue(
                question.hasPrefix("You selected every book in 2 groups, so none of them stays in your library.\n"),
                question
            )
        }
        for question in questions(removing: [try XCTUnwrap(atlas.first), try XCTUnwrap(primer.first)]) {
            XCTAssertFalse(question.contains("You selected every book"), question)
        }
    }

    /// A copy that has left the library since the scan is no copy that
    /// stays: the one still there is the last.
    func testACopyRemovedElsewhereDoesNotCountAsOneThatStays() throws {
        let left = makeBook(title: "Atlas", author: "One", hash: "a")
        let gone = makeBook(title: "Atlas", author: "One", hash: "a")
        let groups = DuplicateFinderEngine.findDuplicates(books: [left, gone], filters: [.md5Hash], isbnCache: [:])

        XCTAssertEqual(
            DuplicateRemoval.emptiedGroups(by: [left.id], among: groups, present: [left.id]).map(\.matchKey),
            ["Atlas"]
        )
        XCTAssertTrue(DuplicateRemoval.emptiedGroups(by: [left.id], among: groups, present: [left.id, gone.id]).isEmpty)
        // Nothing of a group left in the library, or nothing of it selected: no removal of ours empties it.
        XCTAssertTrue(DuplicateRemoval.emptiedGroups(by: [left.id], among: groups, present: []).isEmpty)
        XCTAssertTrue(DuplicateRemoval.emptiedGroups(by: [], among: groups, present: [left.id]).isEmpty)
    }

    /// The Mac's question says that sync deletes the books elsewhere too,
    /// as its Remove question does, and is as it was while sync is off.
    func testTheMacsQuestionNamesTheOtherDevicesWhileSyncIsOn() {
        let wording = RemovalWording(.moveToTrash, books: [makeBook(title: "Atlas", author: "One"), makeBook(title: "Primer", author: "Two")])
        XCTAssertEqual(
            DuplicateRemoval.question(for: wording, emptying: [], syncIsOn: false, isPhone: false),
            wording.confirmationMessage
        )
        XCTAssertEqual(
            DuplicateRemoval.question(for: wording, emptying: [], syncIsOn: true, isPhone: false),
            wording.confirmationMessage + " Sync is on, so what you remove here is also deleted on your other devices."
        )
    }

    /// The iPhone's question ends with the same sentence while sync is on,
    /// since a second iPhone or an iPad loses its copies as the Mac does. It
    /// speaks of the Mac's library alone only while nothing syncs.
    func testThePhonesQuestionNamesTheOtherDevicesWhileSyncIsOn() {
        let wording = RemovalWording(
            DuplicateRemoval.phonePreferences.deletionMode,
            books: [makeBook(title: "Atlas", author: "One"), makeBook(title: "Primer", author: "Two")]
        )
        let start = "2 books will be removed from the library. "
            + "You can recover books from Recently Deleted for 30 days. Their files still take up space. "
        XCTAssertEqual(
            DuplicateRemoval.question(for: wording, emptying: [], syncIsOn: true, isPhone: true),
            start + "Sync is on, so what you remove here is also deleted on your other devices."
        )
        XCTAssertEqual(
            DuplicateRemoval.question(for: wording, emptying: [], syncIsOn: false, isPhone: true),
            start + "Your Mac's library isn't touched."
        )
    }

    /// An EPUB named `title` that came by sync and was never opened here, its
    /// package a placeholder in the test's library with no file yet. The
    /// package goes when the test ends.
    private func makeSyncedEPUB(_ title: String) throws -> Book {
        let row = makeBook(title: title, author: "One")
        let content = SyncContent(
            manifest: "m.manifest.json", format: row.format, dateAdded: row.dateAdded, md5Hash: row.md5Hash,
            totalWordCount: nil, audioDuration: nil
        )
        let book = try SyncPlaceholder.makePackage(for: SyncNewBook(book: row, content: content), storeID: UUID())
        let package = book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        return book
    }

    private func makeBook(
        title: String,
        author: String,
        hash: String = UUID().uuidString
    ) -> Book {
        Book(
            title: title,
            author: author,
            format: .epub,
            filePath: "/tmp/\(UUID().uuidString).epub",
            md5Hash: hash
        )
    }
}

/// The books a check in a hosted results list selects, which a test changes
/// as a check would.
@MainActor
private final class DuplicateSelectionBox: ObservableObject {
    @Published var selection: Set<UUID> = []
}

/// The Duplicate Finder's results list over `groups`, its checks kept in
/// `box`, as the sheet keeps them in its state.
private struct DuplicateSelectionHost: View {
    /// A library of no books, so the rows show each copy as the scan found it.
    var library = LibraryViewModel(initializeServices: false)
    @ObservedObject var box: DuplicateSelectionBox
    let groups: [DuplicateGroup]

    var body: some View {
        DuplicateGroupList(library: library, groups: groups, selection: $box.selection)
    }
}

/// Libraries for the Duplicate Finder's tests.
enum DuplicateFinderFixtures {
    /// `bookCount` books whose authors mostly hold 2 to 10 books each, as
    /// an author scan of a large library finds them: author n holds 2 +
    /// (7n mod 9) books, and every tenth author holds one alone, which no
    /// group lists. 700 books make 116 groups of 688 books.
    static func authorLibrary(bookCount: Int) -> [Book] {
        var books: [Book] = []
        var author = 0
        let epoch = Date(timeIntervalSince1970: 1_700_000_000)
        while books.count < bookCount {
            let held = author % 10 == 9 ? 1 : 2 + (author * 7) % 9
            for _ in 0..<min(held, bookCount - books.count) {
                let number = books.count
                books.append(Book(
                    title: "Shelved Book \(number)",
                    author: "Author \(author)",
                    format: .epub,
                    filePath: "/nonexistent/duplicates/\(number).epub",
                    md5Hash: "duplicates-\(number)",
                    folderPath: "Shelf \(number % 12)",
                    dateAdded: epoch.addingTimeInterval(Double(number) * 3_600)
                ))
            }
            author += 1
        }
        return books
    }
}
