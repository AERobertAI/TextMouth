import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// The words of the imports under way (FR10), pinned, so the import overlay
/// and VoiceOver say exactly these: the book under way and its step, named
/// as its failure would name it, the archive's extraction, the count, and
/// what VoiceOver reads for the overlay.
final class ImportProgressWordingTests: XCTestCase {

    // MARK: - The Book and Its Step

    /// Every step a book can be at is named as its failure names it
    /// (`ImportStep.activity`), begun in lowercase, so the overlay and a
    /// failure use the same words for the same step.
    func testEveryStepIsNamedAsItsFailureNamesIt() {
        let expected: [(ImportStep, String)] = [
            (.checkingFormat, "checking its format"),
            (.readingSource, "reading the file"),
            (.preparingPackage, "creating its package"),
            (.copying, "copying it into the library"),
            (.extractingArchive, "extracting the archive"),
            (.readingManifest, "reading its manifest"),
            (.convertingAudio, "converting its DAISY audio"),
            (.checkingPackage, "checking the package"),
            (.readingText, "reading its text"),
            (.readingAudio, "reading its audio"),
            (.savingRecord, "saving its bookInfo.json file"),
            (.publishing, "adding it to the library folder"),
            (.reinstating, "returning it to the library")
        ]
        for (step, phrase) in expected {
            XCTAssertEqual(ImportProgressWording.step(step), phrase)
            XCTAssertEqual(phrase.prefix(1).uppercased() + phrase.dropFirst(), step.activity, "\(step) is worded unlike its failure")
        }
    }

    /// The book a batch is importing is named by its number of the total,
    /// its name in the archive, and its step.
    func testTheBookLineNamesTheBookItsNumberAndItsStep() {
        XCTAssertEqual(
            ImportProgressWording.book("Moby Dick.epub", number: 3, of: 100, step: .readingText),
            "Book 3 of 100: “Moby Dick.epub”, reading its text"
        )
        XCTAssertEqual(
            ImportProgressWording.book("Talking Book", number: 1, of: 1, step: .readingSource),
            "Book 1 of 1: “Talking Book”, reading the file"
        )
    }

    /// The one book an import brings in, a file or an archive holding one
    /// book, is named with the step it is at, and an audiobook's archive
    /// with how far it has been extracted, while it is.
    func testTheOneBookLineNamesTheBookAndItsStep() {
        XCTAssertEqual(ImportProgressWording.book("Moby Dick.epub", step: .readingText), "“Moby Dick.epub”, reading its text")
        XCTAssertEqual(
            ImportProgressWording.book("Harbor Talks.zip", step: .extractingArchive),
            "“Harbor Talks.zip”, extracting the archive"
        )
        XCTAssertEqual(
            ImportProgressWording.book(
                "Harbor Talks.zip",
                step: .extractingArchive,
                extraction: ArchiveExtractionProgress(entriesDone: 12, entries: 30, bytesDone: 120_000_000, bytes: 340_000_000)
            ),
            "“Harbor Talks.zip”, extracting the archive: 12 of 30 items, 120 MB of 340 MB"
        )
    }

    // MARK: - It Is Moving

    /// The time on a book is said once it has taken 10 seconds, counted in
    /// steps of 5 seconds, so a book that never leaves its step shows as a
    /// time that keeps growing, while what VoiceOver reads changes only
    /// every few seconds.
    func testTheTimeOnABookIsSaidOnceItIsLongInStepsOfFiveSeconds() {
        XCTAssertEqual(ImportProgressWording.timeOnBookShownAfter, 10)
        XCTAssertEqual(ImportProgressWording.timeOnBookStep, 5)
        XCTAssertNil(ImportProgressWording.timeOnBook(0))
        XCTAssertNil(ImportProgressWording.timeOnBook(9.9))
        XCTAssertEqual(ImportProgressWording.timeOnBook(10), "10 seconds on this book")
        XCTAssertEqual(ImportProgressWording.timeOnBook(14.9), "10 seconds on this book")
        XCTAssertEqual(ImportProgressWording.timeOnBook(15), "15 seconds on this book")
        XCTAssertEqual(ImportProgressWording.timeOnBook(60), "1 minute on this book")
        XCTAssertEqual(ImportProgressWording.timeOnBook(69.9), "1 minute, 5 seconds on this book")
        XCTAssertEqual(ImportProgressWording.timeOnBook(3_725), "1 hour, 2 minutes, 5 seconds on this book")
        XCTAssertNil(ImportProgressWording.timeOnBook(.nan))
    }

