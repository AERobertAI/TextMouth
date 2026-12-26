import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// `SentenceWording.joined`: the one joiner of whole sentences (FR34), whose
/// separator is a localized pattern so Japanese and Chinese can join with no
/// space. English joins with one space, as the sentences were joined before.
final class SentenceWordingTests: XCTestCase {
    /// No sentences make no text, and one sentence is itself, with no
    /// stray separator before or after it.
    func testNothingAndOneSentenceAddNoSeparator() {
        XCTAssertEqual(SentenceWording.joined([]), "")
        XCTAssertEqual(SentenceWording.joined(["One."]), "One.")
    }

    /// Two or more sentences are joined by the pattern, one space in English,
    /// in order, folded pairwise.
    func testSentencesAreJoinedByTheLocalizedSeparator() {
        XCTAssertEqual(SentenceWording.joined(["One.", "Two."]), "One. Two.")
        XCTAssertEqual(SentenceWording.joined(["One.", "Two.", "Three.", "Four."]), "One. Two. Three. Four.")
    }

    /// Speak Info's sentences go through the shared joiner: the same words
    /// as before, a space apart, with empty parts left out.
    func testSpeakInfoJoinsItsSentencesWithTheSharedJoiner() {
        XCTAssertEqual(LibraryInfoWording.sentences(["A book", "", "by Someone."]), "A book. by Someone.")
        XCTAssertEqual(LibraryInfoWording.sentences([]), "")
        XCTAssertEqual(LibraryInfoWording.sentences(["Done!", "Why?", "Because…"]), "Done! Why? Because…")
    }

    /// Titles and headings can use a different script from the interface. Never add a second stop after a question
    /// mark, a quoted sentence or a danda, either in Speak Info or in a run of announcements on the phone.
    @MainActor
    func testABooksOwnSentenceMarksSurviveInAnEnglishInterface() {
        let parts = ["متى؟", "「はい。」", "वह लौटा।", "“When?”", "Next"]
        let spoken = "متى؟ 「はい。」 वह लौटा। “When?” Next."
        XCTAssertEqual(LibraryInfoWording.sentences(parts), spoken)
        XCTAssertEqual(PhoneAnnouncer.joined(parts), spoken)
        XCTAssertEqual(PhoneReaderWording.audiobookHasNoText(heading: "「はい。」"), "This audiobook has no text. 「はい。」")
    }

    /// French can put a space inside the closing quote. A closing quote in German can open one in English.
    /// Only the title without a sentence mark needs a full stop after the quote.
    @MainActor
    func testQuotedTitlesEndAtTheirOwnStopInFrenchAndGerman() {
        let parts = ["„Was?“", "« Quand ? »", "»Nein.«", "« Titre »"]
        let spoken = "„Was?“ « Quand ? » »Nein.« « Titre »."
        XCTAssertEqual(LibraryInfoWording.sentences(parts), spoken)
        XCTAssertEqual(PhoneAnnouncer.joined(parts), spoken)
    }

    /// An unpunctuated series and a question need just one Chinese full stop between them and no intervening space.
    @MainActor
    func testSpeakInfoAndThePhoneJoinWithTheInterfaceLanguagesOwnStops() {
        InterfaceLanguage.withScope(language: "zh-Hans", region: "CN") {
            let parts = ["第一卷", "几点了？"]
            XCTAssertEqual(LibraryInfoWording.sentences(parts), "第一卷。几点了？")
            XCTAssertEqual(PhoneAnnouncer.joined(parts), "第一卷。几点了？")
        }
    }
}
