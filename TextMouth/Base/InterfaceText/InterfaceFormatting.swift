import Foundation

// Formatters for what the interface shows and speaks (FR39): they write a number or a date in the interface language's
// locale (`InterfaceLanguage.current.locale`), not the system's. After a live switch of language, `Locale.current` still holds
// the launch's language, so a figure written with it would keep the old grouping and digits; these follow the switch.

extension BinaryInteger {
    /// This integer as the interface language writes it: "1,234" in English, "1.234" in German.
    package func interfaceFormatted() -> String {
        formatted(IntegerFormatStyle<Self>().locale(InterfaceLanguage.current.locale))
    }

    /// This many bytes as the size of a file, in decimal units as Finder counts them: "61.2 MB" in the United States,
    /// "61,2 Mo" in France. None are "Zero KB", or "0 bytes" without `spellsOutZero`, for a size that counts up from nothing.
    package func interfaceFileSize(spellsOutZero: Bool = true) -> String {
        let interface = InterfaceLanguage.current
        var bytes = Int64(clamping: self), units = ByteCountFormatStyle.Units.all
        // The format style is the system's one writer of sizes that takes a locale, and it differs from Finder in three things.
        // It makes a kilobyte of 999 bytes, so fewer than a thousand are counted in bytes. It rounds an exact half to the
        // even figure, 2,500 bytes to 2 KB, so an even size gets one byte more, which sends a half up; all that then differs
        // is the last two bytes before a larger unit (999,498 are 1 MB). And it writes "kB", where English has Finder's "KB".
        if bytes >= 1_000 { bytes |= 1 } else if bytes > 0 { units = .bytes }
        let size = bytes.formatted(
            ByteCountFormatStyle(style: .file, allowedUnits: units, spellsOutZero: spellsOutZero, locale: interface.locale)
        )
        return interface.language == "en" ? size.replacingOccurrences(of: "kB", with: "KB") : size
    }
}

extension FormatStyle where Self == IntegerFormatStyle<Int> {
    /// How a field shows a whole number and reads one typed, `TextField(…, value: …, format: .interfaceNumber)`: as
    /// `interfaceFormatted()` writes it. The system's own `.number` ignores the locale its window follows, so after a switch
    /// of language the field would keep the digits and the grouping TextMouth was opened with.
    package static var interfaceNumber: Self { Self().locale(InterfaceLanguage.current.locale) }
}

extension InterfaceLanguage {
    /// Converts Unicode decimal digits of any script (such as Arabic-Indic
    /// "١٢" or Persian "۱۲") to ASCII digits after removing invisible
    /// writing-direction controls, leaving letters, punctuation, and fractions
    /// unchanged.
    package static func asciiDecimalDigits(_ text: String) -> String {
        let visible = text.filter { !$0.isDirectionControl }
        return String(visible.map { character in
            // Only decimal digits, excluding fractions, superscripts and other numeric symbols.
            guard !character.isASCII, character.unicodeScalars.count == 1,
                  character.unicodeScalars.first?.properties.numericType == .decimal,
                  let digit = character.wholeNumberValue else { return character }
            return Character(String(digit))
        })
    }

    /// `text` as `Int` and `Double` read it, when its number was typed with the marks the interface writes, with the
    /// person's own, or with a point: a decimal mark becomes a point ("2,5" in Germany, "٢٫٥" in Egypt), and each decimal
    /// digit of any script its ASCII digit. So what a field starts with reads back, and so does a number copied from the
    /// interface, since the invisible controls of writing direction are dropped: Arabic writes them beside a percent sign,
    /// and Foundation puts them round a number in a sentence written from right to left.
    ///
    /// The interface's mark is taken from a number it wrote, not from the locale. A person may choose other marks than their
    /// region's (Number format, in the system's settings): the locale then names the chosen ones, while the interface goes on
    /// writing the region's (`Double.interfaceFormatted(fractionDigits:)`). `person` is the locale that names the person's
    /// own, which only a test sets. The Arabic decimal mark "٫" is read in every region, also where Arabic writes a point
    /// (the Emirates), and so is the full-width point "．" that a Chinese or Japanese keyboard types: no locale of the system
    /// groups thousands with either.
    ///
    /// A whole number with its thousands marked is never read as a decimal: "1.500" in Germany, as "1,500" in Mexico, comes
    /// back with a comma, which neither `Int` nor `Double` reads, so a field asks again and never moves to one and a half.
    /// Elsewhere a point is a decimal's, since one is always typeable: "1.5", "0.250", and the seconds of "12:04.300" can't
    /// be such a number. Every other character stays as it was, so "1,5" in the United States fails to read too, and is
    /// never 15.
    package static func decimalInput(_ text: String, person: Locale = current.locale) -> String {
        let typed = asciiDecimalDigits(text)
        // One to three digits, a mark, and three more, with no digit before or after: "1.500", and "%12.345" in Turkey.
        let thousands = marks(of: 12_345.interfaceFormatted(), and: person.groupingSeparator)
        if let mark = typed.wholeMatch(of: /\D*[1-9]\d{0,2}(\D)\d{3}\D*/)?.1.first, thousands.contains(mark) {
            return typed.replacingOccurrences(of: String(mark), with: ",")
        }
        let decimals = marks(of: 0.5.interfaceFormatted(fractionDigits: 1), and: person.decimalSeparator)
            .union(["\u{066B}", "\u{FF0E}"])
        return String(typed.map { decimals.contains($0) ? "." : $0 })
    }