    // MARK: - The Time Left

    /// The time left is said in steps that suit its size, so an estimate
    /// recomputed as each book finishes changes its words only when it moves
    /// by a step that matters: less than a minute, then whole minutes under
    /// 10, five minutes under an hour, and a quarter hour beyond.
    func testTimeLeftIsRoundedToStepsThatSuitItsSize() {
        let expected: [(TimeInterval, String)] = [
            (0, "Less than a minute left"),
            (59, "Less than a minute left"),
            (60, "About 1 minute left"),
            (89, "About 1 minute left"),
            (90, "About 2 minutes left"),
            (4 * 60 + 29, "About 4 minutes left"),
            (9 * 60 + 40, "About 10 minutes left"),
            (12 * 60 + 29, "About 10 minutes left"),
            (12 * 60 + 30, "About 15 minutes left"),
            (58 * 60, "About 1 hour left"),
            (70 * 60, "About 1 hour, 15 minutes left"),
            (2 * 3_600 + 31 * 60, "About 2 hours, 30 minutes left")
        ]
        for (seconds, words) in expected {
            XCTAssertEqual(ImportProgressWording.timeLeft(seconds), words, "\(seconds) seconds")
        }
    }

    /// The imports waiting behind the one shown are counted, in agreement
    /// with their number (FR10).
    func testTheImportsWaitingAreCounted() {
        XCTAssertEqual(ImportProgressWording.waiting(1), "1 more import waiting")
        XCTAssertEqual(ImportProgressWording.waiting(2), "2 more imports waiting")
    }

    /// Once Cancel is pressed the overlay says the import stops after the
    /// book under way, now when the book is one Cancel stops at once, or,
    /// before any book, only that it is cancelling.
    func testCancellingIsSaidInPlaceOfTheTimeLeft() {
        XCTAssertEqual(ImportProgressWording.cancelling(.afterThisBook), "Cancelling after this book...")
        XCTAssertEqual(ImportProgressWording.cancelling(.stopsNow), "Cancelling now...")
        XCTAssertEqual(ImportProgressWording.cancelling(.atNextStep), "Cancelling...")
        XCTAssertEqual(ImportProgressWording.cancellingLine, "Cancelling...")
        XCTAssertEqual(FeedDownloadProgressWording.cancelling, ImportProgressWording.cancellingLine, "the feed section's words are not the overlay's")
    }

    // MARK: - Counts and Extraction

    /// The count says the books done of the total, with the overlay's noun
    /// agreeing with the total, as the overlay's count line shows it, under
    /// the overlay's title; a ZIP import starts by saying it extracts the
    /// archive. Until October 10, 2026 one book was "0 of 1 books
    /// processed", and the text cache's "0 of 1 books extracted" (REV13).
    func testTheCountTheTitleAndTheStart() {
        XCTAssertEqual(ImportProgressWording.count(done: 2, of: 100), "2 of 100 books processed")
        XCTAssertEqual(ImportProgressWording.count(done: 0, of: 1), "0 of 1 book processed")
        XCTAssertEqual(ImportProgressWording.count(done: 1, of: 1), "1 of 1 book processed")
        XCTAssertEqual(TextExtractionProgress.count(done: 3, of: 60), "3 of 60 books extracted")
        XCTAssertEqual(TextExtractionProgress.count(done: 0, of: 1), "0 of 1 book extracted")
        XCTAssertEqual(TextExtractionProgress.message("Updating text cache", done: 3, of: 60), "Updating text cache: 3 of 60...")
        XCTAssertEqual(ImportProgressWording.startingArchive, "Extracting archive...")
        XCTAssertEqual(ImportProgressWording.title, "Importing Books")
    }

