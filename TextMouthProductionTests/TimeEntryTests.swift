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

    /// A person may choose other marks than their region's (Number format, in the system's settings). The interface goes on
    /// writing the region's, so a field reads both: with "1,234.5" chosen in Germany, the "12:04,3" Go to Time starts with
    /// there, and the person's own "47.5". A whole number with its thousands marked in either way is refused. A test can't
    /// choose a format for the whole process, so a locale with the chosen marks stands for the person's.
    func testAPersonsOwnNumberFormatIsReadBesideTheRegions() {
        for (region, chosen) in [("DE", "en_US"), ("US", "de_DE"), ("DE", "fr_FR"), ("US", "fr_FR"), ("DE", "de_CH")] {
            let person = Locale(identifier: chosen)
            InterfaceLanguage.withScope(language: "en", region: region) {
                let name = "\(chosen)'s marks in \(region)"
                let written = [AudioEditorWording.clock(724.3), 47.5.interfaceFormatted(fractionDigits: 1)]
                XCTAssertEqual(written.map { InterfaceLanguage.decimalInput($0, person: person) }, ["12:04.3", "47.5"], name)
                let own = [person.decimalSeparator ?? "", "."].map { "47\($0)5" }
                XCTAssertEqual(own.map { InterfaceLanguage.decimalInput($0, person: person) }, ["47.5", "47.5"], name)
                let thousands = [12_345.interfaceFormatted(), "12\(person.groupingSeparator ?? "")345"]
                XCTAssertEqual(thousands.map { InterfaceLanguage.decimalInput($0, person: person) }, ["12,345", "12,345"], name)
            }
        }
    }

    /// Where a point marks thousands, a whole number written with one is refused, as "1,500" is in Mexico: "1.500" in
    /// Germany is fifteen hundred, and must never move the reader to one and a half. A point is a decimal's there in every
    /// number that can't be marked so: a time's seconds, and one that starts with 0 or hasn't three digits after its point.
    func testAWholeNumberWithItsThousandsMarkedIsRefused() {
        for (language, region) in [("de", "DE"), ("id", "ID"), ("tr", "TR"), ("pt-BR", "BR"), ("en", "DE")] {
            InterfaceLanguage.withScope(language: language, region: region) {
                let name = "\(language)_\(region)"
                for typed in ["1.500", "12.345", "100.000"] {
                    XCTAssertEqual(TimeEntry.reading(typed), .problem(TimeEntry.howToType), "\(typed) in \(name)")
                    for percent in [typed, "\(typed) %", "%\(typed)"] {
                        XCTAssertEqual(
                            JumpInputValidator.percent(percent), .error(JumpInputValidator.notANumber(percent)), "\(percent) in \(name)"
                        )
                    }
                }
                for (typed, seconds) in [
                    ("1,500", 1.5), ("1.5", 1.5), ("1.50", 1.5), ("0.250", 0.25), ("1500.250", 1_500.25), ("12:04.300", 724.3), ("1:02:03.500", 3_723.5)
                ] {
                    XCTAssertEqual(TimeEntry.reading(typed), .seconds(seconds), "\(typed) in \(name)")
                }
            }
        }
        for (language, region) in [("en", "US"), ("ja", "JP"), ("ar", "AE"), ("de", "CH")] {
            InterfaceLanguage.withScope(language: language, region: region) {
                XCTAssertEqual(TimeEntry.reading("1.500"), .seconds(1.5), "\(language)_\(region)")
                XCTAssertEqual(JumpInputValidator.percent("1.500"), .value(1.5), "\(language)_\(region)")
            }
        }
    }

    /// Both fields read the Arabic decimal mark in every region (B94), also where Arabic writes a point (the Emirates),
    /// since no region groups thousands with it. Two marks, the Arabic comma, and the Arabic thousands mark are refused.
    func testTheArabicDecimalMarkIsReadInEveryRegion() {
        for (language, region) in [("ar", "AE"), ("ar", "US"), ("ar", "EG"), ("en", "US"), ("de", "DE")] {
            InterfaceLanguage.withScope(language: language, region: region) {
                let name = "\(language)_\(region)"
                XCTAssertEqual(TimeEntry.reading("1:02:03٫5"), .seconds(3_723.5), name)
                XCTAssertEqual(TimeEntry.reading("٧٥٫٥"), .seconds(75.5), name)
                XCTAssertEqual(JumpInputValidator.percent("47٫5"), .value(47.5), name)
                XCTAssertEqual(JumpInputValidator.percent("٤٧٫٥٪"), .value(47.5), name)
                for typed in ["1٫5.5", "1٬500", "1،5"] {
                    XCTAssertEqual(TimeEntry.reading(typed), .problem(TimeEntry.howToType), "\(typed) in \(name)")
                    XCTAssertEqual(
                        JumpInputValidator.percent(typed), .error(JumpInputValidator.notANumber(typed)), "\(typed) in \(name)"
                    )
                }
            }
        }
    }

    /// A Chinese or Japanese keyboard with its own input on types a full-width colon, point, digit and percent sign, which
    /// both fields read in every region, alone or beside the plain ones (B153). A field's own limits hold as ever.
    func testFullWidthColonsAndPointsAreRead() {
        for (language, region) in [("ja", "JP"), ("zh-Hans", "CN"), ("zh-Hant", "TW"), ("en", "US"), ("de", "DE")] {
            InterfaceLanguage.withScope(language: language, region: region) {
                let name = "\(language)_\(region)"
                XCTAssertEqual(TimeEntry.reading("１：０２：０３．５"), .seconds(3_723.5), name)
                XCTAssertEqual(TimeEntry.reading("1：02:03"), .seconds(3_723), name)
                XCTAssertEqual(TimeEntry.reading("75．5"), .seconds(75.5), name)
                XCTAssertEqual(JumpInputValidator.percent("４７．５％"), .value(47.5), name)
                XCTAssertEqual(TimeEntry.reading("1：60"), .problem(TimeEntry.secondsTooLarge), name)
                for typed in ["1：：3", "：5", "12：", "1．5.5", "1：2：3：4", "1，500"] {
                    XCTAssertEqual(TimeEntry.reading(typed), .problem(TimeEntry.howToType), "\(typed) in \(name)")
                }
                for typed in ["4：5", "1．5.5"] {
                    XCTAssertEqual(
                        JumpInputValidator.percent(typed), .error(JumpInputValidator.notANumber(typed)), "\(typed) in \(name)"
                    )
                }
            }
        }
    }

    /// Go to Time starts with the audio editor's clock, and a percent can be copied from the status row, so both read back
    /// as they are written, in every language TextMouth has and in regions that write numbers in other ways (B94).
    func testWhatTheInterfaceWritesReadsBackInEveryLanguage() {
        for language in PluralRules.categories.keys.sorted() {
            for region in ["US", "AE", "CH", "DE", "EG", "ID", "IN", "IR", "TR"] {
                InterfaceLanguage.withScope(language: language, region: region) {
                    for time in [0, 4.3, 90, 724.3, 3_723.5, 3_600_000] {
                        let clock = AudioEditorWording.clock(time)
                        XCTAssertEqual(TimeEntry.reading(clock), .seconds(time), "\(clock) in \(language)_\(region)")
                    }
                    let percent = ReaderTimeWording.shownPercent(47.04, fractionDigits: 1)
                    XCTAssertEqual(JumpInputValidator.percent(percent), .value(47), "\(percent) in \(language)_\(region)")
                }
            }
        }
    }

    /// A number copied out of a sentence written from right to left brings the invisible marks round it, which both fields
    /// ignore (B94): the isolates Foundation puts round a number there, and the marks Arabic writes beside a percent sign.
    func testTheInvisibleMarksRoundACopiedNumberAreIgnored() {
        for (before, after) in [("\u{2068}", "\u{2069}"), ("\u{2067}", "\u{2069}"), ("\u{200F}", "\u{200F}"), ("", "\u{061C}"), ("\u{200E}", "")] {
            let marks = "\(before.debugDescription) and \(after.debugDescription)"
            XCTAssertEqual(TimeEntry.reading("\(before)2:13:05\(after)"), .seconds(7_985), marks)
            XCTAssertEqual(JumpInputValidator.percent("\(before)47.5%\(after)"), .value(47.5), marks)
        }
    }

    /// The audio editor's clock has a colon between its parts in every language. The system's own has points in
    /// Indonesian, where its "1.30" for a minute and a half read back as 1.3 seconds.
    func testTheClockHasColonsAndTheRegionsDigits() {
        for (language, region, short, long) in [
            ("en", "US", "1:30", "1:02:03.5"),
            ("id", "ID", "1:30", "1:02:03,5"),
            ("fr", "FR", "1:30", "1:02:03,5"),
            ("ar", "EG", "١:٣٠", "١:٠٢:٠٣٫٥")
        ] {
            InterfaceLanguage.withScope(language: language, region: region) {
                XCTAssertEqual(AudioEditorWording.clock(90), short, "\(language)_\(region)")
                XCTAssertEqual(AudioEditorWording.clock(3_723.5), long, "\(language)_\(region)")
            }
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
