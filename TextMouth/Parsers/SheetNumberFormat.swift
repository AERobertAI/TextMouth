import Foundation

// MARK: - Excel's Built-in Number Formats

/// The number formats Excel knows by number alone (ECMA-376 part 1,
/// 18.8.30): a workbook's styles name them by id and never spell them out.
/// Excel 97-2003 uses the same ids.
package enum SheetNumberFormats {
    /// The format of a cell that names none.
    package static let general = "General" // l10n: no (Excel's name of a number format, as files write it)

    /// The code of format `id` in a workbook that defines the formats
    /// `defined` (XLSX and legacy .xls alike): its own definition, else
    /// Excel's built-in one.
    package static func code(_ id: Int, definedIn defined: [Int: String]) -> String {
        defined[id] ?? builtInCode(id)
    }

    /// The code of the built-in format `id`; `general` for an id that is not
    /// built in, which a workbook must define itself.
    ///
    /// Ids 14 and 22 are the system's short date in Excel, and 27 to 36 and
    /// 50 to 58 are dates in the East Asian versions; they are given here in
    /// their United States forms, which is enough to tell that they are
    /// dates and which parts they show (`SheetCellFormatter` writes the date
    /// in the listener's own language either way).
    package static func builtInCode(_ id: Int) -> String {
        switch id {
        case 1: return "0"
        case 2: return "0.00"
        case 3: return "#,##0"
        case 4: return "#,##0.00"
        case 5: return "$#,##0_);($#,##0)"
        case 6: return "$#,##0_);[Red]($#,##0)"
        case 7: return "$#,##0.00_);($#,##0.00)"
        case 8: return "$#,##0.00_);[Red]($#,##0.00)"
        case 9: return "0%"
        case 10: return "0.00%"
        case 11: return "0.00E+00"
        case 12: return "# ?/?"
        case 13: return "# ??/??"
        case 14: return "m/d/yyyy"
        case 15: return "d-mmm-yy"
        case 16: return "d-mmm"
        case 17: return "mmm-yy"
        case 18: return "h:mm AM/PM" // l10n: no (a number format code)
        case 19: return "h:mm:ss AM/PM" // l10n: no (a number format code)
        case 20: return "h:mm"
        case 21: return "h:mm:ss"
        case 22: return "m/d/yyyy h:mm"
        case 27...31, 34...36, 50...58: return "yyyy/m/d"
        case 32, 33: return "h:mm:ss"
        case 37: return "#,##0_);(#,##0)"
        case 38: return "#,##0_);[Red](#,##0)"
        case 39: return "#,##0.00_);(#,##0.00)"
        case 40: return "#,##0.00_);[Red](#,##0.00)"
        case 41: return "_(* #,##0_);_(* (#,##0);_(* \"-\"_);_(@_)"
        case 42: return "_($* #,##0_);_($* (#,##0);_($* \"-\"_);_(@_)"
        case 43: return "_(* #,##0.00_);_(* (#,##0.00);_(* \"-\"??_);_(@_)"
        case 44: return "_($* #,##0.00_);_($* (#,##0.00);_($* \"-\"??_);_(@_)"
        case 45: return "mm:ss"
        case 46: return "[h]:mm:ss"
        case 47: return "mm:ss.0"
        case 48: return "##0.0E+0"
        case 49: return "@"
        default: return general
        }
    }
}

// MARK: - A Number Format, Read

