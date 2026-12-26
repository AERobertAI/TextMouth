import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

final class WhereAmIPolicyTests: XCTestCase {
    /// A position inside the fifth of twenty headings, as the headings panel
    /// would number it.
    private var fifthOfTwentyHeadings: HeadingPosition {
        let headings = (0..<20).map { Heading(level: 2, text: "Part \($0 + 1)", characterOffset: $0 * 100) }
        return HeadingPosition(in: headings, chapterIndex: 0, characterOffset: 450)
    }

    /// Brief announcement for the shared fixture position, quoting
    /// `heardSentence` as a transcribed audiobook's.
    private func briefSummary(locationTitle: String? = "The Battle", heardSentence: String? = nil) -> String {
        ReaderViewModel.briefWhereAmISummary(
            bookTitle: "My Book",
            locationTitle: locationTitle,
            headingPosition: fifthOfTwentyHeadings,
            percentComplete: 25,
            timeRemaining: 10_800,
            heardSentence: heardSentence
        )
    }

    /// Full announcement for the shared fixture position, quoting
    /// `heardSentence` as a transcribed audiobook's.
    private func fullSummary(timeRemainingInHeading: TimeInterval? = 900, heardSentence: String? = nil) -> String {
        ReaderViewModel.fullWhereAmISummary(
            bookTitle: "My Book",
            locationTitle: "The Battle",
            headingPosition: fifthOfTwentyHeadings,
            percentComplete: 25,
            timeRemaining: 10_800,
            timeRemainingInHeading: timeRemainingInHeading,
            totalTime: 14_400,
            heardSentence: heardSentence
        )
    }

    func testBriefSummaryIsShorterThanFullSummary() {
        XCTAssertLessThan(briefSummary().count, fullSummary().count)
    }

    func testBriefSummaryNamesTheHeadingThenItsNumber() {
        XCTAssertEqual(
            briefSummary(),
            "My Book. The Battle. Heading 5 of 20. 25 percent. 3 hours remaining."
        )
    }

    /// The full summary names the heading once (never both a content unit
    /// title and a separate "current heading"), then adds time detail.
    func testFullSummaryNamesTheHeadingOnceThenAddsTimeDetail() {
        let summary = fullSummary()

        XCTAssertEqual(
            summary,
            "My Book. The Battle. Heading 5 of 20. 25 percent through the book. "
                + "3 hours remaining. 15 minutes remaining in this heading. Total book time: 4 hours."
        )
        XCTAssertEqual(summary.components(separatedBy: "The Battle").count - 1, 1)
    }

    /// Both announcements say the percent in the interface's language, by its
    /// plural rules and in the region's digits (B94): it was English in every
    /// language.
    func testThePercentIsSaidInTheInterfaceLanguage() {
        let cases: [(language: String, region: String, brief: String, full: String)] = [
            ("de", "DE", "25 Prozent", "25 Prozent im Buch"),
            ("ru", "RU", "25 процентов", "25 процентов книги"),
            ("tr", "TR", "yüzde 25", "Kitapta yüzde 25 ilerleme"),
            ("ar", "EG", "٢٥ بالمئة", "٢٥ بالمئة من الكتاب"),
        ]
        for expected in cases {
            let name = "\(expected.language)_\(expected.region)"
            InterfaceLanguage.withScope(language: expected.language, region: expected.region) {
                // Foundation puts invisible isolates round the pieces of an Arabic sentence.
                let brief = InterfaceLanguagePickerWording.withoutIsolates(briefSummary())
                XCTAssertTrue(brief.contains(expected.brief), "\(name): \(brief)")
                let full = InterfaceLanguagePickerWording.withoutIsolates(fullSummary())
                XCTAssertTrue(full.contains(expected.full), "\(name): \(full)")
                XCTAssertFalse((brief + full).contains("percent"), "\(name): \(brief) \(full)")
            }
        }
        // Russian counts one place in the twenty-first percent and two in the second by their own forms.
        InterfaceLanguage.withScope(language: "ru", region: "RU") {
            XCTAssertEqual([1, 2, 21, 25].map(ReaderTimeWording.wholePercent), ["1 процент", "2 процента", "21 процент", "25 процентов"])
        }
        // A number no whole one holds is no reason to stop an announcement.
        XCTAssertEqual(ReaderTimeWording.wholePercent(.nan), "0 percent")
    }

    /// A transcribed audiobook's sentence being heard is quoted after the
    /// times, as it is, with its own punctuation, in both announcements.
    func testSummariesQuoteTheSentenceHeardAfterTheTimes() {
        let heard = "The salt road bends east."

        XCTAssertEqual(
            briefSummary(heardSentence: heard),
            "My Book. The Battle. Heading 5 of 20. 25 percent. 3 hours remaining. The salt road bends east."
        )
        XCTAssertEqual(
            fullSummary(heardSentence: heard),
            "My Book. The Battle. Heading 5 of 20. 25 percent through the book. "
                + "3 hours remaining. 15 minutes remaining in this heading. Total book time: 4 hours. "
                + "The salt road bends east."
        )
    }

    /// Without a sentence to quote, or with an empty one, the
    /// announcements end with their times, as before.
    func testSummariesWithoutASentenceEndWithTheTimes() {
        XCTAssertEqual(briefSummary(heardSentence: ""), briefSummary())
        XCTAssertTrue(briefSummary().hasSuffix("3 hours remaining."))
        XCTAssertTrue(fullSummary().hasSuffix("Total book time: 4 hours."))
    }

