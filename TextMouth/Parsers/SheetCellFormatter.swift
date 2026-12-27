import Foundation
import TextMouthBase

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
package final class SheetCellFormatter {
    /// The day the workbook counts dates from.
    private let epoch: SheetEpoch
    /// The locale numbers and dates are written in.
    private let locale: Locale
    /// The locale's decimal point.
    private let decimalSeparator: String
    /// What the locale puts between thousands.
    private let groupingSeparator: String
    /// The locale's digits in place of the ASCII ones, once per workbook.
    private let replacements: [Character: Character]?
    /// The format codes read so far.
    private var formats: [String: SheetNumberFormat] = [:]
    /// The date formatters made so far, by template.
    private var dateFormatters: [String: DateFormatter] = [:]

    /// The Gregorian calendar in Greenwich time: a serial number is a wall
    /// clock's date and time, in no time zone, so it is turned into a date
    /// and written back in one and the same zone. `SheetISODate` reads its
    /// dates in it too.
    package static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    /// The last serial number that is a date: December 31, 9999.
    private static let lastDateSerial = 2_958_465.0

    /// The size from which a number is in scientific notation ("1.5E+21").
    /// Below it every digit of a whole number is written: a telephone
    /// number, an order's, or an account's is no number to round. Excel
    /// itself shows one of twelve digits or more as "1.23457E+15".
    private static let largestWrittenOut = Decimal(sign: .plus, exponent: 21, significand: 1)

    /// The sizes `Decimal` holds with every digit a `Double` has.
    private static let decimalSizes = 1e-60...1e60

    /// A formatter for a workbook that counts dates from `epoch`, writing
    /// in `locale` (the interface language's, unless a test gives one).
    package init(epoch: SheetEpoch = .year1900, locale: Locale = InterfaceLanguage.current.locale) {
        self.epoch = epoch
        self.locale = locale
        decimalSeparator = locale.decimalSeparator ?? "."
        groupingSeparator = locale.groupingSeparator ?? ","
        replacements = Self.localDigits(in: locale).map { Dictionary(uniqueKeysWithValues: zip("0123456789", $0)) }
    }

    /// The region and an explicit choice of digits both matter. Persian
    /// in the United States, for instance, can call for Latin digits.
    package static func localDigits(in locale: Locale = InterfaceLanguage.current.locale) -> String? {
        switch locale.numberingSystem.identifier {
        case "arab": return "٠١٢٣٤٥٦٧٨٩"
        case "arabext": return "۰۱۲۳۴۵۶۷۸۹"
        default: return nil
        }
    }

    /// Substitute only digits the formatter wrote, after rounding and
    /// padding, without passing an exact number through a Double.
    private func local(_ text: String) -> String {
        guard let replacements else { return text }
        return String(text.map { replacements[$0] ?? $0 })
    }

    // MARK: Cells

    /// `cell` as text: empty for an empty cell, a text cell's own words, a
    /// number by its format, the words for true and false
    /// (`SheetBookWording`), and an error's own code.
    package func text(of cell: SheetCell) -> String {
        switch cell {
        case .empty: return ""
        case .text(let text): return text
        case .number(let value, let exact, let formatCode): return text(of: value, exactly: exact, formatCode: formatCode)
        case .boolean(let value): return value ? SheetBookWording.trueValue : SheetBookWording.falseValue
        case .error(let code): return code
        }
    }

    /// The number `value` as the format `formatCode` shows it. `exact` is the
    /// same number digit for digit, for a document that holds more digits
    /// than a `Double` keeps: about sixteen.
    package func text(of value: Double, exactly exact: Decimal? = nil, formatCode: String) -> String {
        guard value.isFinite else { return "" }
        let format = self.format(for: formatCode)
        let (section, isForNegatives) = format.section(for: value)
        switch section.kind {
        case .general, .text:
            return general(value, exactly: exact)
        case .date(let parts):
            return date(serial: value, showing: parts) ?? general(value, exactly: exact)
        case .elapsed(let unit, let showsSeconds):
            return local(elapsed(serial: value, in: unit, showsSeconds: showsSeconds))
        case .number:
            return pictured(value, exactly: exact, by: section, isForNegatives: isForNegatives)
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

    // MARK: Digits

    /// `text` as a number digit for digit, when it is a whole number of more
    /// digits than a `Double` surely keeps, as a program that writes a
    /// workbook may store an order's number; nil for any other text, and for
    /// one of more digits than `Decimal` holds.
    package static func exactWhole(_ text: String) -> Decimal? {
        let digits = text.drop { $0 == "-" }
        guard (16...38).contains(digits.count), digits.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        return Decimal(string: text, locale: posix)
    }

    /// The size of a number, its sign left off, as a decimal: that of
    /// `exact`, or else the shortest that reads back as `value`, which has
    /// the digits a person typed (2.675 is stored as 2.67499999999999982).
    /// Nil for a number outside `decimalSizes`.
    private static func size(of value: Double, exactly exact: Decimal?) -> Decimal? {
        if let exact { return abs(exact) }
        guard value == 0 || decimalSizes.contains(abs(value)) else { return nil }
        return Decimal(string: "\(abs(value))", locale: posix)
    }

    /// The digits of `size` without its decimal point and the zeros at its
    /// two ends, and how many of its digits stand before the point: 3 for
    /// 125.5, and -2 for 0.00125.
    private static func digits(of size: Decimal) -> (count: Int, beforePoint: Int) {
        let written = "\(size.significand)"
        return (trimmingZeros(written, keeping: 0).count, written.count + size.exponent)
    }

    /// `size` rounded half away from zero to `places` decimal places, or as
    /// it is when it has no more.
    private static func rounded(_ size: Decimal, to places: Int) -> Decimal {
        var (size, result) = (size, Decimal())
        NSDecimalRound(&result, &size, places, .plain)
        return result
    }

    /// The digits of `size` before its decimal point, and those after it.
    private static func halves(of size: Decimal) -> (integer: String, fraction: String) {
        // The description of a decimal is plain digits with a full stop.
        let halves = "\(size)".split(separator: ".", maxSplits: 1)
        return (String(halves[0]), halves.count > 1 ? String(halves[1]) : "")
    }

    // MARK: General

    /// `value` as a number with no format is read: with every digit its
    /// document's author typed, and one that was worked out, which fills all
    /// the digits a number has, to ten significant digits, as Excel shows it
    /// (a third is "0.3333333333"). A whole number has all its digits either
    /// way. A number too large or too small to be read digit by digit is in
    /// scientific notation, as Excel shows it.
    package func general(_ value: Double, exactly exact: Decimal? = nil) -> String {
        guard let size = Self.size(of: value, exactly: exact) else { return scientific(value, digits: 15) }
        let digits = Self.digits(of: size)
        // A `Double` holds any 15 digits, and one that was worked out needs
        // 16 or 17. The 34 digits of a Numbers cell are all taken by a third
        // too; one in a million of such numbers ends in six zeros.
        let isTyped = digits.count <= (exact == nil ? 15 : 28)
        let shown = isTyped ? digits.count : 10
        // A large number is written out only for digits that scientific
        // notation would lose, which the zeros of "1.5E+21" are not.
        let isWrittenOut = size < Self.largestWrittenOut || (exact != nil && (16...38).contains(digits.count) && digits.beforePoint <= 38)
        guard isWrittenOut, size == 0 || digits.beforePoint >= -8 else { return scientific(value, digits: shown) }
        let halves = Self.halves(of: Self.rounded(size, to: max(0, shown - digits.beforePoint)))
        return local((value < 0 ? "-" : "") + halves.integer + (halves.fraction.isEmpty ? "" : decimalSeparator + halves.fraction))
    }

    /// `value` in scientific notation, to `digits` significant digits at
    /// most: "1.5E+21".
    private func scientific(_ value: Double, digits: Int) -> String {
        local(String(format: "%.\(min(digits, 15))G", locale: Self.posix, value).replacingOccurrences(of: ".", with: decimalSeparator))
    }

    /// The locale whose numbers are plain: digits and a full stop. The
    /// OpenDocument reader writes its clock times in it too.
    package static let posix = Locale(identifier: "en_US_POSIX")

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
    private func pictured(
        _ value: Double, exactly exact: Decimal?, by section: SheetNumberFormat.Section, isForNegatives: Bool
    ) -> String {
        // The picture's layout was worked out when its code was read.
        let pieces = section.pieces
        let picture = section.picture
        guard !picture.showsAsGeneral, var shown = Self.size(of: value, exactly: exact), shown < Self.largestWrittenOut else {
            return general(value, exactly: exact)
        }
        // A picture with no digit place is text alone, shown as it stands.
        guard let firstPlace = picture.firstPlace else { return literals(of: pieces) }
        let (pointIndex, wholePlaces, fractionPlaces) = (picture.pointIndex, picture.wholePlaces, picture.fractionPlaces)
        let (lastWholePlace, groups, hasInnerText) = (picture.lastWholePlace, picture.groups, picture.hasInnerText)

        // A picture of dozens of percent signs or commas shows no number.
        guard abs(picture.powerOfTen) <= 30 else { return general(value, exactly: exact) }
        // Excel rounds a number to the 15 digits it holds and then to its
        // places: 2.6749999999999994, worked out, is 2.68 to two places.
        if exact == nil { shown = Self.rounded(shown, to: max(0, 15 - Self.digits(of: shown).beforePoint)) }
        shown = Decimal(sign: .plus, exponent: picture.powerOfTen, significand: shown)
        var digits = Self.halves(of: Self.rounded(shown, to: fractionPlaces.count))
        digits.fraction += String(repeating: "0", count: fractionPlaces.count - digits.fraction.count)

        // The decimals: every `0` place, and the others up to the last digit
        // that is not a closing zero.
        let fraction = Self.trimmingZeros(digits.fraction, keeping: picture.requiredDecimals)
        let roundsToZero = digits.integer == "0" && digits.fraction.allSatisfy { $0 == "0" }

        // The whole part's digits, without the lone zero of a number below
        // one: a `0` place writes it back. Text between two whole places
        // ("000-00-0000") keeps them apart, unless the picture groups them.
        var whole = Array(digits.integer == "0" ? "" : digits.integer)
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
                    output += local(String(whole.prefix(take)))
                    whole.removeFirst(take)
                } else if required {
                    output += local("0")
                }
                wholePlacesLeft -= 1
            case .digit where index < pointIndex:
                // The whole part in one piece at the first place: padded with
                // zeros back to the leftmost `0` place, and grouped.
                guard index == firstPlace else { continue }
                var text = String(whole)
                let requiredDigits = wholePlaces.count - picture.leftmostRequired
                if text.count < requiredDigits {
                    text = String(repeating: "0", count: requiredDigits - text.count) + text
                }
                // A number below one whose picture has no `0` place before
                // the point ("#.00") still reads better with its zero. With
                // no decimals the places stay empty, as Excel leaves them.
                if text.isEmpty, !fractionPlaces.isEmpty { text = "0" }
                output += local(groups ? grouped(text) : text)
            case .digit:
                // The decimals, written once at the first place after the point.
                if !wroteFraction { output += local(fraction) }
                wroteFraction = true
            case .decimalPoint:
                // A picture with no whole place (".00") still has its zero.
                if wholePlaces.isEmpty { output += local(whole.isEmpty ? "0" : String(whole)) }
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
    package func dateText(_ date: Date, showing parts: SheetNumberFormat.DateParts) -> String {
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
            // The pattern comes from the locale, so the locale names the
            // Gregorian calendar too: a language whose own calendar is
            // another ("en_US@calendar=japanese", Arabic's Islamic one)
            // otherwise gets a pattern with an era, and "May 9, AD 2026".
            var gregorian = Locale.Components(locale: locale)
            gregorian.calendar = .gregorian
            formatter.locale = Locale(components: gregorian)
            formatter.calendar = Self.calendar
            formatter.timeZone = Self.calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate(template)
            dateFormatters[template] = formatter
        }
        return Self.withPlainSpaces(formatter.string(from: date))
    }

    /// `text`, written by the system, with a plain space for each no-break
    /// one, which some locales put before "AM" or a currency's sign: a plain
    /// space reads and searches the same everywhere.
    package static func withPlainSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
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
