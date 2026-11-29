import Foundation

// MARK: - A Cell as a Person Would Read It

/// Writes a sheet's cells as a listener should hear them (FMT35): a number
/// by its number format, so a price has its two decimals and its currency
/// sign and a share its percent sign, and a date or time, which a workbook
/// stores as a serial number, as a date or time ("45356" is "March 5,
/// 2024").
///
/// The decimal point, the grouping of thousands, and a date's words are
/// those of the interface's language (`InterfaceLanguage.current.locale`),
/// as Excel shows a workbook in the language of the computer that opens it:
/// the same workbook reads "1,234.5" and "March 5, 2024" in English and
/// "1.234,5" and "5. März 2024" in German. A date is written in full, with
/// the parts its format shows (its year, month, day, weekday, and time),
/// never in the format's own digits: "3/5/24" is March 5 to one listener and
/// May 3 to another.
///
/// One formatter serves one workbook, on one thread: it remembers each
/// format code it has read.
final class SheetCellFormatter {
    /// The day the workbook counts dates from.
    private let epoch: SheetEpoch
    /// The locale numbers and dates are written in.
    private let locale: Locale
    /// The locale's decimal point.
    private let decimalSeparator: String
    /// What the locale puts between thousands.
    private let groupingSeparator: String
    /// The format codes read so far.
    private var formats: [String: SheetNumberFormat] = [:]
    /// The date formatters made so far, by template.
    private var dateFormatters: [String: DateFormatter] = [:]

    /// The Gregorian calendar in Greenwich time: a serial number is a wall
    /// clock's date and time, in no time zone, so it is turned into a date
    /// and written back in one and the same zone. `SheetISODate` reads its
    /// dates in it too.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    /// The last serial number that is a date: December 31, 9999.
    private static let lastDateSerial = 2_958_465.0

    /// Numbers of this size or more are written as `General` writes them,
    /// whatever their format: a picture of digit places has no room for them.
    private static let largestPicturedNumber = 1e15

    /// A formatter for a workbook that counts dates from `epoch`, writing
    /// in `locale` (the interface language's, unless a test gives one).
    init(epoch: SheetEpoch = .year1900, locale: Locale = InterfaceLanguage.current.locale) {
        self.epoch = epoch
        self.locale = locale
        decimalSeparator = locale.decimalSeparator ?? "."
        groupingSeparator = locale.groupingSeparator ?? ","
    }

    // MARK: Cells

    /// `cell` as text: empty for an empty cell, a text cell's own words, a
    /// number by its format, "true" or "false", and an error's own code.
    func text(of cell: SheetCell) -> String {
        switch cell {
        case .empty: return ""
        case .text(let text): return text
        case .number(let value, let formatCode): return text(of: value, formatCode: formatCode)
        case .boolean(let value): return value ? "true" : "false" // l10n: no (a cell's value, as data)
        case .error(let code): return code
        }
    }

    /// The number `value` as the format `formatCode` shows it.
    func text(of value: Double, formatCode: String) -> String {
        guard value.isFinite else { return "" }
        let format = self.format(for: formatCode)
        let (section, isForNegatives) = format.section(for: value)
        switch section.kind {
        case .general, .text:
            return general(value)
        case .date(let parts):
            return date(serial: value, showing: parts) ?? general(value)
        case .elapsed(let unit, let showsSeconds):
            return elapsed(serial: value, in: unit, showsSeconds: showsSeconds)
        case .number:
            return pictured(value, by: section, isForNegatives: isForNegatives)
        }
    }

    /// The format `code` reads as, read once.
    private func format(for code: String) -> SheetNumberFormat {
        if let known = formats[code] { return known }
        let format = SheetNumberFormat(code: code)
        // A workbook has a few dozen formats; a hostile one with a format
        // per cell does not fill the memory.
        if formats.count < 4_096 { formats[code] = format }
        return format
    }

    // MARK: General

    /// `value` as Excel writes a number with no format: a whole number in
    /// full, and any other to ten significant digits with no trailing zeros
    /// ("0.1 + 0.2" is "0.3", a third is "0.3333333333"). A number too large
    /// or too small for that is in scientific notation, as Excel shows it.
    func general(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        if value == 0 { return "0" }
        let magnitude = abs(value)
        if magnitude >= Self.largestPicturedNumber || magnitude < 1e-9 {
            // "%.10G" writes "1.5E+20"; the mantissa's zeros are dropped by %G.
            return localized(String(format: "%.10G", locale: Self.posix, value))
        }
        if value == value.rounded() {
            return String(format: "%.0f", locale: Self.posix, value)
        }
        let digits = Self.decimalDigits(of: value, places: nil, significant: 10)
        return (value < 0 ? "-" : "") + joined(integer: digits.integer, fraction: Self.trimmingZeros(digits.fraction, keeping: 0))
    }