    /// The Mac's three progress displays count in the interface's language,
    /// the noun agreeing with the total and the numbers in the region's form
    /// (B150). Until December 21, 2026 each showed an English count, "3 of 60
    /// books extracted", under a title in the listener's language, and
    /// VoiceOver read it so.
    func testEveryProgressDisplayCountsInTheInterfaceLanguage() {
        InterfaceLanguage.withScope(language: "de", region: "DE") {
            XCTAssertEqual(ImportProgressWording.count(done: 3, of: 10), "3 von 10 Büchern verarbeitet")
            XCTAssertEqual(TextExtractionProgress.count(done: 3, of: 1_500), "3 von 1.500 Büchern extrahiert")
            XCTAssertEqual(TextExtractionProgress.count(done: 0, of: 1), "0 von 1 Buch extrahiert")
            XCTAssertEqual(TextExtractionProgress.message("Textcache wird aktualisiert", done: 3, of: 60), "Textcache wird aktualisiert: 3 von 60…")
            XCTAssertEqual(OggConversionProgress.percentConverted(42), "42 Prozent umgewandelt")
        }
        InterfaceLanguage.withScope(language: "ar", region: "EG") {
            let count = InterfaceLanguagePickerWording.withoutIsolates(TextExtractionProgress.count(done: 3, of: 60))
            XCTAssertEqual(count, "٣ من ٦٠ كتابًا تم استخراج نصه")
        }
    }

    /// The extraction line counts the archive's items and the bytes they
    /// declare, written as Finder writes sizes, from "0 bytes" up; an
    /// archive declaring no bytes is counted by its items alone (FR10).
    func testTheExtractionLineCountsItemsAndBytes() {
        XCTAssertEqual(
            ImportProgressWording.extracting(
                archive: "Library Export.zip",
                progress: ArchiveExtractionProgress(entriesDone: 120, entries: 300, bytesDone: 1_200_000_000, bytes: 3_400_000_000)
            ),
            "Extracting “Library Export.zip”: 120 of 300 items, 1.2 GB of 3.4 GB..."
        )
        XCTAssertEqual(
            ImportProgressWording.extracting(
                archive: "Library Export.zip",
                progress: ArchiveExtractionProgress(entriesDone: 0, entries: 300, bytesDone: 0, bytes: 45_000_000)
            ),
            "Extracting “Library Export.zip”: 0 of 300 items, 0 bytes of 45 MB..."
        )
        XCTAssertEqual(
            ImportProgressWording.extracting(
                archive: "Folders.zip",
                progress: ArchiveExtractionProgress(entriesDone: 2, entries: 3, bytesDone: 0, bytes: 0)
            ),
            "Extracting “Folders.zip”: 2 of 3 items..."
        )
        XCTAssertEqual(
            ImportProgressWording.extracted(ArchiveExtractionProgress(entriesDone: 120, entries: 300, bytesDone: 1_200_000_000, bytes: 3_400_000_000)),
            "120 of 300 items, 1.2 GB of 3.4 GB",
            "the counts a batch's line and a one-book archive's line share"
        )
        XCTAssertEqual(ImportProgressWording.extracted(ArchiveExtractionProgress(entriesDone: 2, entries: 3, bytesDone: 0, bytes: 0)), "2 of 3 items")
        XCTAssertEqual(ImportProgressWording.size(999), ArchiveFigures.size(999), "sizes read as the archive messages write them")
        XCTAssertEqual(ImportProgressWording.size(1_200_000_000), ArchiveFigures.size(1_200_000_000))
    }

    // MARK: - What VoiceOver Reads

    /// VoiceOver reads the title, then each line shown as a sentence: a line
    /// that ends in a period or an ellipsis keeps it, and an empty line is
    /// left out; with no line, the title alone.
    func testSpokenStatusReadsTheTitleThenEachLine() {
        XCTAssertEqual(
            ImportProgressWording.spokenStatus([
                "2 of 100 books processed",
                "Book 3 of 100: “Moby Dick.epub”, reading its text"
            ]),
            "Importing Books: 2 of 100 books processed. Book 3 of 100: “Moby Dick.epub”, reading its text."
        )
        XCTAssertEqual(
            ImportProgressWording.spokenStatus(["Extracting “Library Export.zip”: 37 of 120 items..."]),
            "Importing Books: Extracting “Library Export.zip”: 37 of 120 items..."
        )
        // A translated line or title can end with a different stop. Never read a second one.
        XCTAssertEqual(
            ImportProgressWording.spokenStatus(["Ready!", "Retry?", "Reading…", "完了。", "何？", "好！"]),
            "Importing Books: Ready! Retry? Reading… 完了。 何？ 好！"
        )
        XCTAssertEqual(ImportProgressWording.spokenStatus(["", ""]), "Importing Books")
        XCTAssertEqual(ImportProgressWording.spokenStatus([]), "Importing Books")
    }

