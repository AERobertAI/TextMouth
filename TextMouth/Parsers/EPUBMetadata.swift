import Foundation
import TextMouthBase

/// Editable and read-only EPUB metadata
package struct EPUBMetadata {
    // Editable fields
    package var title: String
    package var author: String
    package var publisher: String
    package var publicationDate: String
    /// The book's series, its number there, who narrates it, and the
    /// complete credits when it has several authors (FR110, FR114, B390).
    package var details: NamedDetails
    /// The series a save writes into the file (FU100); nil leaves the file's
    /// as it is, as when nothing has said which series the book is in.
    package var seriesToWrite: EPUBSeries? = nil
    /// Only write an extended field once the row has an edit for it. In
    /// particular, an absent list on a legacy row means nothing was read.
    package enum Field: String, Sendable {
        case author, narrator, language, isbn, translators, bookDescription, subjects, editors, contributors
    }
    package var fieldsToWrite: Set<Field> = []

    package var language: String
    package var isbn: String

    // Read-only fields
    package var identifier: String
    package var epubVersion: String
    /// Whether the package names a Media Overlay for any of its documents,
    /// so that the book may be the publisher's narration of its text (FMT46).
    package var hasMediaOverlays: Bool

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(
        title: String,
        author: String,
        publisher: String,
        publicationDate: String,
        isbn: String,
        language: String,
        identifier: String,
        epubVersion: String,
        hasMediaOverlays: Bool = false,
        details: NamedDetails = NamedDetails()
    ) {
        self.title = title
        self.author = author
        self.publisher = publisher
        self.publicationDate = publicationDate
        self.isbn = isbn
        self.language = language
        self.identifier = identifier
        self.epubVersion = epubVersion
        self.hasMediaOverlays = hasMediaOverlays
        self.details = details
    }
}

/// The editor can still save to the library when the file cannot express
/// the edit without changing another field.
package enum EPUBDetailConflict: String, Error, Equatable, NamedCase {
    case identifier
    case otherDetails
}

