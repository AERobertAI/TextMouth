import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The time remaining leaves out the sections that the listener skips from the place on (FU143): by the book's record, which
/// the Library's rows, their totals and the Continue button go by, and in an open reader, which measures the sections. Until
/// 0.6.20 it counted them, and jumped as each was passed over. The iPhone's tests run these too.
@MainActor
final class SkippedTimeTests: XCTestCase {

    // MARK: - By the Book's Record

    /// A book of 1,000 characters and 100 seconds, at 600 words a minute, that skips `skips`.
    private func book(_ format: BookFormat, skipping skips: [SkippedHeading], at position: ReadingPosition? = nil) -> Book {
        var book = Book(
            title: "Harbour Notes", format: format, filePath: "notes", md5Hash: "notes", readingPosition: position,
            totalWordCount: 1_000, totalCharacterCount: 1_000
        )
        book.audioDuration = 100
        book.setSkippedHeadings(skips)
        return book
    }

    /// The time left of such a book, in seconds.
    private func timeLeft(_ book: Book) throws -> TimeInterval {
        try XCTUnwrap(book.estimatedTimeRemaining(wpm: 600, defaultAudioSpeed: AudioSpeed.normal))
    }

    /// The Library knows no text, so it goes by the length each skip keeps, in a text book and an audiobook alike: before
    /// the section all of it is left out, and behind it nothing. In the middle of it, where the listener hears it to its
    /// end, it counts. A book never opened leaves out all it skips.
    func testARowLeavesOutWhatIsSkippedAhead() throws {
        // The second chapter begins 400 characters into the book, and the section 100 further on.
        let section = SkippedHeading(level: 1, label: "Tolls", chapterIndex: 1, characterOffset: 100, length: 200)
        for format in [BookFormat.txt, .audio] {
            XCTAssertEqual(try timeLeft(book(format, skipping: [section])), 80, accuracy: 0.001, "\(format), never opened")
            for (chapter, offset, global, left) in [
                (0, 0, 0, 80.0), (0, 300, 300, 50), (1, 99, 499, 30.1), (1, 100, 500, 30),
                (1, 150, 550, 45), (1, 300, 700, 30), (2, 0, 800, 20),
            ] as [(Int, Int, Int, Double)] {
                let place = ReadingPosition(chapterIndex: chapter, characterOffset: offset, globalCharacterOffset: global)
                let row = book(format, skipping: [section], at: place)
                XCTAssertEqual(try timeLeft(row), left, accuracy: 0.001, "\(format), \(global)")
                XCTAssertEqual(BookRow.timeRemaining(for: row, wpm: 600, defaultAudioSpeed: 1), try timeLeft(row), "\(format), its row")
            }
        }
    }

    /// A skip that was never measured counts as it did before. A length that no text could have, as in a damaged record,
    /// neither stops TextMouth nor gives a time below 0, and one that can't be read costs only itself.
    func testAMissingOrDamagedLengthCostsOnlyItself() throws {
        /// A skip of the chapter `chapter`, with `length`.
        func skip(_ chapter: Int, _ length: Int?) -> SkippedHeading {
            SkippedHeading(level: 1, label: "Tolls", chapterIndex: chapter, characterOffset: 0, length: length)
        }
        for (skips, left) in [
            ([skip(1, nil)], 100), ([skip(1, -50)], 100), ([skip(1, 200), skip(2, nil)], 80),
            ([skip(1, .max), skip(2, .max)], 0),
        ] as [([SkippedHeading], Double)] {
            XCTAssertEqual(try timeLeft(book(.txt, skipping: skips)), left, accuracy: 0.001, "\(skips.map(\.length))")
        }
        let stored = #"{"level":1,"label":"Tolls","chapterIndex":1,"characterOffset":0,"length":"long"}"#
        XCTAssertEqual(try JSONDecoder().decode(SkippedHeading.self, from: Data(stored.utf8)), skip(1, nil))
    }

    // MARK: - How far a choice reaches

