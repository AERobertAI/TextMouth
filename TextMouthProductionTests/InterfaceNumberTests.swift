import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Every decimal and percent the interface shows or speaks is written as its language and region write one (B94, R15): the
/// decimal mark, the digits, and the side the percent sign stands on. English in the United States reads as it always has.
/// Pure: no window, no audio.
final class InterfaceNumberTests: XCTestCase {

    // MARK: - The Shared Formatter

    /// How a region writes the numbers these tests ask for.
    private struct Form {
        let language: String
        let region: String
        /// 47.5 with one decimal place.
        let decimal: String
        /// 1.25 within one or two decimal places.
        let hundredths: String
        /// 47 as a percent with one decimal place, as `plain(_:)` leaves it.
        let percent: String

        init(_ language: String, _ region: String, _ decimal: String, _ hundredths: String, _ percent: String) {
            self.language = language
            self.region = region
            self.decimal = decimal
            self.hundredths = hundredths
            self.percent = percent
        }

        /// The language and region, for a failure's message.
        var name: String { "\(language)_\(region)" }
    }

    /// A point, a comma, and the Arabic mark; Latin, Arabic-Indic, and Persian digits; and the percent sign after the
    /// number, after a space, and before it. The region decides the mark, not the language: English in Germany, Spanish in
    /// Mexico, Arabic in the Emirates.
    private static let forms = [
        Form("en", "US", "47.5", "1.25", "47.0%"),
        Form("en", "DE", "47,5", "1,25", "47,0 %"),
        Form("de", "DE", "47,5", "1,25", "47,0 %"),
        Form("fr", "FR", "47,5", "1,25", "47,0 %"),
        Form("es", "MX", "47.5", "1.25", "47.0%"),
        Form("tr", "TR", "47,5", "1,25", "%47,0"),
        Form("ja", "JP", "47.5", "1.25", "47.0%"),
        Form("ar", "EG", "٤٧٫٥", "١٫٢٥", "٤٧٫٠٪"),
        Form("ar", "AE", "47.5", "1.25", "47.0%"),
        Form("fa", "IR", "۴۷٫۵", "۱٫۲۵", "۴۷٫۰٪")
    ]

    /// `text` with the no-break spaces around a percent sign made plain, since their width differs between systems, and
    /// without the marks that only set the direction of Arabic's percents.
    private func plain(_ text: String) -> String {
        String(text.compactMap { character -> Character? in
            switch character {
            case "\u{00A0}", "\u{202F}": return " "
            case "\u{200E}", "\u{200F}", "\u{061C}": return nil
            default: return character
            }
        })
    }

    /// Runs `body` for each region of `forms`, its language and region in use.
    private func inEachRegion(_ body: (Form) -> Void) {
        for form in Self.forms {
            InterfaceLanguage.withScope(language: form.language, region: form.region) { body(form) }
        }
    }

    /// One formatter writes a decimal with as many places as asked, and a percent with its sign, for each region.
    func testDecimalsAndPercentsAreWrittenForTheRegion() {
        inEachRegion { form in
            XCTAssertEqual(47.5.interfaceFormatted(fractionDigits: 1), form.decimal, form.name)
            XCTAssertEqual(1.25.interfaceFormatted(fractionDigits: 1...2), form.hundredths, form.name)
            XCTAssertEqual(1.25.interfaceFormatted(fractionDigits: 2), form.hundredths, form.name)
            XCTAssertEqual(plain(47.0.interfacePercent(fractionDigits: 1)), form.percent, form.name)
        }
        // A range writes only the places a number needs, and at least its least.
        XCTAssertEqual([1, 1.3, 1.25].map { $0.interfaceFormatted(fractionDigits: 1...2) }, ["1.0", "1.3", "1.25"])
        XCTAssertEqual([4, 4.2, 4.256].map { $0.interfaceFormatted(fractionDigits: 0...2) }, ["4", "4.2", "4.26"])
        XCTAssertEqual([0, 42, 100].map { $0.interfacePercent(fractionDigits: 0) }, ["0%", "42%", "100%"])
    }

    /// The wordings that wrote their decimals by hand write them through the formatter: a length to the tenth, the audio
    /// editor's lengths, and a time limit with a fraction, which kept the launch's language after a switch.
    func testLengthsInWordsHaveTheRegionsDecimals() {
        let limit = AsyncBridge.TimeLimitExceeded(limit: .milliseconds(200))
        InterfaceLanguage.withScope(language: "en", region: "DE") {
            XCTAssertEqual(CountWording.secondsToTheTenth(0.5), "0,5 seconds")
            XCTAssertEqual(AudioEditWording.duration(724.3), "12 minutes, 4,3 seconds")
            XCTAssertEqual(AudioEditWording.duration(0.04), "0,04 seconds")
            XCTAssertEqual(limit.errorDescription, "Reading the audio took longer than 0,2 seconds; TextMouth stopped waiting.")
        }
        XCTAssertEqual(CountWording.secondsToTheTenth(0.5), "0.5 seconds")
        XCTAssertEqual(AudioEditWording.duration(724.3), "12 minutes, 4.3 seconds")
        XCTAssertEqual(AudioEditWording.duration(0.04), "0.04 seconds")
        XCTAssertEqual(limit.errorDescription, "Reading the audio took longer than 0.2 seconds; TextMouth stopped waiting.")
    }
}