    // MARK: - What VoiceOver Hears Unasked

    /// A quarter is announced with the archive's name, the books processed,
    /// and the time left when there is an estimate. A batch's end says what
    /// came of it, with only the counts that are not 0, or, when it brought
    /// no new book and lost none, what it found; one book's end, and a
    /// failure, name it.
    func testAnnouncementsSayWhatCameOfTheImport() {
        XCTAssertEqual(
            ImportProgressWording.quarter(of: "Library Export.zip", done: 25, total: 100, secondsLeft: 250),
            "Importing “Library Export.zip”: 25 of 100 books processed, about 4 minutes left."
        )
        XCTAssertEqual(
            ImportProgressWording.quarter(of: "Library Export.zip", done: 50, total: 100, secondsLeft: 30),
            "Importing “Library Export.zip”: 50 of 100 books processed, less than a minute left."
        )
        XCTAssertEqual(
            ImportProgressWording.quarter(of: "Library Export.zip", done: 1, total: 3, secondsLeft: nil),
            "Importing “Library Export.zip”: 1 of 3 books processed."
        )
        XCTAssertEqual(
            ImportProgressWording.finished(batch: "Library Export.zip", imported: 97, skippedDuplicates: 2, failed: 1),
            "Finished importing “Library Export.zip”: 97 books imported, 2 skipped as duplicates, 1 failed."
        )
        XCTAssertEqual(
            ImportProgressWording.finished(batch: "Shelf.zip", imported: 1, skippedDuplicates: 1, failed: 0),
            "Finished importing “Shelf.zip”: 1 book imported, 1 skipped as a duplicate."
        )
        XCTAssertEqual(
            ImportProgressWording.finished(batch: "Shelf.zip", imported: 0, skippedDuplicates: 2, failed: 1),
            "Finished importing “Shelf.zip”: 0 books imported, 2 skipped as duplicates, 1 failed."
        )
        // A batch that brought no new book and lost none says what it found.
        XCTAssertEqual(
            ImportProgressWording.finished(batch: "Shelf.zip", imported: 0, skippedDuplicates: 3, failed: 0),
            ImportProgressWording.noNewBooks(in: "Shelf.zip", alreadyInLibrary: 3)
        )
        XCTAssertEqual(
            ImportProgressWording.finished(batch: "Empty.zip", imported: 0, skippedDuplicates: 0, failed: 0),
            ImportProgressWording.noNewBooks(in: "Empty.zip", alreadyInLibrary: 0)
        )
        XCTAssertEqual(ImportProgressWording.finished(book: "Moby Dick.epub"), "Finished importing “Moby Dick.epub”.")
        XCTAssertEqual(ImportProgressWording.failed("Moby Dick.epub"), "Could not import “Moby Dick.epub”.")
    }

    /// A batch that found no new book says what it found: every book was
    /// already in the library, counted, both of them, or its one book, or
    /// the archive held no book TextMouth reads (FR10).
    func testABatchWithNoNewBookSaysWhatItFound() {
        XCTAssertEqual(
            ImportProgressWording.noNewBooks(in: "Library Export.zip", alreadyInLibrary: 24),
            "No new books in “Library Export.zip”: all 24 were already in your library."
        )
        XCTAssertEqual(
            ImportProgressWording.noNewBooks(in: "Library Export.zip", alreadyInLibrary: 3),
            "No new books in “Library Export.zip”: all 3 were already in your library."
        )
        XCTAssertEqual(
            ImportProgressWording.noNewBooks(in: "Pair.zip", alreadyInLibrary: 2),
            "No new books in “Pair.zip”: both were already in your library."
        )
        XCTAssertEqual(
            ImportProgressWording.noNewBooks(in: "Shelf.zip", alreadyInLibrary: 1),
            "No new books in “Shelf.zip”: its one book was already in your library."
        )
        XCTAssertEqual(
            ImportProgressWording.noNewBooks(in: "Empty.zip", alreadyInLibrary: 0),
            "No books were found in “Empty.zip”."
        )
    }