    /// Skip each heading separately in book order, looking ahead for its end
    /// and marking every character by hand. Overlapping choices mark a
    /// character only once. This deliberately shares no scan with the reader.
    private func reference(
        _ skips: [SkippedHeading], in content: DocumentContent
    ) -> (owners: [String: String], removed: Set<Int>) {
        var owners: [String: String] = [:], removed: Set<Int> = []
        let headings = content.allHeadings
        for (i, heading) in headings.enumerated() {
            guard let skip = skips.first(where: { $0.id == heading.id }) else { continue }
            let later = headings[(i + 1)...]
            let stop = later.first { !skip.includesSubheadings || $0.level <= heading.level }
            let limit = skip.includesSubheadings ? content.totalCharacterCount : content.chapterStartOffset(heading.chapterIndex + 1)
            let end = min(limit, stop.map { content.globalOffset(chapterIndex: $0.chapterIndex, localOffset: $0.characterOffset) } ?? limit)
            let start = content.globalOffset(chapterIndex: heading.chapterIndex, localOffset: heading.characterOffset)
            if start < end { removed.formUnion(start..<end) }
            for covered in headings[i...] {
                if covered.id == stop?.id { break }
                if owners[covered.id] == nil { owners[covered.id] = heading.id }
            }
        }
        return (owners, removed)
    }

    /// Empty files, several headings at one place, jumps in level and choices
    /// in any order. Include both older choices and ones from this version.
    func testThreeThousandBooksAgainstTheIndividualSkips() {
        var random = SeededGenerator(state: 144)
        for trial in 0..<3_000 {
            let chapters = (0..<Int.random(in: 2...6, using: &random)).map { _ -> Chapter in
                let count = Int.random(in: 0...36, using: &random)
                let headings = (0..<Int.random(in: 0...7, using: &random)).map { n in
                    Heading(level: Int.random(in: 1...6, using: &random), text: "Heading \(n)",
                            characterOffset: Int.random(in: 0...count, using: &random))
                }.sorted { $0.characterOffset < $1.characterOffset }
                return Chapter(text: String(repeating: "x", count: count), headings: headings)
            }
            let content = DocumentContent(title: "Sections", author: "", chapters: chapters)
            var skips = content.allHeadings.compactMap { heading -> SkippedHeading? in
                guard Bool.random(using: &random) else { return nil }
                return SkippedHeading(heading, includesSubheadings: Bool.random(using: &random))
            }
            skips.shuffle(using: &random)
            let expected = reference(skips, in: content)
            let reach = SkippedSections(skips, in: content.contentIndex)
            var taken: Set<Int> = []
            for (chapter, cuts) in reach.ranges {
                for cut in cuts {
                    let start = content.chapterStartOffset(chapter)
                    taken.formUnion((start + cut.lowerBound)..<(start + cut.upperBound))
                }
            }
            let row = book(.epub, skipping: SkippedSectionFilter.measured(skips, in: content.contentIndex))
            let name = "seed 144, book \(trial)"
            XCTAssertEqual(reach.headingIDs, Set(expected.owners.keys), name)
            XCTAssertEqual(reach.ownerByID, expected.owners, name)
            XCTAssertEqual(taken, expected.removed, name)
            XCTAssertEqual(row.skippedLength(from: nil), expected.removed.count, name)
            for (chapter, entry) in chapters.enumerated() {
                // At a heading or file start the whole piece is skipped. In
                // its middle, count only what comes after the current piece.
                let count = entry.text.utf16.count
                let offset = Int.random(in: 0...count, using: &random)
                var from = offset
                if offset > 0, !entry.headings.contains(where: { $0.characterOffset == offset }) {
                    from = entry.headings.first { $0.characterOffset > offset }?.characterOffset ?? count
                }
                let global = content.globalOffset(chapterIndex: chapter, localOffset: from)
                let left = expected.removed.filter { $0 >= global }.count
                let place = TextPlace(chapter: chapter, offset: offset)
                XCTAssertEqual(row.skippedLength(from: place), left, "\(name), chapter \(chapter), offset \(offset)")
            }
        }
    }

    /// An index only requires a nonempty stored ID. The row the listener
    /// actually chose uses the heading's words, level and place. Never let
    /// a stale ID silence a different heading, even for a legacy choice.
    func testAStoredIDCannotMoveASkipToAnotherHeading() throws {
        let chapter = Chapter(text: "First\nNext", headings: [
            Heading(level: 1, text: "First"), Heading(level: 1, text: "Next", characterOffset: 6)
        ])
        var index = BookContentIndex.build(fromChapters: [chapter], format: .txt)
        let first = try XCTUnwrap(index.allHeadings.first)
        let next = try XCTUnwrap(index.allHeadings.last)
        guard index.chapters.count == 1, index.chapters[0].headings.count == 2 else { return XCTFail("Missing headings.") }
        index.chapters[0].headings[0].id = next.id
        index.chapters[0].headings[1].id = first.id
        for includes in [false, true] {
            let reach = SkippedSections([SkippedHeading(first, includesSubheadings: includes)], in: index)
            XCTAssertEqual(reach.headingIDs, [first.id])
            XCTAssertEqual(reach.ranges, [0: [0..<6]])
            XCTAssertEqual(reach.measured.first?.length, 6)
        }
    }