/// One number format code, read once into what `SheetCellFormatter` needs
/// to write a number as the sheet shows it.
///
/// A code has up to four sections separated by semicolons: positive numbers,
/// negative numbers, zero, and text. Each section is a picture of the number:
/// `0`, `#`, and `?` stand for digits, `.` for the decimal point, `,` for
/// grouping (or, after the last digit, for thousands left out), `%` for a
/// percentage, text in quotes or after a backslash for itself, `[$€-407]`
/// for a currency sign, `[Red]` and `[>=100]` for a colour and a condition,
/// and the letters y, m, d, h, and s for the parts of a date or time
/// (ECMA-376 part 1, 18.8.31).
package struct SheetNumberFormat: Equatable, Sendable {

    // MARK: Pieces

    /// One piece of a section's picture.
    package enum Piece: Equatable, Sendable {
        /// Text that stands for itself.
        case literal(String)
        /// A digit's place: `0` (always written), or `#` or `?` (written
        /// only when the number has a digit there).
        case digit(required: Bool)
        /// The decimal point.
        case decimalPoint
        /// A comma among the digits: grouping, or thousands left out.
        case comma
        /// `%`: the number is shown a hundred times larger, with the sign.
        case percent
        /// `E+` or `E-`: scientific notation.
        case exponent
        /// `/` among digit places: a fraction.
        case fraction
        /// `@`: where a cell's text goes.
        case text

        /// Whether the piece is a digit's place.
        package var isDigit: Bool {
            if case .digit = self { return true } else { return false }
        }

        /// Whether the piece is text that stands for itself.
        package var isLiteral: Bool {
            if case .literal = self { return true } else { return false }
        }
    }

    /// The parts of a date or time a section shows.
    package struct DateParts: Equatable, Sendable {
        package var year = false
        package var month = false
        package var day = false
        /// The day of the week by name (`ddd`, `dddd`).
        package var weekday = false
        package var hour = false
        package var minute = false
        package var second = false

        /// Whether any part of the calendar date is shown.
        package var showsDate: Bool { year || month || day || weekday }
        /// Whether any part of the time of day is shown.
        package var showsTime: Bool { hour || minute || second }
    }

    /// The largest unit of an elapsed time (`[h]:mm:ss`, `[m]:ss`, `[s]`),
    /// which counts past its usual end: 26 hours, not 2 o'clock.
    package enum ElapsedUnit: Equatable, Sendable {
        case hours, minutes, seconds
    }

    /// What a section shows a number as.
    package enum Kind: Equatable, Sendable {
        /// As Excel writes a number with no format: `General`.
        case general
        /// By the picture in `pieces`.
        case number
        /// As a date or time with these parts.
        case date(DateParts)
        /// As an elapsed time counted in this unit, with seconds when
        /// `showsSeconds`.
        case elapsed(ElapsedUnit, showsSeconds: Bool)
        /// As text: a section with `@` and no digit places.
        case text
    }

    /// A test a section applies to a number: `[>=100]`.
    package struct Condition: Equatable, Sendable {
        /// A comparison, by the marks a code writes it with. The two-mark
        /// ones come first, so `<=` is not read as `<`.
        package enum Comparison: String, CaseIterable, Sendable {
            case lessOrEqual = "<="
            case greaterOrEqual = ">="
            case notEqual = "<>"
            case less = "<"
            case greater = ">"
            case equal = "="
        }

        /// The comparison.
        package let comparison: Comparison
        /// What the number is compared with.
        package let value: Double

        /// Whether `number` passes.
        package func holds(for number: Double) -> Bool {
            switch comparison {
            case .less: return number < value
            case .lessOrEqual: return number <= value
            case .greater: return number > value
            case .greaterOrEqual: return number >= value
            case .equal: return number == value
            case .notEqual: return number != value
            }
        }
    }

    /// One section of the code.
    package struct Section: Equatable, Sendable {
        /// What the section shows a number as.
        package var kind: Kind = .number
        /// The picture, for `Kind.number`.
        package var pieces: [Piece] = []
        /// The section's condition, if it states one.
        package var condition: Condition?
        /// The layout of `pieces`, for `Kind.number`: worked out once when
        /// the code is read, not again for every cell.
        package var picture = Picture()
    }

    /// Where the digit places of a picture are, and what its commas and
    /// percent signs do to the number (`SheetCellFormatter.pictured`).
    package struct Picture: Equatable, Sendable {
        /// Whether the picture is a fraction (`# ?/?`) or scientific
        /// notation (`0.00E+00`), which are written as `General` writes the number.
        package var showsAsGeneral = false
        /// The first digit place; nil for a picture of text alone.
        package var firstPlace: Int?
        /// Where the decimal point is, or the pieces' count with none.
        package var pointIndex = 0
        /// The digit places before the point, and those after it.
        package var wholePlaces: [Int] = []
        package var fractionPlaces: [Int] = []
        /// The last digit place before the point, or -1 with none.
        package var lastWholePlace = -1
        /// What the number is divided by: 1,000 for each comma that leaves
        /// thousands out ("0.0,," is millions).
        package var scale = 1.0
        /// Whether a comma between two whole places groups the thousands.
        package var groups = false
        /// What the number is multiplied by: 100 for each percent sign.
        package var percentScale = 1.0
        /// How many decimals are always written: up to the last `0` place.
        package var requiredDecimals = 0
        /// Whether text between two whole places ("000-00-0000") keeps the
        /// digits apart (never in a grouped picture).
        package var hasInnerText = false
        /// The first whole place that is a `0`, counted among the whole
        /// places; their count when none is.
        package var leftmostRequired = 0

        /// No picture: a section that is not `Kind.number`.
        package init() {}

        /// The layout of `pieces`.
        package init(_ pieces: [Piece]) {
            showsAsGeneral = pieces.contains(.fraction) || pieces.contains(.exponent)
            let places = pieces.indices.filter { pieces[$0].isDigit }
            pointIndex = pieces.firstIndex(of: .decimalPoint) ?? pieces.count
            guard let firstPlace = places.first else { return }
            self.firstPlace = firstPlace
            wholePlaces = places.filter { $0 < pointIndex }
            fractionPlaces = places.filter { $0 > pointIndex }
            lastWholePlace = wholePlaces.last ?? -1

            // Each comma right after the digit places, before the point or
            // after the last decimal, leaves out thousands; one between two
            // whole places groups them.
            let lastPlace = places.last ?? firstPlace
            for index in pieces.indices where pieces[index] == .comma {
                if (index > lastWholePlace && index < pointIndex && !wholePlaces.isEmpty) || index > lastPlace {
                    scale *= 1_000
                } else if index > firstPlace, index < lastWholePlace {
                    groups = true
                }
            }
            percentScale = pow(100, Double(pieces.filter { $0 == .percent }.count))
            requiredDecimals = (fractionPlaces.lastIndex { pieces[$0] == .digit(required: true) } ?? -1) + 1
            hasInnerText = !groups && pieces.indices.contains { index in
                index > firstPlace && index < lastWholePlace && pieces[index].isLiteral
            }
            leftmostRequired = wholePlaces.firstIndex { pieces[$0] == .digit(required: true) } ?? wholePlaces.count
        }
    }

    /// The sections, in the code's order: at least one.
    package let sections: [Section]
    /// The sections a number may be shown by: the first three.
    private let numericSections: [Section]
    /// Whether any of them states a condition.
    private let hasConditions: Bool

    // MARK: Reading a Code

    /// Reads `code`. Every string is some format: what cannot be read as a
    /// picture stands for itself, as Excel shows it, and a code that is one
    /// section with nothing in it (an empty code, or one of marks alone,
    /// such as a lone quote) is `General`. An empty section among others
    /// shows nothing, which is how a sheet hides a value (`;;;`).
    package init(code: String) {
        var sections = Self.split(code).map(Self.section(of:))
        if sections.count == 1, sections[0].kind == .number, sections[0].pieces.isEmpty {
            sections = [Section(kind: .general)]
        }
        for index in sections.indices where sections[index].kind == .number {
            sections[index].picture = Picture(sections[index].pieces)
        }
        self.sections = sections
        numericSections = Array(sections.prefix(3))
        hasConditions = numericSections.contains { $0.condition != nil }
    }

    /// The section a number is shown by.
    ///
    /// Without conditions the sections are, in order, for positive numbers,
    /// negative numbers, and zero; a code with one section shows every
    /// number by it, and one with two shows zero by the first. A section
    /// with a condition is for the numbers that pass it, and the last
    /// numeric section for the rest. The fourth section is for text and
    /// never shows a number.
    /// - Returns: The section, and whether it shows a negative number by
    ///   marks of its own (the section for negative numbers, or one chosen
    ///   by its condition for a number below zero, such as `[<0]-0.0`),
    ///   whose picture then shows the number without its sign.
    package func section(for number: Double) -> (section: Section, isForNegatives: Bool) {
        let numeric = numericSections
        guard let first = numeric.first else { return (Section(kind: .general), false) }
        if hasConditions {
            let chosen = numeric.first { $0.condition?.holds(for: number) == true }
                ?? numeric.last { $0.condition == nil } ?? first
            // A section chosen for a negative number may write a minus
            // sign of its own, which must not be heard twice ("--5").
            return (chosen, number < 0)
        }
        if number < 0, numeric.count >= 2 { return (numeric[1], true) }
        if number == 0, numeric.count >= 3 { return (numeric[2], false) }
        return (first, false)
    }

    /// The sections of `code`: split at each semicolon that is outside
    /// quotes and square brackets and not escaped.
    private static func split(_ code: String) -> [String] {
        var sections: [String] = []
        var current = ""
        var isQuoted = false
        var isBracketed = false
        var isEscaped = false
        for character in code {
            if isEscaped {
                isEscaped = false
            } else if isQuoted {
                isQuoted = character != "\""
            } else if isBracketed {
                isBracketed = character != "]"
            } else if character == "\\" {
                isEscaped = true
            } else if character == "\"" {
                isQuoted = true
            } else if character == "[" {
                isBracketed = true
            } else if character == ";" {
                sections.append(current)
                current = ""
                continue
            }
            current.append(character)
        }
        sections.append(current)
        return sections
    }

    /// Reads one section's picture.
    private static func section(of text: String) -> Section {
        var section = Section()
        // The date letters found, in order, to tell a month's `m` from a
        // minute's: each is a letter and where its part was noted.
        var dateLetters: [(letter: Character, count: Int)] = []
        var elapsed: ElapsedUnit?
        var hasDigits = false
        let characters = Array(text)
        var index = 0

        /// Adds `literal` to the picture, joined to a literal before it.
        func add(literal: String) {
            // Empty quotes are no piece of the picture.
            guard !literal.isEmpty else { return }
            if case .literal(let before)? = section.pieces.last {
                section.pieces[section.pieces.count - 1] = .literal(before + literal)
            } else {
                section.pieces.append(.literal(literal))
            }
        }

        // Whether the section holds the keyword `General`, which is no
        // picture: its letters would read as text or as date parts. It may
        // stand behind a locale or a colour (`[$-409]General`, `[Red]General`).
        var isGeneral = false
        let keyword = Array(SheetNumberFormats.general.lowercased())

        while index < characters.count {
            let character = characters[index]
            index += 1
            switch character {
            case "\"":
                // Quoted text, to the closing quote or the end.
                var quoted = ""
                while index < characters.count, characters[index] != "\"" {
                    quoted.append(characters[index])
                    index += 1
                }
                index += 1
                add(literal: quoted)
            case "\\":
                // The next character stands for itself.
                if index < characters.count {
                    add(literal: String(characters[index]))
                    index += 1
                }
            case "_", "*":
                // `_x` leaves the width of x blank and `*x` fills the cell
                // with x: neither is anything to read.
                index += 1
            case "[":
                var bracketed = ""
                while index < characters.count, characters[index] != "]" {
                    bracketed.append(characters[index])
                    index += 1
                }
                index += 1
                let lowered = bracketed.lowercased()
                if lowered.hasPrefix("$") {
                    // `[$€-407]`: a currency sign, then a locale that is not read.
                    let sign = bracketed.dropFirst().prefix { $0 != "-" }
                    if !sign.isEmpty { add(literal: String(sign)) }
                } else if let unit = elapsedUnit(of: lowered) {
                    // The largest unit counts, as Excel has only one.
                    if elapsed == nil { elapsed = unit }
                    dateLetters.append((lowered.first ?? "h", lowered.count))
                } else if let condition = condition(of: bracketed) {
                    section.condition = condition
                }
                // A colour (`[Red]`) or anything else in brackets is not read.
            case "0", "#", "?":
                hasDigits = true
                section.pieces.append(.digit(required: character == "0"))
            case ".":
                section.pieces.append(.decimalPoint)
            case ",":
                section.pieces.append(.comma)
            case "%":
                section.pieces.append(.percent)
            case "/":
                section.pieces.append(.fraction)
            case "@":
                section.pieces.append(.text)
            case "E", "e":
                // `E+` or `E-` after a digit place is scientific notation;
                // any other `e` is itself. (Some locales' date pictures use
                // it for a year, beside an `m` or a `d` that says as much.)
                if hasDigits, index < characters.count, characters[index] == "+" || characters[index] == "-" {
                    index += 1
                    section.pieces.append(.exponent)
                } else {
                    add(literal: String(character))
                }
            case "y", "Y", "m", "M", "d", "D", "h", "H", "s", "S":
                // A run of one date letter: `yyyy`, `mm`, `dddd`.
                let letter = Character(character.lowercased())
                var count = 1
                while index < characters.count, Character(characters[index].lowercased()) == letter {
                    count += 1
                    index += 1
                }
                dateLetters.append((letter, count))
            case "G", "g":
                // The keyword, in any capitals; any other `g` is itself.
                let rest = characters[(index - 1)...].prefix(keyword.count)
                if rest.count == keyword.count, zip(rest, keyword).allSatisfy({ $0.lowercased() == String($1) }) {
                    isGeneral = true
                    index += keyword.count - 1
                } else {
                    add(literal: String(character))
                }
            case "A", "a":
                // `AM/PM` and `A/P` ask for a twelve-hour clock, which the
                // listener's own language decides here; any other `a` is itself.
                let rest = String(characters[(index - 1)...].prefix(5)).uppercased()
                if rest.hasPrefix("AM/PM") {
                    index += 4
                } else if rest.hasPrefix("A/P") {
                    index += 2
                } else {
                    add(literal: String(character))
                }
            default:
                add(literal: String(character))
            }
        }

        if isGeneral {
            // The condition stays; text around the keyword is not read.
            return Section(kind: .general, condition: section.condition)
        }
        if let elapsed {
            section.kind = .elapsed(elapsed, showsSeconds: dateLetters.contains { $0.letter == "s" })
        } else if !dateLetters.isEmpty {
            section.kind = .date(dateParts(of: dateLetters))
        } else if !hasDigits {
            // No digit place: text when the picture has `@`, and else a
            // picture of literals alone (`"n/a"`), which a number is shown by
            // as it stands.
            section.kind = section.pieces.contains(.text) ? .text : .number
        }
        return section
    }

    /// The unit of an elapsed-time bracket's contents (`h`, `hh`, `mm`, `s`),
    /// or nil when the contents are something else.
    private static func elapsedUnit(of lowered: String) -> ElapsedUnit? {
        guard let first = lowered.first, lowered.allSatisfy({ $0 == first }) else { return nil }
        switch first {
        case "h": return .hours
        case "m": return .minutes
        case "s": return .seconds
        default: return nil
        }
    }

    /// The condition a bracket's contents state (`>=100`), or nil.
    private static func condition(of bracketed: String) -> Condition? {
        for comparison in Condition.Comparison.allCases where bracketed.hasPrefix(comparison.rawValue) {
            guard let value = Double(bracketed.dropFirst(comparison.rawValue.count).trimmingCharacters(in: .whitespaces)) else {
                return nil
            }
            return Condition(comparison: comparison, value: value)
        }
        return nil
    }

    /// The parts the date letters of one section show. An `m` is minutes
    /// when it follows an hour or comes before seconds, as in `h:mm` and
    /// `mm:ss`, and a month otherwise.
    private static func dateParts(of letters: [(letter: Character, count: Int)]) -> DateParts {
        var parts = DateParts()
        for (position, entry) in letters.enumerated() {
            switch entry.letter {
            case "y": parts.year = true
            case "d":
                // `d` and `dd` are the day of the month; `ddd` and `dddd` its name.
                if entry.count >= 3 { parts.weekday = true } else { parts.day = true }
            case "h": parts.hour = true
            case "s": parts.second = true
            case "m":
                let followsHour = position > 0 && letters[position - 1].letter == "h"
                let precedesSecond = position + 1 < letters.count && letters[position + 1].letter == "s"
                if followsHour || precedesSecond { parts.minute = true } else { parts.month = true }
            default: break
            }
        }
        return parts
    }
}