    /// A quoted sentence is read as one line, its words one space apart, as
    /// a sentence wrapped across lines is read, and a run-on sentence stops
    /// at the word limit with an ellipsis. A sentence of no words is not
    /// quoted.
    func testAQuotedSentenceIsOneLineAndStopsAtTheWordLimit() {
        XCTAssertEqual(
            ReaderViewModel.whereAmIQuote(of: "  Tide tables\nhang  in the\toffice. "),
            "Tide tables hang in the office."
        )
        XCTAssertNil(ReaderViewModel.whereAmIQuote(of: " \n "))

        let limit = ReaderViewModel.whereAmIQuoteWordLimit
        let atLimit = (1...limit).map { "w\($0)" }.joined(separator: " ")
        XCTAssertEqual(ReaderViewModel.whereAmIQuote(of: atLimit), atLimit)
        let runOn = (1...(limit + 5)).map { "w\($0)" }.joined(separator: " ")
        XCTAssertEqual(ReaderViewModel.whereAmIQuote(of: runOn), atLimit + "…")
    }

    /// With no spaces between its words, a run-on sentence of Chinese,
    /// Japanese, or Thai still stops at about the word limit (B164).
    func testAQuotedSentenceWithoutSpacesStopsAtTheWordLimit() throws {
        for sample in ["老周推船下水，", "彼は駅へ行って、", "ฉันรักประเทศไทย"] {
            let sentence = String(repeating: sample, count: 100)
            let quote = try XCTUnwrap(ReaderViewModel.whereAmIQuote(of: sentence))
            XCTAssertTrue(quote.hasSuffix("…"), sample)
            XCTAssertTrue(sentence.hasPrefix(quote.dropLast()), sample)
            XCTAssertLessThan(quote.count, 250, sample)
        }
    }

    func testFullSummaryOmitsHeadingTimeWhenItCannotBeMeasured() {
        XCTAssertFalse(fullSummary(timeRemainingInHeading: nil).contains("remaining in this heading"))
    }

    func testSummariesNeverMentionChapters() {
        XCTAssertFalse(briefSummary().localizedCaseInsensitiveContains("chapter"))
        XCTAssertFalse(fullSummary().localizedCaseInsensitiveContains("chapter"))
    }

    /// Before the first heading there is no heading to name; the label says
    /// where the listener is instead.
    func testSummaryBeforeTheFirstHeadingSaysSo() {
        let headings = [Heading(level: 1, text: "Opening", characterOffset: 100)]
        let summary = ReaderViewModel.briefWhereAmISummary(
            bookTitle: "My Book",
            locationTitle: nil,
            headingPosition: HeadingPosition(in: headings, chapterIndex: 0, characterOffset: 20),
            percentComplete: 1,
            timeRemaining: 60
        )

        XCTAssertEqual(summary, "My Book. Before heading 1 of 1. 1 percent. 1 minute remaining.")
    }

    /// A book without headings has no heading number to speak, and no empty
    /// field turns into an audible pause.
    func testSummaryForABookWithoutHeadingsOmitsHeadingFields() {
        let summary = ReaderViewModel.briefWhereAmISummary(
            bookTitle: "My Book",
            locationTitle: nil,
            headingPosition: HeadingPosition(in: [], chapterIndex: 0, characterOffset: 20),
            percentComplete: 50,
            timeRemaining: 120
        )

        XCTAssertEqual(summary, "My Book. 50 percent. 2 minutes remaining.")
    }

    func testBriefSummaryIncludesPercentageButNotHeadingTimeDetail() {
        let summary = briefSummary()

        XCTAssertTrue(summary.contains("25 percent"))
        XCTAssertTrue(summary.contains("Heading 5 of 20"))
        XCTAssertFalse(summary.contains("remaining in this heading"))
        XCTAssertFalse(summary.contains("Total book time"))
    }

    func testFullSummaryIncludesHeadingAndTotalTime() {
        let summary = fullSummary()

        XCTAssertTrue(summary.contains("The Battle"))
        XCTAssertTrue(summary.contains("Heading 5 of 20"))
        XCTAssertTrue(summary.contains("Total book time"))
    }

    // How an announcement ends for the book, once pinned here through a
    // decision table the reader had stopped consulting, is pinned through
    // real readers: Play/Pause during it leaves the book paused
    // (FullSummaryReaderTests.testPlayPauseDuringAnAnnouncementSettlesThePause);
    // a skip, a jump, or W pressed again resumes a book it paused
    // (MediaCommandPlaybackTests' jump tests,
    // WhereAmIAnnouncementEndTests.testAnAnnouncementStoppedByAPressIsHandledOnce);
    // a Play during it waits for it
    // (MediaCommandPlaybackTests.testAPlayFromTheAirPodsDuringWhereAmILetsTheAnnouncementFinish);
    // its own end resumes a book it paused
    // (WhereAmIAnnouncementEndTests.testAFinishEndsOnlyTheAnnouncementSpeaking)
    // and leaves one paused or stopped before it as it was
    // (MediaCommandPlaybackTests.testWhereAmIOverABookThatWasNotPlayingLeavesItAsItWas).
}
