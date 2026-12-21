import Foundation

// Formatters for what the interface shows and speaks (FR39): they write a number or a date in the interface language's
// locale (`InterfaceLanguage.current.locale`), not the system's. After a live switch of language, `Locale.current` still holds
// the launch's language, so a figure written with it would keep the old grouping and digits; these follow the switch.

extension BinaryInteger {
    /// This integer as the interface language writes it: "1,234" in English, "1.234" in German.
    package func interfaceFormatted() -> String {
        formatted(IntegerFormatStyle<Self>().locale(InterfaceLanguage.current.locale))
    }
}

extension InterfaceLanguage {
    /// `text` as `Int` and `Double` read it, when it was typed as the interface locale writes a decimal, or with a point:
    /// the locale's decimal mark becomes a point ("2,5" in Germany, "٢٫٥" in Egypt), and each decimal digit of any script
    /// its ASCII digit. The mark is the one every decimal the interface writes carries
    /// (`Double.interfaceFormatted(fractionDigits:)`), so what a field starts with reads back; so does a number copied from
    /// the interface, since the invisible controls of writing direction are dropped: Arabic writes them beside a percent
    /// sign, and Foundation puts them round a number in a sentence written from right to left. The Arabic decimal mark "٫"
    /// is read in every region, also where Arabic writes a point (the Emirates), for no locale of the system groups
    /// thousands with it.
    ///
    /// Every other character stays as it was, so a second mark, or a comma where the region groups thousands with one,
    /// still fails to read: "1,5" in the United States and "1,500" in Mexico are refused, never read as 15 or 1.5. A point
    /// stays a point, since one is always typeable, even where the region groups thousands with it: "1.500" in Germany
    /// reads as one and a half.
    package static func decimalInput(_ text: String) -> String {
        let mark = current.locale.decimalSeparator ?? "." // l10n: no (decimal point fallback)
        let normalized = text.replacingOccurrences(of: mark, with: ".").replacingOccurrences(of: arabicDecimalMark, with: ".")
        let visible = normalized.filter { !$0.unicodeScalars.allSatisfy(\.properties.isBidiControl) }
        return String(visible.map { character in
            // Only decimal digits, excluding fractions, superscripts and other numeric symbols.
            guard !character.isASCII, character.unicodeScalars.count == 1,
                  character.unicodeScalars.first?.properties.numericType == .decimal,
                  let digit = character.wholeNumberValue else { return character }
            return Character(String(digit))
        })
    }

    /// The decimal mark of the Arabic script, "٫", which Egypt, Saudi Arabia, and Iran write among others.
    private static let arabicDecimalMark = "\u{066B}"
}

extension Double {
    /// This number with `fractionDigits` decimal places as the interface locale writes it, with the region's decimal mark
    /// and digits: 47.5 with one is "47.5" in the United States, "47,5" in Germany, "٤٧٫٥" in Egypt. Every decimal the
    /// interface shows or speaks is written here, and `InterfaceLanguage.decimalInput(_:)` reads it back.
    package func interfaceFormatted(fractionDigits: Int) -> String {
        interfaceFormatted(fractionDigits: fractionDigits...fractionDigits)
    }

    /// This number with as many decimal places within `fractionDigits` as it needs: within 1...2, 1 is "1.0" and 1.25 is
    /// "1.25"; within 0...2, 4 is "4".
    package func interfaceFormatted(fractionDigits: ClosedRange<Int>) -> String {
        formatted(.number.precision(.fractionLength(fractionDigits)).locale(InterfaceLanguage.current.locale))
    }

    /// This number as one part of a clock time, with the interface locale's digits and its decimal mark before a tenth: at
    /// least `digits` digits before the mark, "04" and "04.3" with two, and no grouping, however many hours it counts.
    package func interfaceClockPart(digits: Int) -> String {
        formatted(
            .number.precision(.integerAndFractionLength(integerLimits: digits..., fractionLimits: 0...1))
                .grouping(.never).locale(InterfaceLanguage.current.locale)
        )
    }

    /// This number, a percent from 0 to 100, with the region's percent sign on the side the interface locale puts it: 47
    /// with one decimal place is "47.0%" in the United States, "47,0 %" in Germany, "%47,0" in Turkey, "٤٧٫٠٪" in Egypt.
    package func interfacePercent(fractionDigits: Int) -> String {
        // The format writes a fraction of one as a percent, so 0.47 is 47%.
        (self / 100).formatted(.percent.precision(.fractionLength(fractionDigits)).locale(InterfaceLanguage.current.locale))
    }
}

extension Date {
    /// This date, and time of day when `time` asks for one, as the interface language writes them, in the system's time
    /// zone and calendar: what `formatted(date:time:)` gives, in the interface language's locale.
    package func interfaceFormatted(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(Date.FormatStyle(date: date, time: time).locale(InterfaceLanguage.current.locale))
    }
}
