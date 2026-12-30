import XCTest
@testable import TextMouth
import TextMouthBase
@testable import TextMouthParsers

/// Redo Text Extraction on scans some of whose pages come back with less text
/// than before (B225): the listener is asked once, at its end, and until they
/// answer, nothing of a book changes, whether or not TextMouth is quit. What
/// could be lost is text better than the new, and the places in it.
@MainActor
final class HeldTextReadingTests: ScanReadingTestCase {

    /// A library of `books`, whose scans are then read as `poorer` by Redo Text Extraction.
    private func redone(_ books: [Book], reading pages: [String?] = poorer) async -> LibraryViewModel {
        let model = makeModel(with: books)
        recognize(pages)
        let outcome = await model.redoAllTextExtractionReturningOutcome()
        XCTAssertEqual(outcome, .success(nil), "a book was not read")
        return model
    }

    /// What the library asks about its scans; a failure when it asks nothing.
    private func question(in model: LibraryViewModel) async throws -> PoorerPagesQuestion {
        let asked = await model.poorerPagesQuestion()
        return try XCTUnwrap(asked)
    }

    /// The choice between scan readings names the digest of the text it
    /// was made against. An opening must not silently dispose of the choice.
    func testEditTextWaitsForTheScanChoiceBeforeChangingPunctuation() async throws {
        let pages = Self.words.map { $0 + #"\."# }
        let book = try makeScan(pages: pages)
        let model = await redone([book])
        let asked = try await question(in: model)

        let original = try await model.textEditBaseline(of: book, access: .live).get()
        XCTAssertEqual(original.cache, book.textCacheFingerprint?.cache)
        XCTAssertEqual(try text(of: book), markdown(pages))
        let waiting = try await question(in: model)
        XCTAssertEqual(waiting, asked)
        let answer = await model.settle(asked, with: nil)
        XCTAssertEqual(answer, .success(nil))

        let opened = try await model.textEditBaseline(of: book, access: .live).get()
        XCTAssertNotEqual(opened.cache.digest, original.cache.digest)
        XCTAssertEqual(try text(of: book), markdown(Self.words.map { $0 + "." }))
        let saved = try recordedBook(like: book)
        XCTAssertEqual(saved.pageReaderVersion, book.pageReaderVersion)
        XCTAssertEqual(saved.relocatablePlaces, book.relocatablePlaces)
        try assertPlacesFollowTheirWords(in: saved)
    }

    // MARK: The Three Choices

    /// Each choice gives the book its text, whole, with every place at its
    /// words, in the library's row and in the book's record; before it the
    /// book has its old text to the byte. Nothing is left to ask after it.
    func testTheListenersChoiceDecidesTheText() async throws {
        let choices: [(text: HeldTextReading.Text?, pages: [String], said: String?)] = [
            (.betterPages, Self.better, "1 book now has the new text."),
            (.whole, Self.poorer, "1 book now has the new text."),
            (nil, Self.words, nil),
        ]
        for choice in choices {
            let book = try makeScan()
            let before = try XCTUnwrap(contents(of: MarkdownCacheService.cacheURL(for: book)))

            let model = await redone([book])

            XCTAssertEqual(contents(of: MarkdownCacheService.cacheURL(for: book)), before)
            XCTAssertEqual(model.bookByID(book.id)?.relocatablePlaces, book.relocatablePlaces)
            let question = try await question(in: model)
            XCTAssertEqual(question, PoorerPagesQuestion(scans: [.init(bookID: book.id, title: book.title, pagesWithLess: 2, home: .shared)]))

            let answered = await model.settle(question, with: choice.text)

            XCTAssertEqual(answered, .success(choice.said))
            XCTAssertEqual(try text(of: book), markdown(choice.pages))
            for saved in [try XCTUnwrap(model.bookByID(book.id)), try recordedBook(like: book)] {
                try assertPlacesFollowTheirWords(in: saved, expectsMonday: choice.text != .whole)
                XCTAssertEqual(saved.pageReaderVersion, PageReaderVersions.current(for: .pdf))
            }
            XCTAssertFalse(snapshotsHoldACopy(of: book))
            let left = await model.poorerPagesQuestion()
            XCTAssertNil(left)
        }
    }

    // MARK: One Question

    /// Every scan of the run is in the one question at its end; a book that
    /// read as well as before has its new text already. Where Settings shows
    /// the question, what the redo did is said with what the answer did.
    func testSettingsAsksOnceAboutAllTheBooks() async throws {
        let scans = [try makeScan("Harbour"), try makeScan("Quay")]
        let letter = try commitCache(of: makePackagedBook())
        let model = makeModel(with: scans + [letter])
        recognize(Self.poorer)
        let progress = model.textExtraction
        progress.rowsAreShown = { true }
        var spoken: [String] = []

        await progress.redo(in: model) { spoken.append($0) }

        XCTAssertEqual(spoken, [], "the alert is read by itself")
        let question = try XCTUnwrap(progress.poorerPages)
        XCTAssertEqual(question.scans.map(\.bookID), scans.map(\.id))
        XCTAssertEqual(
            ScanReadingWording.lessTextMessage(question),
            "4 pages came back with less text than before. They are in 2 books: “\(scans[0].title)” and “\(scans[1].title)”. "
                + "Nothing has changed yet. You can take the new text but keep the old text where there was more, "
                + "take all of the new text, or change nothing."
        )
        progress.asksAboutPoorerPages = false

        await progress.answer(question, with: .betterPages, in: model) { spoken.append($0) }

        XCTAssertEqual(spoken, ["Done. 2 books now have the new text."])
        XCTAssertEqual(progress.lastRedo?.message, spoken.first)
        for scan in scans { XCTAssertEqual(try text(of: scan), markdown(Self.better)) }
    }

    /// When Settings was left, no alert brings it back: the listener hears
    /// that books wait. The rows ask as they come on screen, and a book's
    /// reader about its own.
    func testALeftSettingsAsksWhenItIsOpenedAgain() async throws {
        let book = try makeScan(), other = try makeScan("Quay")
        let model = makeModel(with: [book, other])
        recognize(Self.poorer)
        let progress = model.textExtraction
        var spoken: [String] = []

        await progress.redo(in: model) { spoken.append($0) }

        XCTAssertEqual(spoken, [
            "Done. 2 books came back with less text on some pages, and keep their text until you choose. TextMouth asks when you open one.",
        ])
        XCTAssertNil(progress.poorerPages)
        let own = await model.poorerPagesQuestion(about: other.id)
        XCTAssertEqual(own?.scans.map(\.bookID), [other.id])

        // Back in the window that stood behind another, they are asked once; opened anew, once more.
        progress.rowsAreShown = { true }
        await progress.askAboutPoorerPages(in: model, rowsAppeared: false)
        let question = try XCTUnwrap(progress.poorerPages)
        XCTAssertEqual(question.scans.map(\.bookID), [book.id, other.id])
        progress.asksAboutPoorerPages = false
        await progress.askAboutPoorerPages(in: model, rowsAppeared: false)
        XCTAssertNil(progress.poorerPages, "the window that is key again as the alert closes asks the same")
        await progress.askAboutPoorerPages(in: model, rowsAppeared: true)
        XCTAssertEqual(progress.poorerPages, question)
        await progress.answer(question, with: nil, in: model) { spoken.append($0) }
        XCTAssertEqual(spoken.count, 1, "nothing was done, so nothing is said")
        XCTAssertEqual(try text(of: book), markdown(Self.words))
    }

    // MARK: Quitting

    /// TextMouth quit before the answer asks the same at its next start, and
    /// the answer then does the same.
    func testAQuitBeforeTheAnswerKeepsTheQuestion() async throws {
        let book = try makeScan()
        let asked = await redone([book]).poorerPagesQuestion()

        let next = makeModel(with: [try recordedBook(like: book)])
        let question = try await question(in: next)

        XCTAssertEqual(question, asked)
        await next.settle(question, with: .betterPages)
        XCTAssertEqual(try text(of: book), markdown(Self.better))
        try assertPlacesFollowTheirWords(in: try recordedBook(like: book))
    }

    /// TextMouth stopped with the chosen text written and the book's record
    /// not: the next start puts the old text back, and asks again.
    func testAStopWhileTheChosenTextIsWrittenLeavesTheOldTextAndTheQuestion() async throws {
        let book = try makeScan()
        let before = try text(of: book)
        _ = await redone([book])
        let reading = try XCTUnwrap(HeldTextReadings.reading(of: book.id))
        let batch = MarkdownCacheService.BatchWrite(access: .live)
        defer { batch.finish(book, committed: false) }
        _ = try MarkdownCacheService.generateReportedCacheContent(
            for: book, from: .reading(reading, .whole, report: ExtractionReport()), replacingEditedText: true, batch: batch
        )
        XCTAssertEqual(try text(of: book), markdown(Self.poorer), "the stop must come after the write, or this proves nothing")
        RereadJournal.forgetJournalsInUse()

        let next = makeModel(with: [book])
        XCTAssertEqual(next.settleStoppedRereads(), [.putBack])

        XCTAssertEqual(try text(of: book), before)
        let question = await next.poorerPagesQuestion()
        XCTAssertEqual(question?.scans.map(\.bookID), [book.id])
    }

    // MARK: What the Answer Must Not Replace

    /// A question in a reader can still be open when Settings finishes another redo. Even with the
    /// same number of poorer pages, neither accepting nor rejecting the first reading decides the second.
    func testEarlierQuestionCannotTakeOrDiscardANewerReading() async throws {
        let book = try makeScan()
        let model = await redone([book])
        let earlier = try await question(in: model)

        recognize(Self.poorer.map { $0 == "The ferry" ? "The bus" : $0 })
        let outcome = await model.redoAllTextExtractionReturningOutcome()
        XCTAssertEqual(outcome, .success(nil))
        let latest = try await question(in: model)
        XCTAssertEqual(earlier.pagesWithLess, latest.pagesWithLess)
        XCTAssertNotEqual(earlier, latest)

        for choice in [HeldTextReading.Text.whole, nil] {
            let result = await model.settle(earlier, with: choice)
            XCTAssertEqual(result, .success(nil))
            XCTAssertEqual(try text(of: book), markdown(Self.words))
            let waiting = await model.poorerPagesQuestion()
            XCTAssertEqual(waiting, latest)
        }
        await model.settle(latest, with: .betterPages)
        XCTAssertEqual(try text(of: book), markdown(Self.better))
    }

    /// Text the listener saved after the redo is not the text the reading was
    /// made beside: the answer leaves it, and says so.
    func testAnAnswerNeverReplacesALaterEdit() async throws {
        let book = try makeScan()
        let model = await redone([book])
        let question = try await question(in: model)
        let edit = markdown(Self.words) + "\n\nA line of my own."
        try Data(edit.utf8).write(to: MarkdownCacheService.cacheURL(for: book), options: .atomic)

        let answered = await model.settle(question, with: .whole)

        XCTAssertEqual(answered, LibraryViewModel.textReextractionOutcome(skippedInCloud: 0, unread: [book.title]))
        XCTAssertEqual(try text(of: book), edit)
        XCTAssertNil(HeldTextReadings.reading(of: book.id))
    }

    /// A book whose text is only in the cloud when the listener answers is
    /// left, counted, and asked about again.
    func testAnAnswerForABookInTheCloudWaits() async throws {
        let book = try makeScan()
        let model = await redone([book])
        let question = try await question(in: model)
        cloud.markDataless(MarkdownCacheService.cacheURL(for: book))

        let answered = await model.settle(question, with: .whole, access: cloud.access)

        XCTAssertEqual(answered, LibraryViewModel.textReextractionOutcome(skippedInCloud: 1))
        XCTAssertEqual(try text(of: book), markdown(Self.words))
        let again = await model.poorerPagesQuestion()
        XCTAssertEqual(again, question)
    }

    // MARK: When Nothing Is Asked

    /// A page that recognition fails on gives no text to choose, so the book
    /// is named among those that couldn't be read again, as before.
    func testAFailedPageAsksNothing() async throws {
        let book = try makeScan()
        let model = makeModel(with: [book])
        recognize([Self.poorer[0], nil, Self.poorer[2], Self.poorer[3]])

        let outcome = await model.redoAllTextExtractionReturningOutcome()

        XCTAssertEqual(outcome, LibraryViewModel.textReextractionOutcome(skippedInCloud: 0, unread: [book.title]))
        XCTAssertEqual(try text(of: book), markdown(Self.words))
        let question = await model.poorerPagesQuestion()
        XCTAssertNil(question)
    }

    /// The package stays after Remove from Library Only. The proposed readings outside it
    /// belong to the old library entry and must not follow a later import of that package.
    func testLibraryOnlyRemovalDropsPendingReadingsAndKeepsTheBook() async throws {
        let book = try makeScan()
        let model = await redone([book])
        XCTAssertNotNil(HeldTextReadings.reading(of: book.id))
        model.removeBooksFromLibraryOnly([book])
        XCTAssertNil(model.bookByID(book.id))
        XCTAssertNil(HeldTextReadings.reading(of: book.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
        XCTAssertEqual(try text(of: book), markdown(Self.words))
    }

    /// The launch forgets the readings of books that left the library with
    /// their packages kept, and no others.
    func testTheLaunchForgetsTheReadingsOfBooksThatAreGone() async throws {
        let book = try makeScan(), gone = try makeScan("Quay")
        _ = await redone([book, gone])
        let looked = expectation(description: "the launch's pass")

        let next = makeModel(with: [try recordedBook(like: book)])
        next.extractMissingContentCaches { looked.fulfill() }
        await fulfillment(of: [looked], timeout: 20)

        XCTAssertNotNil(HeldTextReadings.reading(of: book.id))
        XCTAssertNil(HeldTextReadings.reading(of: gone.id))
    }

    /// A reading that waits goes once a later redo reads every page as well
    /// as before, and with its book.
    func testAReadingIsForgottenWithItsTextOrItsBook() async throws {
        let book = try makeScan(), gone = try makeScan("Quay")
        let model = await redone([book, gone])
        XCTAssertNotNil(HeldTextReadings.reading(of: gone.id))
        model.removeDeletedBook(gone)
        XCTAssertNil(HeldTextReadings.reading(of: gone.id))

        recognize(Self.better)
        let outcome = await model.redoAllTextExtractionReturningOutcome()

        XCTAssertEqual(outcome, .success(nil))
        XCTAssertEqual(try text(of: book), markdown(Self.better))
        XCTAssertNil(HeldTextReadings.reading(of: book.id))
    }
}
