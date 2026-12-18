import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// A time typed or pasted into one field is read as people write it
/// (`TimeEntry`): the audio editor's Go to Time and its length of silence
/// read it, and the reader's Go to Time reads it too (P08). Pure: no window,
/// no audio.
final class TimeEntryTests: XCTestCase {

    /// Times are read as people type them: seconds alone, minutes and
    /// seconds, or hours, minutes, and seconds, spaces ignored.
    func testTimesAreReadAsPeopleTypeThem() {
        XCTAssertEqual(TimeEntry.reading("75.5"), .seconds(75.5))
        XCTAssertEqual(TimeEntry.reading("12:04.3"), .seconds(724.3))
        XCTAssertEqual(TimeEntry.reading(" 1 : 02 : 03 "), .seconds(3_723))
        XCTAssertEqual(TimeEntry.reading("0:05"), .seconds(5))
        XCTAssertEqual(TimeEntry.reading("1:60"), .problem("Seconds must be less than 60."))
        XCTAssertEqual(TimeEntry.reading("1:60:00"), .problem("Minutes must be less than 60."))
        for text in ["", "  ", "-5", "1e3", ":5", "12:", "1.5:00", "a:b", "1:2:3:4", "."] {
            XCTAssertEqual(TimeEntry.reading(text), .problem(TimeEntry.howToType), text)
        }
    }

    /// Both Go To fields take the decimal mark of the person's language and region, or a point. Even where a comma
    /// groups thousands, a typed 1,5 must never move the reader to 15.
    func testLocalizedDecimals() {
        for (language, region, mark) in [("fr", "FR", ","), ("de", "DE", ","), ("pt-BR", "BR", ","), ("ar", "EG", "٫")] {
            InterfaceLanguage.withScope(language: language, region: region) {
                for separator in [mark, "."] {
                    let fraction = "1\(separator)5"
                    XCTAssertEqual(TimeEntry.reading(fraction), .seconds(1.5), language)
                    XCTAssertEqual(TimeEntry.reading("1:02:0" + fraction), .seconds(3_721.5), language)
                    XCTAssertEqual(JumpInputValidator.percent(" " + fraction + " "), .value(1.5), language)
                }

                // Refuse two marks without losing the spelling in the error, and keep the field-specific limits.
                let mixed = "1\(mark)2.5"
                XCTAssertEqual(TimeEntry.reading(mixed), .problem(TimeEntry.howToType), language)
                XCTAssertEqual(TimeEntry.reading("1\(mark)5:00"), .problem(TimeEntry.howToType), language)
                XCTAssertEqual(TimeEntry.reading("1:60\(mark)5"), .problem(TimeEntry.secondsTooLarge), language)
                XCTAssertEqual(JumpInputValidator.percent(mixed), .error(JumpInputValidator.notANumber(mixed)), language)
                XCTAssertEqual(JumpInputValidator.percent("100\(mark)5"), .error(JumpInputValidator.percentOutOfRange), language)
            }
        }
        // Each script's digits read as the region writes them: Arabic-Indic in Egypt, Persian in Iran.
        InterfaceLanguage.withScope(language: "ar", region: "EG") {
            XCTAssertEqual(TimeEntry.reading("١:٠٢:٠٣٫٥"), .seconds(3_723.5))
            XCTAssertEqual(JumpInputValidator.percent("٢٫٥"), .value(2.5))
        }
        InterfaceLanguage.withScope(language: "fa", region: "IR") {
            XCTAssertEqual(TimeEntry.reading("۱:۰۲:۰۳٫۵"), .seconds(3_723.5))
        }
        InterfaceLanguage.$scopedLanguage.withValue("en") {
            XCTAssertEqual(TimeEntry.reading("1,5"), .problem(TimeEntry.howToType))
            XCTAssertEqual(JumpInputValidator.percent("1,5"), .error(JumpInputValidator.notANumber("1,5")))
        }
    }