    /// The marks between the digits of `number`, which the interface wrote, and `chosen`, the person's own mark for the same.
    private static func marks(of number: String, and chosen: String?) -> Set<Character> {
        Set(number.filter { !$0.isNumber } + (chosen ?? ""))
    }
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

extension Int {
    /// This many seconds, 0 or more, and `tenths` of one, as the interface shows a place or a length on the clock: "0:54",
    /// "12:04.3", "1:02:03" in the United States, "١:٠٢:٠٣" in Egypt. Hours are there only when there are any, and a tenth only
    /// when it isn't 0.
    ///
    /// A colon stands between the parts in every language, since Go to Time starts with such a time and reads it back at its
    /// colons (`TimeEntry.reading(_:)`). The system's own clock has points in Indonesian, where its "1.30" for a minute and a
    /// half would read back as 1.3 seconds.
    package func interfaceClock(tenths: Int = 0) -> String {
        var parts = [Double(self / 60 % 60), Double(self % 60) + Double(tenths) / 10]
        if self >= 3_600 { parts.insert(Double(self / 3_600), at: 0) }
        // Every part after the first has two digits.
        return parts.enumerated()
            .map { index, part in part.interfaceClockPart(digits: index == 0 ? 1 : 2) }
            .joined(separator: ":")
    }
}

extension Duration {
    /// This length of time in words, as the interface's language says one: "1 hour, 2 minutes, 5 seconds", "1 hora, 2 minutos y
    /// 5 segundos", "1小时2分钟5秒钟". An hour, a minute, or a second that isn't there is left out, and the seconds have as many
    /// decimal places within `fractionDigits` as they need.
    ///
    /// Every length the app says in hours, minutes, and seconds together is written here, so no two screens say the same one in
    /// two ways. The system's style knows what each language puts between two units: a word, a mark, or nothing. A list of counts
    /// doesn't: it would say "1 hour and 2 minutes" in Chinese, and in English in Canada and India alone.
    package func interfaceWords(fractionDigits: ClosedRange<Int> = 0...0) -> String {
        formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .wide, fractionalPart: .init(lengthLimits: fractionDigits))
                .locale(InterfaceLanguage.current.locale)
        )
    }
}

extension Date {
    /// This date, and time of day when `time` asks for one, as the interface language writes them, in the system's time
    /// zone and calendar: what `formatted(date:time:)` gives, in the interface language's locale.
    package func interfaceFormatted(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(Date.FormatStyle(date: date, time: time).locale(InterfaceLanguage.current.locale))
    }
}

extension String {
    /// The date that this text gives, as a book's file writes one, in the interface language and as exactly as the text says
    /// it: "April 2019" for "2019-04", "April 2, 2019" for "2019-04-02". A time of day after the day is left out: calibre writes
    /// one to the millionth of a second. calibre's date for an unknown one, in the year 101, gives "". A year alone stays as it
    /// is, and so does any text that gives no such date.
    package var interfaceDate: String {
        guard let match = wholeMatch(of: #/([0-9]{4})-([0-9]{2})(?:-([0-9]{2})(?:[T ].*)?)?/#) else { return self }
        let (_, year, month, day) = match.output
        // The years of the file are Gregorian, whatever calendar the language's region uses.
        let calendar = Calendar(identifier: .gregorian), zone = TimeZone.gmt
        let parts = DateComponents(
            calendar: calendar, timeZone: zone, year: Int(year), month: Int(month), day: day.flatMap { Int($0) } ?? 1
        )
        guard parts.isValidDate, let date = parts.date else { return self }
        if parts.year == 101 { return "" }
        let style = Date.FormatStyle(locale: InterfaceLanguage.current.locale, calendar: calendar, timeZone: zone)
        return date.formatted(day == nil ? style.year().month(.wide) : style.year().month(.wide).day())
    }
}
