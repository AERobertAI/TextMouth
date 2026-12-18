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
    /// A decimal in the selected language, even when the device's region supplies another mark.
    /// Expand the language tag to its usual region so, for example, Arabic uses Arabic digits and U+066B.
    package static var decimalLocale: Locale {
        Locale(identifier: Locale.Language(identifier: current.language).maximalIdentifier)
    }

    /// Translate decimal digits and the interface language's mark to the spelling Int and Double read.
    /// Leave points and all other punctuation in place. A second mark must fail, never become grouping.
    package static func decimalInput(_ text: String) -> String {
        let mark = decimalLocale.decimalSeparator ?? "." // l10n: no (decimal point fallback)
        let normalized = text.replacingOccurrences(of: mark, with: ".")
        return String(normalized.map { character in
            // Only decimal digits, excluding fractions, superscripts and other numeric symbols.
            guard !character.isASCII, character.unicodeScalars.count == 1,
                  character.unicodeScalars.first?.properties.numericType == .decimal,
                  let digit = character.wholeNumberValue else { return character }
            return Character(String(digit))
        })
    }
}

extension Double {
    /// One decimal place for a pitch multiplier or a percent through the book.
    package func interfaceTenths() -> String {
        formatted(.number.precision(.fractionLength(1)).locale(InterfaceLanguage.decimalLocale))
    }
}

extension Date {
    /// This date, and time of day when `time` asks for one, as the interface language writes them, in the system's time
    /// zone and calendar: what `formatted(date:time:)` gives, in the interface language's locale.
    package func interfaceFormatted(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(Date.FormatStyle(date: date, time: time).locale(InterfaceLanguage.current.locale))
    }
}