    /// An archive holding no book TextMouth reads says what it holds
    /// instead, by kind, most files first and alphabetically among kinds
    /// with as many: up to three kinds named, the rest counted together, a
    /// file without an extension said so, and one count in the singular.
    func testAnArchiveWithoutABookSaysWhatItHolds() {
        func found(_ counts: [String: Int]) -> String {
            ImportProgressWording.noBooksFound(in: "Radio.zip", holding: NonBookFiles(countsByExtension: counts))
        }
        XCTAssertEqual(found([:]), "No books were found in “Radio.zip”. It holds no files.")
        XCTAssertEqual(
            found(["ogg": 176]),
            "No books were found in “Radio.zip”. It holds 176 .ogg files, which TextMouth does not import."
        )
        XCTAssertEqual(
            found(["exe": 1]),
            "No books were found in “Radio.zip”. It holds 1 .exe file, which TextMouth does not import."
        )
        XCTAssertEqual(
            found(["jpg": 10, "": 1, "png": 3]),
            "No books were found in “Radio.zip”. It holds 10 .jpg files, 3 .png files, "
                + "and 1 file without an extension, which TextMouth does not import."
        )
        // Files without an extension sort first among kinds with as many.
        XCTAssertEqual(
            found(["jpg": 10, "png": 3, "gif": 2, "bmp": 2, "": 2, "heic": 1]),
            "No books were found in “Radio.zip”. It holds 10 .jpg files, 3 .png files, "
                + "2 files without an extension, and 5 other files, which TextMouth does not import."
        )
        XCTAssertEqual(
            found(["jpg": 2, "png": 2, "gif": 2, "tif": 1]),
            "No books were found in “Radio.zip”. It holds 2 .gif files, 2 .jpg files, 2 .png files, "
                + "and 1 other file, which TextMouth does not import."
        )
    }

    /// The alert of a batch that brought no new book says its books were
    /// already in the library when it found any, and otherwise what the
    /// archive held, under a title that is not "Error".
    func testTheAlertOfABatchThatImportedNothingSaysWhy() {
        let holding = NonBookFiles(countsByExtension: ["ogg": 2])
        XCTAssertEqual(
            ImportProgressWording.nothingImported(
                from: "Shelf.zip",
                result: ZipImportResult(books: [], failures: [], skippedDuplicates: 2, nonBookFiles: holding)
            ),
            "No new books in “Shelf.zip”: both were already in your library."
        )
        XCTAssertEqual(
            ImportProgressWording.nothingImported(
                from: "Radio.zip",
                result: ZipImportResult(books: [], failures: [], nonBookFiles: holding)
            ),
            "No books were found in “Radio.zip”. It holds 2 .ogg files, which TextMouth does not import."
        )
        XCTAssertEqual(ImportProgressWording.nothingImportedTitle, "Nothing Imported")
    }

    // MARK: - What Books Imported Together Have to Tell (B166)

    /// The words about `file`, whose sound the decoder refused in part.
    private func silence(_ file: String) -> String {
        "Part of “\(file)” could not be decoded and is kept as silence."
    }

    /// What the import of the file `name` had to tell.
    private func notice(_ name: String, title: String = "Harbour Talk", _ text: String) -> ImportedBookNotice {
        ImportedBookNotice(bookID: UUID(), name: name, title: title, text: text)
    }