    /// The locale whose numbers are plain: digits and a full stop. The
    /// OpenDocument reader writes its clock times in it too.
    static let posix = Locale(identifier: "en_US_POSIX")

    /// `plain`, a number written with a full stop, with the locale's decimal
    /// separator in its place.
    private func localized(_ plain: String) -> String {
        decimalSeparator == "." ? plain : plain.replacingOccurrences(of: ".", with: decimalSeparator)
    }

    /// The digits of a number's whole part and its fraction, joined by the
    /// locale's decimal separator when it has a fraction.
    private func joined(integer: String, fraction: String) -> String {
        fraction.isEmpty ? integer : integer + decimalSeparator + fraction
    }

    /// The digits of the size of `value` (its sign left off), rounded half
    /// away from zero to `places` decimal places, or else to `significant`
    /// significant digits.
    ///
    /// The number is first written to 15 significant digits, the most a
    /// workbook's numbers hold, and rounded as a decimal from there, as Excel
    /// does: 2.675 is stored as 2.67499999999999982 and shown as 2.68 to two
    /// places, not 2.67.
    private static func decimalDigits(of value: Double, places: Int?, significant: Int) -> (integer: String, fraction: String) {
        let written = String(format: "%.15G", locale: posix, abs(value))
        var decimal = Decimal(string: written, locale: posix) ?? Decimal(abs(value))
        var scale = places ?? 0
        if places == nil {
            // Significant digits: the places left after the whole part's digits.
            let wholeDigits = max(1, Int(floor(log10(abs(value)))) + 1)
            scale = max(0, significant - (abs(value) < 1 ? 0 : wholeDigits))
        }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &decimal, scale, .plain)
        // The description of a decimal is plain digits with a full stop for
        // the numbers pictured here (under 1e15, with at most 30 places).
        let text = NSDecimalString(&rounded, posix)
        let halves = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let integer = String(halves.first ?? "0")
        var fraction = halves.count > 1 ? String(halves[1]) : ""
        if let places, fraction.count < places {
            fraction += String(repeating: "0", count: places - fraction.count)
        }
        return (integer.isEmpty ? "0" : integer, fraction)
    }

    /// `fraction` without its trailing zeros, down to `minimum` digits.
    private static func trimmingZeros(_ fraction: String, keeping minimum: Int) -> String {
        var digits = Substring(fraction)
        while digits.count > minimum, digits.last == "0" { digits = digits.dropLast() }
        return String(digits)
    }

    // MARK: A Picture of Digit Places

    /// `value` as the picture of `section` shows it.
    ///
    /// The whole part's digits fill the digit places before the decimal
    /// point from the right, any digits left over going before the first
    /// place, so text between places stays where it is ("000-00-0000"). A
    /// `0` place with no digit left for it is a zero, and a `#` or `?` place
    /// nothing. The places after the point give the decimals: every `0`
    /// place is written, and a `#` or `?` place only when a digit other than
    /// a closing zero stands there.
    ///
    /// A fraction (`# ?/?`) and scientific notation (`0.00E+00`) are written
    /// as `General` writes the number, which a listener follows more easily
    /// than "1 1/3" read as a date or "1.23E+05".
    ///
    /// A negative number always has its minus sign: a section for negative
    /// numbers shows them by brackets, a colour, or a minus sign of its own,
    /// and a colour is nothing to hear, so its own sign and brackets are
    /// left out and one minus sign is written first.
    private func pictured(_ value: Double, by section: SheetNumberFormat.Section, isForNegatives: Bool) -> String {
        let pieces = section.pieces
        guard !pieces.contains(.fraction), !pieces.contains(.exponent),
              abs(value) < Self.largestPicturedNumber else { return general(value) }
        let places = pieces.indices.filter { pieces[$0].isDigit }
        // A picture with no digit place is text alone, shown as it stands.
        guard let firstPlace = places.first else { return literals(of: pieces) }

        // The whole part's places end at the decimal point.
        let pointIndex = pieces.firstIndex(of: .decimalPoint) ?? pieces.count
        let wholePlaces = places.filter { $0 < pointIndex }
        let fractionPlaces = places.filter { $0 > pointIndex }
        let lastWholePlace = wholePlaces.last ?? -1

        // Each comma right after the digit places, before the point or
        // after the last decimal, leaves out thousands ("0.0,," is
        // millions); one between two whole places groups them.
        let lastPlace = places.last ?? firstPlace
        var scale = 1.0
        var groups = false
        for index in pieces.indices where pieces[index] == .comma {
            if (index > lastWholePlace && index < pointIndex && !wholePlaces.isEmpty) || index > lastPlace {
                scale *= 1_000
            } else if index > firstPlace, index < lastWholePlace {
                groups = true
            }
        }
        let percents = pieces.filter { $0 == .percent }.count
        let shown = abs(value) * pow(100, Double(percents)) / scale
        // A picture of hundreds of percent signs shows no number at all.
        guard shown.isFinite, shown < Self.largestPicturedNumber else { return general(value) }

        // The decimals: every `0` place, and the others up to the last digit
        // that is not a closing zero.
        let requiredDecimals = (fractionPlaces.lastIndex { pieces[$0] == .digit(required: true) } ?? -1) + 1
        let digits = Self.decimalDigits(of: shown, places: fractionPlaces.count, significant: 15)
        let fraction = Self.trimmingZeros(digits.fraction, keeping: requiredDecimals)
        let roundsToZero = digits.integer == "0" && digits.fraction.allSatisfy { $0 == "0" }

        // The whole part's digits, without the lone zero of a number below
        // one: a `0` place writes it back.
        var whole = Array(digits.integer == "0" ? "" : digits.integer)
        // Text between two whole places ("000-00-0000") keeps the digits
        // apart, unless the picture groups them.
        let hasInnerText = !groups && pieces.indices.contains { index in
            index > firstPlace && index < lastWholePlace && pieces[index].isLiteral
        }
        var wholePlacesLeft = wholePlaces.count
        var wroteFraction = false
        var output = ""

        for (index, piece) in pieces.enumerated() {
            switch piece {
            case .literal(let text):
                // Text among the places of a grouped number has no place to
                // stand, and a negative section's own sign is replaced.
                if groups, index > firstPlace, index < lastWholePlace { continue }
                output += isForNegatives ? Self.withoutSigns(text) : text
            case .digit(let required) where index < pointIndex && hasInnerText:
                // One place takes one digit; the first takes every digit the
                // places to its right leave over.
                let take = index == firstPlace
                    ? max(whole.count - (wholePlacesLeft - 1), 0)
                    : (whole.count >= wholePlacesLeft ? 1 : 0)
                if take > 0 {
                    output += String(whole.prefix(take))
                    whole.removeFirst(take)
                } else if required {
                    output += "0"
                }
                wholePlacesLeft -= 1
            case .digit where index < pointIndex:
                // The whole part in one piece at the first place: padded with
                // zeros back to the leftmost `0` place, and grouped.
                guard index == firstPlace else { continue }
                let leftmostRequired = wholePlaces.firstIndex { pieces[$0] == .digit(required: true) } ?? wholePlaces.count
                var text = String(whole)
                let requiredDigits = wholePlaces.count - leftmostRequired
                if text.count < requiredDigits {
                    text = String(repeating: "0", count: requiredDigits - text.count) + text
                }
                // A number below one whose picture has no `0` place before
                // the point ("#.00") still reads better with its zero. With
                // no decimals the places stay empty, as Excel leaves them.
                if text.isEmpty, !fractionPlaces.isEmpty { text = "0" }
                output += groups ? grouped(text) : text
            case .digit:
                // The decimals, written once at the first place after the point.
                if !wroteFraction { output += fraction }
                wroteFraction = true
            case .decimalPoint:
                // A picture with no whole place (".00") still has its zero.
                if wholePlaces.isEmpty { output += whole.isEmpty ? "0" : String(whole) }
                if !fraction.isEmpty { output += decimalSeparator }
            case .percent:
                output += "%"
            case .comma, .fraction, .exponent, .text:
                break
            }
        }
        let text = output.trimmingCharacters(in: .whitespaces)
        // A value that rounds to zero has no sign: "-0.00" is no number
        // anyone reads.
        return value < 0 && !roundsToZero ? "-" + text : text
    }

    /// The literal text of `pieces`, joined: a picture with no digit place.
    private func literals(of pieces: [SheetNumberFormat.Piece]) -> String {
        pieces.compactMap { piece -> String? in
            if case .literal(let text) = piece { return text } else { return nil }
        }.joined().trimmingCharacters(in: .whitespaces)
    }

    /// `text` without the minus signs and brackets a negative section shows
    /// its numbers by.
    private static func withoutSigns(_ text: String) -> String {
        text.filter { $0 != "-" && $0 != "(" && $0 != ")" && $0 != "\u{2212}" }
    }

    /// `digits` with the locale's grouping separator between thousands.
    private func grouped(_ digits: String) -> String {
        guard digits.count > 3 else { return digits }
        var output = ""
        for (offset, digit) in digits.enumerated() {
            if offset > 0, (digits.count - offset) % 3 == 0 { output += groupingSeparator }
            output.append(digit)
        }
        return output
    }

    // MARK: Dates and Times

    /// The serial number `serial` as a date, a time, or both, showing
    /// `parts`; nil when it is no date (negative, or past the year 9999),
    /// and the caller writes the number.
    ///
    /// In the 1900 system serial 1 is January 1, 1900, and serial 60 is the
    /// February 29, 1900 that never was, so days after it count from
    /// December 30, 1899 and days before it from December 31; serial 60
    /// itself reads as March 1, 1900. A serial below 1 there is a time of
    /// day with no date. In the 1904 system serial 0 is January 1, 1904.
    private func date(serial: Double, showing parts: SheetNumberFormat.DateParts) -> String? {
        guard serial >= 0, serial <= Self.lastDateSerial else { return nil }
        // Whole days, and seconds rounded to the nearest: 0.999999 of a day
        // is the next midnight, not 23:59:60.
        var days = serial.rounded(.down)
        var seconds = ((serial - days) * 86_400).rounded()
        if seconds >= 86_400 {
            days += 1
            seconds = 0
        }
        var shown = parts
        // The first day counted, in seconds since 1970 (Greenwich time has
        // no daylight saving, so a day is always 86,400 seconds).
        let start: TimeInterval
        switch epoch {
        case .year1904:
            start = Self.january1st1904
        case .year1900:
            // Day 0 of the 1900 system is no day: only its time is read.
            if days < 1 {
                shown.year = false
                shown.month = false
                shown.day = false
                shown.weekday = false
                guard shown.showsTime else { return nil }
            }
            start = days < 61 ? Self.december31st1899 : Self.december30th1899
        }
        return dateText(Date(timeIntervalSince1970: start + days * 86_400 + seconds), showing: shown)
    }

    /// January 1, 1904, midnight in Greenwich time, in seconds since 1970:
    /// day 0 of the 1904 system.
    private static let january1st1904: TimeInterval = -2_082_844_800
    /// December 31, 1899, which the 1900 system's days before its
    /// February 29, 1900 count from.
    private static let december31st1899: TimeInterval = -2_209_075_200
    /// December 30, 1899, which the 1900 system's later days count from.
    private static let december30th1899: TimeInterval = -2_209_161_600

    /// `date`, a wall clock's date and time held in Greenwich time, written
    /// in the locale with the parts `parts` names: the month by its name,
    /// the year in full, and the time by the locale's own clock.
    func dateText(_ date: Date, showing parts: SheetNumberFormat.DateParts) -> String {
        var template = ""
        if parts.weekday { template += "EEEE" }
        if parts.year { template += "y" }
        if parts.month { template += "MMMM" }
        if parts.day { template += "d" }
        if parts.hour { template += "j" }
        if parts.minute { template += "mm" }
        if parts.second { template += "ss" }
        guard !template.isEmpty else { return "" }
        let formatter: DateFormatter
        if let known = dateFormatters[template] {
            formatter = known
        } else {
            formatter = DateFormatter()
            formatter.calendar = Self.calendar
            formatter.timeZone = Self.calendar.timeZone
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
            dateFormatters[template] = formatter
        }
        // Some locales put a narrow no-break space before "AM": a plain
        // space reads and searches the same everywhere.
        return formatter.string(from: date)
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// The serial number `serial` as an elapsed time counted in `unit`:
    /// "26:15:00" for a day and two and a quarter hours in `[h]:mm:ss`.
    private func elapsed(serial: Double, in unit: SheetNumberFormat.ElapsedUnit, showsSeconds: Bool) -> String {
        guard abs(serial) < Self.lastDateSerial else { return general(serial) }
        let total = Int((abs(serial) * 86_400).rounded())
        let sign = serial < 0 && total > 0 ? "-" : ""
        /// `number` in two digits.
        func two(_ number: Int) -> String { String(format: "%02d", locale: Self.posix, number) }
        switch unit {
        case .hours:
            // Minutes are rounded only when no seconds are shown.
            let minutes = showsSeconds ? total / 60 : Int((Double(total) / 60).rounded())
            let hoursAndMinutes = "\(minutes / 60):\(two(minutes % 60))"
            return sign + (showsSeconds ? hoursAndMinutes + ":" + two(total % 60) : hoursAndMinutes)
        case .minutes:
            return sign + (showsSeconds ? "\(total / 60):\(two(total % 60))" : "\(Int((Double(total) / 60).rounded()))")
        case .seconds:
            return sign + "\(total)"
        }
    }
}