/// Recognizes and normalizes an ISBN-10 or ISBN-13 (B179): strips surrounding
/// white space, a leading prefix (`urn:isbn:`, `ISBN`, `ISBN-10:`, `ISBN-13:`
/// in any letter case), and hyphens or spaces of any kind; checks ASCII digits
/// and the check digit; rejects placeholder runs of one repeated digit; and
/// converts a valid ISBN-10 to its ISBN-13.
package enum ISBN {
    /// The canonical 13-digit ISBN-13 for `raw`, or nil if `raw` is not a
    /// valid, non-placeholder ISBN-10 or ISBN-13.
    package static func canonical(_ raw: String) -> String? {
        guard let digits = strippedDigits(of: raw), !isRepeatedDigit(digits) else { return nil }
        return canonicalFromDigits(digits)
    }

    /// `raw` as the publisher wrote it, without surrounding white space or a
    /// leading `urn:isbn:` or `ISBN` prefix, when `raw` is a valid,
    /// non-placeholder ISBN-10 or ISBN-13; nil otherwise.
    package static func displayValue(of raw: String) -> String? {
        let withoutPrefix = strippingPrefix(from: raw)
        guard let digits = strippedDigits(of: withoutPrefix),
              !isRepeatedDigit(digits),
              canonicalFromDigits(digits) != nil
        else { return nil }
        return withoutPrefix
    }

    /// Whether `raw` is a placeholder number made of zeros only or one ASCII
    /// digit repeated (after removing any prefix, spaces, and hyphens), which
    /// names no book and must never match in Find Duplicate Books.
    package static func isPlaceholder(_ raw: String) -> Bool {
        guard let digits = strippedDigits(of: raw) else { return false }
        return isRepeatedDigit(digits)
    }

    /// `raw` with surrounding white space and any leading `urn:isbn:`,
    /// `ISBN-13:`, `ISBN-10:`, `ISBN:`, or `ISBN` prefix (in any letter case)
    /// removed, leaving the publisher's own punctuation intact.
    package static func strippingPrefix(from raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if lower.hasPrefix("urn:isbn:") {
            text = String(text.dropFirst(9)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if lower.hasPrefix("isbn") {
            var rest = text.dropFirst(4)
            let restLower = rest.lowercased()
            // Remove an optional "-13" or "-10" tag (with any dash), or "13:"/"10:"
            // after spaces, then an optional colon and white space.
            if let first = rest.first, first.unicodeScalars.allSatisfy({ $0.properties.isDash }),
               restLower.dropFirst().hasPrefix("13") || restLower.dropFirst().hasPrefix("10") {
                rest = rest.dropFirst(3)
            }
            rest = rest.drop(while: { $0.unicodeScalars.allSatisfy(\.properties.isWhitespace) })
            if rest.lowercased().hasPrefix("13:") || rest.lowercased().hasPrefix("10:") {
                rest = rest.dropFirst(3)
            } else if rest.first == ":" {
                rest = rest.dropFirst()
            }
            text = String(rest).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    /// ASCII digit values (0–9, or 10 for X/x) of `raw` after removing any
    /// prefix, spaces of any kind, and hyphens or dashes of any kind; nil if
    /// empty or if any non-ASCII or unrecognized scalar appears.
    private static func strippedDigits(of raw: String) -> [UInt8]? {
        let withoutPrefix = strippingPrefix(from: raw)
        var digits: [UInt8] = []
        digits.reserveCapacity(13)
        for scalar in withoutPrefix.unicodeScalars {
            if scalar.properties.isWhitespace || scalar.properties.isDash || scalar == "\u{00AD}" {
                continue
            }
            if scalar.value >= 0x30 && scalar.value <= 0x39 {
                digits.append(UInt8(scalar.value - 0x30))
            } else if scalar == "X" || scalar == "x" {
                digits.append(10)
            } else {
                return nil
            }
        }
        return digits.isEmpty ? nil : digits
    }

    /// Whether `digits` consists solely of one repeated ASCII digit (0–9),
    /// such as all zeros or all ones.
    private static func isRepeatedDigit(_ digits: [UInt8]) -> Bool {
        guard let first = digits.first, first <= 9 else { return false }
        return digits.allSatisfy { $0 == first }
    }

    /// Validates `digits` (0–9, or 10 for X) as an ISBN-10 or ISBN-13 and
    /// returns its canonical 13-digit ISBN-13 string, or nil if invalid.
    private static func canonicalFromDigits(_ digits: [UInt8]) -> String? {
        if digits.count == 10 {
            // Only the 10th position may be X (value 10).
            guard digits.prefix(9).allSatisfy({ $0 <= 9 }) else { return nil }
            let sum = digits.enumerated().reduce(0) { $0 + Int($1.element) * (10 - $1.offset) }
            guard sum % 11 == 0 else { return nil }
            // Convert ISBN-10 to ISBN-13: 978 + first 9 digits + ISBN-13 check digit.
            let body12: [UInt8] = [9, 7, 8] + digits.prefix(9)
            let checkSum = body12.enumerated().reduce(0) { $0 + Int($1.element) * ($1.offset.isMultiple(of: 2) ? 1 : 3) }
            let check = UInt8((10 - (checkSum % 10)) % 10)
            return String((body12 + [check]).map { Character(UnicodeScalar($0 + 0x30)) })
        }
        if digits.count == 13 {
            // ISBN-13 must use only ASCII digits 0–9 and start with 978 or 979.
            guard digits.allSatisfy({ $0 <= 9 }),
                  digits[0] == 9, digits[1] == 7, digits[2] == 8 || digits[2] == 9
            else { return nil }
            let sum = digits.enumerated().reduce(0) { $0 + Int($1.element) * ($1.offset.isMultiple(of: 2) ? 1 : 3) }
            guard sum % 10 == 0 else { return nil }
            return String(digits.map { Character(UnicodeScalar($0 + 0x30)) })
        }
        return nil
    }
}