    /// Books of which the same is true share one line, which stays short
    /// however many they are: the first is told of as if it had been
    /// imported alone, then a few others are named and the rest counted.
    func testTheSameIsSaidOnceForAllBooksItIsTrueOf() {
        let ten = (1...10).map { notice("\($0).wma", silence("\($0).wma")) }
        let expected = [
            1: silence("1.wma"),
            2: silence("1.wma") + " The same applies to “2.wma”.",
            4: silence("1.wma") + " The same applies to “2.wma”, “3.wma”, and “4.wma”.",
            10: silence("1.wma") + " The same applies to “2.wma”, “3.wma”, “4.wma”, “5.wma”, “6.wma”, and 4 more.",
        ]
        for (count, line) in expected {
            XCTAssertEqual(ImportedBookNotice.lines(for: Array(ten.prefix(count))), [line])
        }
        XCTAssertEqual(ImportedBookNotice.lines(for: []), [])
    }

    /// Each thing said has a line of its own, in the order of its first
    /// book, whether it calls that book by its file, by the transcript named
    /// as its file is, or by its title. Words that name no book are labelled
    /// with the file.
    func testEachThingSaidHasALineThatNamesItsBook() {
        let unattached = { TranscriptionWording.transcriptNotAttached(fileName: $0, reason: "It is empty.") }
        let folderKept = "The original file was kept: it is a folder, and an import never deletes a folder."
        let lines = ImportedBookNotice.lines(for: [
            notice("Pilots.mp3", unattached("Pilots.vtt")),
            notice("Notes.rtfd", folderKept),
            notice("Reel.wma", silence("Reel.wma")),
            notice("Ropes.tmb", title: "Rope Splicing", "The text of Rope Splicing was read again."),
            notice("01 Tides.mp3", title: "Tides", unattached("01 Tides.vtt")),
            notice("Plans.rtfd", folderKept),
        ])
        XCTAssertEqual(lines, [
            "“Pilots.vtt” beside the audio wasn't attached: It is empty. The same applies to “01 Tides.mp3”.",
            "Notes.rtfd: \(folderKept) The same applies to “Plans.rtfd”.",
            silence("Reel.wma"),
            "The text of Rope Splicing was read again.",
        ])
    }

    /// A book whose name is only part of another, as "1" is of “01.wma”, is
    /// not named by it: its words are labelled with its file, and are not
    /// taken for those of a book with another such track. A name followed by
    /// a letter without a space, as in Japanese, is one all the same.
    func testANameWithinALongerOneIsNotTheBooks() {
        XCTAssertEqual(
            ImportedBookNotice.lines(for: [
                notice("1.zip", title: "1", silence("01.wma")), notice("3.zip", title: "3", silence("03.wma")),
                notice("Art.zip", title: "Art", "TextMouth left out “Artist.spx”, which holds no sound it can read."),
            ]),
            [
                "1.zip: " + silence("01.wma"), "3.zip: " + silence("03.wma"),
                "Art.zip: TextMouth left out “Artist.spx”, which holds no sound it can read.",
            ]
        )
        let japanese = "方丈記のテキストを、元のファイルから再び読み込みました。"
        XCTAssertEqual(ImportedBookNotice.lines(for: [notice("方丈記.tmb", title: "方丈記", japanese)]), [japanese])
    }

    /// An alert is heard in one go, so past ten things said the books left
    /// are only counted, each book of those that share a line among them.
    func testALongListEndsWithTheCountOfTheBooksLeft() {
        // The last three say the same.
        let notices = (1...14).map { number in
            notice("\(number).mp3", "“\(number).vtt” runs \(100 + min(number, 12)) seconds past the audio.")
        }
        let told = notices.prefix(10).map(\.text)
        XCTAssertEqual(ImportedBookNotice.lines(for: Array(notices.prefix(10))), told)
        XCTAssertEqual(
            ImportedBookNotice.lines(for: Array(notices.prefix(11))),
            told + ["There is a message about 1 more book. The debug log names it."]
        )
        XCTAssertEqual(
            ImportedBookNotice.lines(for: notices), told + ["There are messages about 4 more books. The debug log names them."]
        )
    }