    /// The mark is the region's, as on every number the interface writes, not the language's at home. English in
    /// Germany reads back the "12:04,3" the audio editor's clock writes there; Spanish in Mexico, where a comma groups
    /// thousands, refuses "1,500" and "1,5" rather than move to one and a half.
    func testTheRegionNotTheLanguageDecidesTheDecimalMark() {
        InterfaceLanguage.withScope(language: "en", region: "DE") {
            let clock = AudioEditorWording.clock(724.3)
            XCTAssertEqual(clock, "12:04,3")
            XCTAssertEqual(TimeEntry.reading(clock), .seconds(724.3))
            XCTAssertEqual(JumpInputValidator.percent("47,5"), .value(47.5))
        }
        InterfaceLanguage.withScope(language: "es", region: "MX") {
            for typed in ["1,500", "1,5"] {
                XCTAssertEqual(TimeEntry.reading(typed), .problem(TimeEntry.howToType), typed)
                XCTAssertEqual(JumpInputValidator.percent(typed), .error(JumpInputValidator.notANumber(typed)), typed)
            }
            XCTAssertEqual(TimeEntry.reading("1.5"), .seconds(1.5))
            XCTAssertEqual(JumpInputValidator.percent("47.5"), .value(47.5))
        }
    }

    /// The forms P08's Go to Time promises, as a time is shown, spoken, or
    /// pasted: "1:02:03", "62:03", and "3723" all name an hour, two minutes,
    /// and three seconds, and "12:04.3" keeps its tenth; the status row's
    /// "2:13:05", its minutes alone ("133:05"), its seconds alone ("7985"),
    /// and a time with a tenth ("2:13:05.4") all name the same place.
    func testTheFormsGoToTimePromisesAreRead() throws {
        for text in ["1:02:03", "62:03", "3723", "01:02:03"] {
            XCTAssertEqual(try seconds(text), 3_723, accuracy: 1e-9, text)
        }
        XCTAssertEqual(try seconds("12:04.3"), 724.3, accuracy: 1e-9)
        for text in ["2:13:05", "133:05", "7985"] {
            XCTAssertEqual(try seconds(text), 7_985, accuracy: 1e-9, text)
        }
        XCTAssertEqual(try seconds("2:13:05.4"), 7_985.4, accuracy: 1e-9)
        // Minutes after hours are under 60, as a clock shows them.
        XCTAssertEqual(TimeEntry.reading("0:62:03"), .problem(TimeEntry.minutesTooLarge))
    }

    /// Hours may be any whole number, the first part of a time may be as
    /// large as it likes, and a number of hours too large for an integer is
    /// refused rather than trapping; the caller compares what is read with
    /// the length of what it names a place in.
    func testLargeTimesAreReadWithoutTrapping() throws {
        XCTAssertEqual(try seconds("100:00:00"), 360_000, accuracy: 1e-9)
        XCTAssertEqual(try seconds("90:00"), 5_400, accuracy: 1e-9)
        XCTAssertEqual(TimeEntry.reading("99999999999999999999999:00:00"), .problem(TimeEntry.howToType))
        XCTAssertEqual(try seconds("9999999999:00:00"), 9_999_999_999 * 3_600, accuracy: 1)
    }

    /// Every sentence is a constant, pinned word for word.
    func testTheSentencesAreFixed() {
        XCTAssertEqual(TimeEntry.howToType, "Type a time, such as 12:04.3, 1:02:03, or 75.5.")
        XCTAssertEqual(TimeEntry.secondsTooLarge, "Seconds must be less than 60.")
        XCTAssertEqual(TimeEntry.minutesTooLarge, "Minutes must be less than 60.")
    }

    // MARK: - Helpers

    /// The seconds `text` is read as; throws, failing the assertion that
    /// asked, when it is refused.
    private func seconds(_ text: String) throws -> TimeInterval {
        let reading = TimeEntry.reading(text)
        guard case .seconds(let value) = reading else {
            throw Refused(text: text, reading: reading)
        }
        return value
    }

    /// A time that was refused, named in the failure.
    private struct Refused: Error, CustomStringConvertible {
        let text: String
        let reading: TimeEntry
        var description: String { "\"\(text)\" was refused: \(reading)" }
    }
}