    /// A new edition can change the next heading's level while the chosen
    /// one stays put. The Library needs the new extent before the next Play.
    func testReplacingTextRemeasuresEvenWhenTheSkippedHeadingStands() throws {
        let first = Heading(level: 1, text: "Fares")
        // Change only the level, so no place has to move to another word.
        func edition(_ level: Int) -> DocumentContent {
            DocumentContent(title: "Fares", author: "", chapters: [
                Chapter(text: "Fares\nZones\nEnd", headings: [
                    first, Heading(level: level, text: "Zones", characterOffset: 6),
                    Heading(level: 1, text: "End", characterOffset: 12)
                ])
            ])
        }
        for (from, to, length) in [(1, 2, 12), (2, 1, 6)] {
            let old = edition(from), new = edition(to)
            var existing = book(.txt, skipping: [SkippedHeading(first, includesSubheadings: true)])
            XCTAssertTrue(existing.measureSkippedSections(in: old.contentIndex))
            for missing in [false, true] {
                // An unanchored bookmark requires a look at the old text.
                // If that file is missing the listener still gets the new length.
                if missing { existing.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 3)] }
                var askedForOld = false
                let moved = DuplicateReplacement.carriedPlaces(
                    of: existing, copy: book(.txt, skipping: []),
                    oldText: {
                        askedForOld = true
                        if missing { throw CocoaError(.fileReadNoSuchFile) }
                        return old
                    }, newText: { new }
                )
                XCTAssertEqual(askedForOld, missing)
                XCTAssertEqual(moved.bookmarks, existing.bookmarks)
                let saved = try XCTUnwrap(moved.skippedHeadings.first)
                XCTAssertEqual(saved.id, first.id)
                XCTAssertTrue(saved.includesSubheadings)
                XCTAssertEqual(saved.length, length)
                XCTAssertEqual(saved.lengthAhead(of: TextPlace(chapter: 0, offset: 3)), length - 6)
            }
        }
    }

    /// A re-read can put a formerly independent choice inside another.
    /// Keep both choices until Include, but charge the covered words once,
    /// including a file with no heading and the opening of the next file.
    func testOverlapsAndFileOpeningsSurviveTheLibraryRoundTrip() throws {
        let content = DocumentContent(title: "Sections", author: "", chapters: [
            Chapter(text: "aabbb", headings: [Heading(level: 2, text: "Fares", characterOffset: 2)]),
            Chapter(text: "cccc"),
            Chapter(text: "ddeeeff", headings: [
                Heading(level: 4, text: "Returns", characterOffset: 2),
                Heading(level: 1, text: "Routes", characterOffset: 5)
            ])
        ])
        let first = try XCTUnwrap(content.allHeadings.first)
        let child = try XCTUnwrap(content.allHeadings.first { $0.level == 4 })
        let parent = SkippedHeading(first, includesSubheadings: true)
        let nested = SkippedHeading(child)
        let list = SkippedSectionFilter.measured([nested, parent, parent], in: content.contentIndex)
        var row = book(.epub, skipping: list)
        XCTAssertEqual(row.skippedLength(from: nil), 12)
        for (chapter, offset, expected) in [(0, 3, 9), (1, 2, 5), (2, 1, 3), (2, 2, 3), (2, 3, 0)] {
            let place = TextPlace(chapter: chapter, offset: offset)
            row.readingPosition = ReadingPosition(chapterIndex: chapter, characterOffset: offset)
            let saved = try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(row))
            XCTAssertEqual(row.skippedLength(from: place), expected, "open at \(place)")
            XCTAssertEqual(saved.skippedLength(from: place), expected, "saved at \(place)")
            XCTAssertEqual(saved.skippedLength(from: nil), 12)
            let record = try JSONDecoder().decode(BookInfo.self, from: JSONEncoder().encode(row.makeBookInfo()))
            XCTAssertEqual(record.state.skippedHeadings?.first { $0.id == parent.id }?.lengthAhead(of: place), expected)
        }
        let old = SkippedSections([SkippedHeading(first), nested], in: content.contentIndex)
        XCTAssertEqual(old.ranges, [0: [2..<5], 2: [2..<5]])
        XCTAssertEqual(old.measured.map(\.length), [3, 3])
    }

    /// When an edit moves a heading, the record has only the saved place's
    /// measure and the reader has all the pieces. Either can take the other's
    /// move. Changing the reach at the same heading still wins over a move.
    func testAStoredSkipMovesWithItsHeadingDespiteItsShorterMeasure() throws {
        let heading = Heading(level: 1, text: "Fares")
        let chapter = Chapter(text: "Fares\nZones", headings: [
            heading, Heading(level: 2, text: "Zones", characterOffset: 6)
        ])
        let index = BookContentIndex.build(fromChapters: [chapter], format: .txt)
        var live = book(.txt, skipping: [SkippedHeading(heading, includesSubheadings: true)],
                        at: ReadingPosition(characterOffset: 2))
        XCTAssertTrue(live.measureSkippedSections(in: index))
        let original = live.relocatablePlaces
        let newHeading = Heading(level: 1, text: "Fares", chapterIndex: 1)
        var moved = original
        moved.skippedHeadings = original.skippedHeadings.map { $0.moved(to: newHeading, anchor: $0.anchor) }
        let move = MovedPlaces(bookID: live.id, original: original, moved: moved, snapshot: nil)

        // A rebuild takes the moves into the latest record, then narrows
        // the moves it gives the reader to those the record accepted.
        let record = try JSONDecoder().decode(BookInfo.self, from: JSONEncoder().encode(live.makeBookInfo()))
        var saved = Book(record: record, filePath: live.filePath, folderPath: "", tmbDirectoryName: "")
        XCTAssertTrue(saved.takeMovedPlaces(original: original, moved: moved))
        XCTAssertEqual(saved.skippedHeadingIDs, [newHeading.id])
        let reopened = try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(saved))
        let taken = move.taken(by: reopened)
        XCTAssertTrue(live.takeMovedPlaces(original: taken.original, moved: taken.moved))
        XCTAssertEqual(live.skippedHeadingIDs, [newHeading.id])
        XCTAssertEqual(live.skippedHeadings?.first?.includesSubheadings, true)

        saved.setSkippedHeadings([SkippedHeading(heading)])
        XCTAssertFalse(saved.takeMovedPlaces(original: original, moved: moved))
        XCTAssertEqual(saved.skippedHeadings, [SkippedHeading(heading)])
        XCTAssertEqual(move.taken(by: saved).moved.skippedHeadings, original.skippedHeadings)
    }

    // MARK: - In an Open Reader

    /// A comic may have a heading per page. Measure the whole reader action
    /// and ensure that neither the choices nor the saved measure grow by page.
    func testOneChoiceForFiveThousandHeadings() throws {
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let reader = makeLongBookReader(parts: 1)
        defer { reader.close() }
        let count = 5_000
        let headings = (0..<count).map { page in
            Heading(level: page == 0 ? 1 : 3, text: "Page \(page)", characterOffset: page * 5)
        }
        let chapter = Chapter(text: String(repeating: "Page\n", count: count), headings: headings)
        reader.content = DocumentContent(title: reader.book.title, author: "", chapters: [chapter])
        let first = try XCTUnwrap(reader.headings.first)
        let last = try XCTUnwrap(reader.headings.last)
        let start = Date()
        reader.toggleHeadingSkip(first)
        let skip = Date().timeIntervalSince(start)
        XCTAssertEqual(reader.skippedHeadingIDs.count, count)
        XCTAssertEqual(reader.book.skippedHeadingIDs, [first.id])
        XCTAssertEqual(reader.book.skippedLength(from: TextPlace(chapter: 0, offset: 12_501)), 12_495)
        let stored = try JSONEncoder().encode(reader.book.skipsForStorage)
        XCTAssertLessThan(stored.count, 4_096)
        let included = Date()
        reader.toggleHeadingSkip(last)
        let undo = Date().timeIntervalSince(included)
        XCTAssertNil(reader.book.skippedHeadings)
        print("FU144 \(count) headings, skip \(skip * 1000) ms, include \(undo * 1000) ms, \(stored.count) bytes")
        XCTAssertLessThan(max(skip, undo), TestMachine.allowed(0.5))
    }

    /// A section skipped in the reader is out of the time remaining at once, there and in the Library, and back as soon as it
    /// is included again. An edit of the text measures it anew. Skipping a part replaces the skip on its last page.
    func testAReaderMeasuresTheSectionsItSkips() throws {
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let reader = makeLongBookReader(parts: 2)
        defer { reader.close() }
        let content = try XCTUnwrap(reader.content)
        let whole = reader.timeRemaining, character = reader.totalEstimatedTime / Double(content.totalCharacterCount)
        let headings = reader.headings
        guard headings.count == 200, content.chapters.count == 2 else { return XCTFail("the book has \(headings.count) headings") }
        let part = headings[100], page = headings[5], last = headings[199]
        let length = headings[6].characterOffset - page.characterOffset
        let partLength = content.chapters[1].text.utf16Length

        reader.toggleHeadingSkip(page)
        XCTAssertEqual(reader.timeRemaining, whole - character * Double(length), accuracy: 0.001)
        XCTAssertEqual(reader.displayTimeRemaining, reader.timeRemaining, accuracy: 0.001)
        reader.toggleHeadingSkip(last)
        reader.toggleHeadingSkip(part)
        XCTAssertEqual(reader.timeRemaining, whole - character * Double(length + partLength), accuracy: 0.001)
        let row = try XCTUnwrap(reader.libraryViewModel.bookByID(reader.book.id))
        XCTAssertEqual(row.skippedHeadings?.map(\.length), [length, partLength])
        XCTAssertEqual(row.skippedHeadingIDs, [page.id, part.id])
        XCTAssertTrue(reader.isHeadingSkipped(last))

        // Six more characters in the skipped page.
        var chapters = content.chapters
        let text = chapters[0].text, words = "\(page.text)\n"
        let edited = text.replacingOccurrences(of: words, with: words + "Later ")
        XCTAssertEqual(edited.utf16Length, text.utf16Length + 6)
        chapters[0] = Chapter(title: chapters[0].title, text: edited, headings: chapters[0].headings.map {
            Heading(level: $0.level, text: $0.text, characterOffset: $0.characterOffset + ($0.characterOffset > page.characterOffset ? 6 : 0))
        })
        reader.showEditedText(DocumentContent(title: content.title, author: content.author, chapters: chapters))
        let reread = try XCTUnwrap(reader.libraryViewModel.bookByID(reader.book.id))
        XCTAssertEqual(reread.skippedHeadings?.map(\.length), [length + 6, partLength])

        reader.toggleHeadingSkip(last)
        XCTAssertEqual(reader.lastAnnouncement, VoiceAndSpeedWording.sectionIncluded(part.text))
        XCTAssertEqual(reader.skippedHeadingIDs, [page.id])
        reader.toggleHeadingSkip(page)
        XCTAssertNil(reader.book.skippedHeadings)
        XCTAssertEqual(reader.book.skippedLength(from: nil), 0)
    }

    /// The first opening measures what an earlier TextMouth skipped, for the reader and the Library, and changes nothing
    /// else of the skip. A skip that names no heading of the text has no length, and a second look finds nothing to save.
    func testAnOpeningMeasuresTheSkipsOfAnEarlierVersion() throws {
        let reader = makeLongBookReader(parts: 1)
        defer { reader.close() }
        let library = reader.libraryViewModel, id = reader.book.id, headings = reader.headings
        guard headings.count == 100 else { return XCTFail("the book has \(headings.count) headings") }
        let skip = SkippedHeading(headings[3]), unknown = SkippedHeading(level: 1, label: "Gone", chapterIndex: 7, characterOffset: 0)
        library.updateBook(id: id) { $0.setSkippedHeadings([skip, unknown]) }
        reader.book.setSkippedHeadings([skip, unknown])

        reader.measureSkippedSections()

        var measured = skip
        measured.length = headings[4].characterOffset - skip.characterOffset
        XCTAssertEqual(reader.book.skippedHeadings, [measured, unknown])
        var row = try XCTUnwrap(library.bookByID(id))
        XCTAssertEqual(row.skippedHeadings, [measured, unknown])
        XCTAssertEqual(row.skippedHeadingIDs, [skip.id, unknown.id])
        let index = try XCTUnwrap(reader.content?.contentIndex)
        XCTAssertFalse(row.measureSkippedSections(in: index), "there is nothing left to save")
    }
}