    /// Failure reasons, partial books, warnings and companion files share
    /// one allowance. Counting the others changes neither the full result
    /// nor the decision to keep the original.
    func testABatchNamesFiveAcrossSectionsAndCountsEveryOtherFile() throws {
        let failures = (1...8).map { ZipImportFailure(fileName: "Book\($0).epub", message: "Unreadable.") }
        let many = ZipImportResult(books: [], failures: failures)
        let lines = try XCTUnwrap(many.failureSummary)
        XCTAssertTrue(lines.hasPrefix("Imported 0 books, but 8 files failed:"), lines)
        XCTAssertTrue(lines.hasSuffix("Book5.epub: Unreadable.\n3 more"), lines)
        for (index, failure) in failures.enumerated() {
            XCTAssertEqual(lines.contains(failure.fileName), index < 5, lines)
        }
        XCTAssertEqual(many.failedCount, 8)
        XCTAssertEqual(many.failures, failures)
        XCTAssertTrue(many.keepsOriginal)
        let mixed = ZipImportResult(
            books: [], failures: Array(failures.prefix(3)) + [.companion("Cover.png")],
            notices: [notice("Waiting.mp3", "Incomplete.")],
            incompleteBooks: Array(failures.dropFirst(3).prefix(3))
        )
        let summary = try XCTUnwrap(mixed.failureSummary)
        XCTAssertTrue(summary.contains("Book5.epub: Unreadable."), summary)
        for hidden in ["Book6.epub", "Cover.png", "Waiting.mp3"] {
            XCTAssertFalse(summary.contains(hidden), summary)
        }
        XCTAssertTrue(summary.contains("\n3 more\n"), summary)
        XCTAssertTrue(summary.hasSuffix(ZipImportResult.originalKeptSentence))
        // Three failures leave two names to the files that stayed in the archive, whose sentence counts its others itself.
        // What to do about them, and about the captions among them, comes right after it.
        let left = ["Cover.png", "One.srt", "Two.srt", "Notes.cue"]
        let named = ZipImportResult(books: [], failures: Array(failures.prefix(3)) + left.map { ZipImportFailure.companion($0) })
        XCTAssertEqual(
            try XCTUnwrap(named.failureSummary).components(separatedBy: "Book3.epub: Unreadable.\n").last,
            [ArchiveLeftoversWording.notImported(left, atMost: 2), TranscriptionWording.howToAttach(), ZipImportResult.originalKeptSentence]
                .joined(separator: "\n")
        )
        XCTAssertTrue(ArchiveLeftoversWording.notImported(left, atMost: 2).contains("“Cover.png”, “One.srt”, and 2 more."))
        let five = ZipImportResult(books: [], failures: Array(failures.prefix(5)))
        XCTAssertTrue(try XCTUnwrap(five.failureSummary).hasSuffix("Book5.epub: Unreadable."))
    }

    /// The alert about an archive tells of its books after how many came in
    /// and what failed, and says that the archive was kept when it holds the
    /// only copy of some sound (B165). A notice alone doesn't keep it.
    func testAnArchivesAlertTellsWhatItsBooksImportsHadToSay() {
        let books = (1...3).map { Book(title: "\($0)", format: .audio, filePath: "/nonexistent/\($0)", md5Hash: "\($0)") }
        let notices = [notice("1.wma", silence("1.wma")), notice("3.wma", silence("3.wma"))]
        let told = "\n" + silence("1.wma") + " The same applies to “3.wma”."
        var result = ZipImportResult(books: books, failures: [], notices: notices)
        XCTAssertEqual(result.failureSummary, "Imported 3 books." + told)
        XCTAssertEqual(ImportProgressWording.zipAlertTitle(for: result, addedBooks: 3), "Books Imported")
        XCTAssertFalse(result.keepsOriginal)
        XCTAssertFalse(result.foundNoNewBook)

        result.lacksSound = true
        XCTAssertEqual(result.failureSummary, "Imported 3 books." + told + "\nThe original file was kept.")
        XCTAssertTrue(result.keepsOriginal)

        let failures = [ZipImportFailure(fileName: "Plans.epub", message: "unreadable")]
        XCTAssertEqual(
            ZipImportResult(books: books, failures: failures, notices: notices).failureSummary,
            "Imported 3 books, but 1 file failed:\nPlans.epub: unreadable" + told
        )
        XCTAssertNil(ZipImportResult(books: books, failures: []).failureSummary)
    }
}
