import Foundation

// MARK: - Unicode Without a Byte-Order Mark

extension TextFileDecoder {
    /// `data` read in the UTF-16 or UTF-32 `encoding`, or nil when its bytes
    /// are not valid in it. Foundation silently drops the bytes of an
    /// incomplete code unit at the end, so a length that is not a whole
    /// number of code units is refused here first.
    static func unicodeText(_ data: Data, as encoding: String.Encoding) -> String? {
        let codeUnitSize = (encoding == .utf32LittleEndian || encoding == .utf32BigEndian) ? 4 : 2
        guard data.count.isMultiple(of: codeUnitSize) else { return nil }
        return String(data: data, encoding: encoding)
    }

    /// The byte order of UTF-16 text written without a byte-order mark, or
    /// nil when the bytes do not show one.
    ///
    /// Text in a Latin script keeps most of its characters below U+0100, so
    /// most of its 16-bit code units have a zero high byte, while a zero low
    /// byte (U+0000, or a character such as U+0100 or U+4E00) is rare. The
    /// bytes are therefore taken to be UTF-16 in one byte order when their
    /// length is even, more than half the code units in that order have a
    /// zero high byte, and none has a zero low byte. Text in UTF-8 or a
    /// single-byte encoding holds a zero byte only by accident, never at
    /// every other position. Unmarked UTF-16 in another script has too few
    /// zero bytes to recognize and is decoded like any other bytes, which is
    /// why a byte-order mark is the dependable way to write UTF-16.
    package static func unmarkedUTF16Encoding(of data: Data) -> String.Encoding? {
        guard data.count >= 2, data.count.isMultiple(of: 2) else { return nil }
        // Every file without a mark is scanned, so the raw bytes are read
        // directly rather than through Data's slower subscript.
        return data.withUnsafeBytes { bytes -> String.Encoding? in
            // How many code units have a zero first byte, and a zero second byte.
            var zeroFirstBytes = 0
            var zeroSecondBytes = 0
            for index in stride(from: 0, to: bytes.count, by: 2) {
                if bytes[index] == 0 { zeroFirstBytes += 1 }
                if bytes[index + 1] == 0 { zeroSecondBytes += 1 }
                // Zero bytes on both sides of the units rule out both orders.
                if zeroFirstBytes > 0 && zeroSecondBytes > 0 { return nil }
            }
            let codeUnits = bytes.count / 2
            // Little-endian code units keep their high byte second.
            if zeroFirstBytes == 0 && zeroSecondBytes * 2 > codeUnits {
                return .utf16LittleEndian
            }
            // Big-endian code units keep their high byte first.
            if zeroSecondBytes == 0 && zeroFirstBytes * 2 > codeUnits {
                return .utf16BigEndian
            }
            return nil
        }
    }

    // MARK: Unmarked Unicode

    /// UTF-16 or UTF-32 text written without a byte-order mark, read: the
    /// text and its encoding, or nil when the bytes do not show either.
    ///
    /// Six rules look for it, each of which names the byte order from the
    /// structure of the bytes alone. They run in this order, and the first
    /// that names an encoding decides, so a later rule only claims what the
    /// earlier ones left:
    /// 1. UTF-16 in a Latin script (`unmarkedUTF16Encoding(of:)`), the rule
    ///    that has always been here.
    /// 2. UTF-32 (`unmarkedUTF32Encoding(of:)`).
    /// 3. UTF-16 in an alphabet (`UTF16ByteStatistics.isAlphabetic(_:)`).
    /// 4. UTF-16 in any other script with enough spaces, digits, or line ends
    ///    among Chinese, Japanese, or Korean characters
    ///    (`UTF16ByteStatistics.isAnchoredByZeros(_:)`).
    /// 5. UTF-16 in a script of India or near it
    ///    (`UTF16ByteStatistics.isOfIndia(_:)`).
    /// 6. A short Chinese, Japanese, or Korean text
    ///    (`UTF16ByteStatistics.isShortEastAsian(_:in:)`).
    ///
    /// The text rules 2 to 6 give must also read as text
    /// (`isPlausibleText(_:)`): no control character, noncharacter, or
    /// private-use character, no character in a plane that holds none, and
    /// no unpaired surrogate, which bytes of another kind, read as UTF-16,
    /// almost always hold. Rule 1's text is taken as it is, as it always was.
    ///
    /// Not every unmarked UTF-16 can be told. A few Chinese, Japanese, or
    /// Korean characters with no space, line end, or punctuation read in the
    /// same bytes as text in Shift JIS, GBK, or EUC read two bytes at a time,
    /// and a word of Bengali or Kannada with no space in the bytes of text in
    /// an 8-bit encoding. Such files are left to the steps after this one,
    /// where a missed recognition costs less than a wrong one.
    /// - Parameter latinOnly: whether to ask rule 1 alone, as every read did
    ///   before rules 2 to 6: the read of a book that recorded its encoding,
    ///   which the new rules must not overrule, and of a file that is no book
    ///   (`Evidence.legacy`).
    package static func unmarkedUnicode(in data: Data, latinOnly: Bool = false) -> (text: String, encoding: String.Encoding)? {
        // Rule 1.
        if let latin = unmarkedUTF16Encoding(of: data), let text = unicodeText(data, as: latin) {
            return (text, latin)
        }
        guard !latinOnly else { return nil }
        // Rules 2 to 6, each only when the text it gives reads as text; one whose
        // text does not (a UTF-16 column of single characters read as UTF-32
        // reaches planes no text does) leaves the bytes to the rule after it.
        // Each later rule only claims what those before it left, so none of
        // them can change a reading the ones before it give.
        let statistics = UTF16ByteStatistics(data)
        let candidates: [() -> String.Encoding?] = [
            { unmarkedUTF32Encoding(of: data) },
            { statistics?.onlyOrder(where: { UTF16ByteStatistics.isAlphabetic($0) || UTF16ByteStatistics.isAnchoredByZeros($0) }) },
            { statistics?.onlyOrder(where: UTF16ByteStatistics.isOfIndia) },
            { statistics?.onlyOrder(where: { UTF16ByteStatistics.isShortEastAsian($0, in: data) }) },
        ]
        for candidate in candidates {
            if let encoding = candidate(), let text = unicodeText(data, as: encoding), isPlausibleText(text) {
                return (text, encoding)
            }
        }
        return nil
    }

    /// The byte order of UTF-32 text written without a mark, or nil when the
    /// bytes do not show one. The length must be a whole number of at least
    /// two code units, and every code unit must have its top byte zero and
    /// the byte below it no more than 0x10, since no code point is beyond
    /// U+10FFFF: in one byte order and not the other, and not all of them
    /// zero. Text in UTF-8 or a single- or double-byte encoding never holds
    /// a zero byte at every fourth position, and almost never a zero byte at
    /// all; UTF-16 holds them only in a column of single characters, one to a
    /// line, which reads as code points no text has. (Whether the code points
    /// read as text is for `unmarkedUnicode(in:)` to ask.)
    package static func unmarkedUTF32Encoding(of data: Data) -> String.Encoding? {
        guard data.count >= 8, data.count.isMultiple(of: 4) else { return nil }
        return data.withUnsafeBytes { bytes -> String.Encoding? in
            // Whether each byte order can hold every unit so far, and whether any unit is not zero.
            var littleEndianFits = true
            var bigEndianFits = true
            var anyNonZeroUnit = false
            for index in stride(from: 0, to: bytes.count, by: 4) {
                if bytes[index + 3] != 0 || bytes[index + 2] > 0x10 { littleEndianFits = false }
                if bytes[index] != 0 || bytes[index + 1] > 0x10 { bigEndianFits = false }
                // Neither byte order can hold the units: not UTF-32, and the usual case, at the first unit.
                if !littleEndianFits && !bigEndianFits { return nil }
                if bytes[index] != 0 || bytes[index + 1] != 0 || bytes[index + 2] != 0 || bytes[index + 3] != 0 {
                    anyNonZeroUnit = true
                }
            }
            // Both orders fit only when every unit is zero.
            guard anyNonZeroUnit, littleEndianFits != bigEndianFits else { return nil }
            return littleEndianFits ? .utf32LittleEndian : .utf32BigEndian
        }
    }

    /// Whether `text`, read from bytes that were taken for Unicode text by
    /// their structure, reads as text: it is not empty, and every character
    /// is a printable one, a tab, a line ending, or a form feed. A control
    /// character (other than those), a noncharacter, a private-use
    /// character, and the replacement character are what bytes of some other
    /// kind read as UTF-16 or UTF-32 produce, and the first of them refuses
    /// the reading. So does a character in planes 4 to 13, which hold
    /// nothing yet: they are what a UTF-16 column of single characters, one to
    /// a line, reads as UTF-32.
    private static func isPlausibleText(_ text: String) -> Bool {
        !text.unicodeScalars.isEmpty && text.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x09, 0x0A, 0x0C, 0x0D:
                return true
            case 0x00...0x1F, 0x7F...0x9F, 0xE000...0xF8FF, 0xFDD0...0xFDEF, 0xFFFD, 0x40000...0xDFFFF, 0xF0000...0x10FFFF:
                return false
            default:
                // U+FFFE and U+FFFF, and the last two code points of every plane.
                return scalar.value & 0xFFFE != 0xFFFE
            }
        }
    }

    /// Counts of the bytes of 16-bit code units, taken in each byte order,
    /// from which `unmarkedUnicode(in:latinOnly:)` judges UTF-16 that
    /// has no mark and is not in a Latin script. One pass over the bytes
    /// fills both orders.
    private struct UTF16ByteStatistics {
        /// What one byte order shows of the code units.
        struct Order {
            /// How many code units have each value as their high byte.
            var highByteCounts = [Int](repeating: 0, count: 256)
            /// How many code units have a zero low byte.
            var zeroLowBytes = 0
            /// How many code units have a nonzero high byte.
            var nonZeroHighBytes = 0
            /// How many of those have a low byte of 0x80 or more.
            var nonZeroHighBytesWithHighBitLow = 0
            /// How many code units have a zero high byte and a low byte that is
            /// ASCII text (tab, line feed, carriage return, or 0x20 to 0x7E): the
            /// anchors of rules 4 to 6, a space, a digit, or a line ending.
            var asciiTextUnits = 0
            /// How many of those are spaces.
            var spaceUnits = 0
            /// Units containing a control byte other than text separators.
            var unitsWithControlBytes = 0
            /// Tamil consonants followed by a vowel sign or pulli. Their
            /// shared high byte alone could just be a vertical tab.
            var markedTamilConsonants = 0
            private var followsTamilConsonant = false
            /// How many of the units with a nonzero high byte are Hangul, and
            /// how many are Han or kana (`eastAsianKind(of:)`).
            var hangulUnits = 0
            var hanOrKanaUnits = 0
            /// U+3002 supplies both a control byte and a familiar ending
            /// for a short Chinese or Japanese sentence.
            var endsInIdeographicFullStop = false
            /// How many of the units with a nonzero high byte are no East Asian
            /// character or punctuation.
            var otherUnits = 0

            /// Add the code unit whose bytes are `high` and `low`.
            mutating func add(high: UInt8, low: UInt8) {
                highByteCounts[Int(high)] += 1
                if low == 0 { zeroLowBytes += 1 }
                if high == 0, low == 0x09 || low == 0x0A || low == 0x0D || (0x20...0x7E).contains(low) {
                    asciiTextUnits += 1
                    if low == 0x20 { spaceUnits += 1 }
                }
                if Self.isControlByte(high) || Self.isControlByte(low) { unitsWithControlBytes += 1 }
                if followsTamilConsonant, high == 0x0B, (0xBE...0xCD).contains(low) {
                    markedTamilConsonants += 1
                }
                followsTamilConsonant = high == 0x0B && (0x95...0xB9).contains(low)
                endsInIdeographicFullStop = high == 0x30 && low == 0x02
                if high != 0 {
                    nonZeroHighBytes += 1
                    if low >= 0x80 { nonZeroHighBytesWithHighBitLow += 1 }
                    // One unrelated character rules out this order for rule
                    // 6. Stop classifying there on ordinary text files.
                    guard otherUnits == 0 else { return }
                    switch Self.eastAsianKind(of: UInt16(high) << 8 | UInt16(low)) {
                    case .hangul: hangulUnits += 1
                    case .hanOrKana: hanOrKanaUnits += 1
                    case .punctuation: break
                    case nil: otherUnits += 1
                    }
                }
            }

            /// Exclude padding, all ASCII whitespace (including vertical
            /// tab, a line ending in PlainTextLines), DOS EOF and escape.
            private static func isControlByte(_ byte: UInt8) -> Bool {
                switch byte {
                case 0x01...0x08, 0x0E...0x19, 0x1C...0x1F: return true
                default: return false
                }
            }

            /// The kinds of character East Asian writing is made of.
            private enum EastAsianKind { case hangul, hanOrKana, punctuation }

            /// What kind of East Asian character `unit` is, or nil for any
            /// other. Surrogates (Han beyond the first plane) count as other.
            private static func eastAsianKind(of unit: UInt16) -> EastAsianKind? {
                switch unit {
                case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F: return .hangul
                case 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF: return .hanOrKana
                // Dashes, quotation marks, and ellipsis, CJK punctuation, and full-width forms.
                case 0x2013...0x2026, 0x3000...0x303F, 0xFF00...0xFFEF: return .punctuation
                default: return nil
                }
            }
        }

        /// The code units read little-endian (high byte second).
        let littleEndian: Order
        /// The code units read big-endian (high byte first).
        let bigEndian: Order

        /// The fewest code units with a nonzero high byte that can show a
        /// rule: fewer is too little text to tell from chance.
        static let minimumNonZeroHighBytes = 8
        /// The fewest anchors rule 4 asks for (`asciiTextUnits`). At 4, one
        /// accented Latin 1 sample with four NULs put in it at random read as
        /// UTF-16 in 3 of 81,000 windows; at 8, none did.
        static let minimumAnchors = 8
        /// The high bytes of the scripts of India and near them: Devanagari and
        /// Bengali (U+09xx), Gurmukhi and Gujarati, Oriya and Tamil, Telugu and
        /// Kannada, Malayalam and Sinhala, Thai and Lao, Tibetan, Myanmar, and
        /// Khmer (U+17xx).
        static let indicHighBytes = [0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x17]
        /// The fewest supporting code units that rules 5 and 6 ask for.
        static let minimumProof = 2
        /// The fewest code units with a nonzero high byte of rule 6.
        static let minimumShortEastAsianUnits = 4
        /// The high bytes of the alphabets whose letters share one: Greek
        /// (U+03xx), Cyrillic (U+04xx), Armenian and Hebrew (U+05xx), and
        /// Arabic (U+06xx). The tab, line feed, and carriage return are 0x09,
        /// 0x0A, and 0x0D, so the scripts at U+09xx to U+0Dxx are left out:
        /// a list of single characters, one to a line, would read as them.
        static let alphabetHighBytes: ClosedRange<Int> = 0x03...0x06

        /// The statistics of `data`, or nil when its length is odd or too
        /// short to hold `minimumShortEastAsianUnits` code units, the fewest
        /// any rule asks for.
        init?(_ data: Data) {
            guard data.count.isMultiple(of: 2), data.count >= 2 * Self.minimumShortEastAsianUnits else { return nil }
            var little = Order()
            var big = Order()
            data.withUnsafeBytes { bytes in
                for index in stride(from: 0, to: bytes.count, by: 2) {
                    // The unit's two bytes, as a little-endian (low byte first)
                    // and a big-endian (high byte first) reading take them.
                    little.add(high: bytes[index + 1], low: bytes[index])
                    big.add(high: bytes[index], low: bytes[index + 1])
                }
            }
            littleEndian = little
            bigEndian = big
        }

        /// The byte order whose units `shows` accepts, when exactly one does.
        func onlyOrder(where shows: (Order) -> Bool) -> String.Encoding? {
            switch (shows(littleEndian), shows(bigEndian)) {
            case (true, false): return .utf16LittleEndian
            case (false, true): return .utf16BigEndian
            default: return nil
            }
        }

        /// Whether the units show UTF-16 in a script of India or near it: at
        /// least `minimumNonZeroHighBytes` of them have a nonzero high byte,
        /// 85% of those share one high byte of `indicHighBytes`, and the zero
        /// high bytes are those of ASCII text. The tab and line separators
        /// are among the high bytes, so a list of single characters, one to
        /// a line, would fit. Require at least `minimumProof` units with a control
        /// byte, with a space (a zero byte beside 0x20), or with a Tamil
        /// sign after a consonant.
        static func isOfIndia(_ order: Order) -> Bool {
            guard order.nonZeroHighBytes >= minimumNonZeroHighBytes,
                  order.asciiTextUnits * 10 >= order.highByteCounts[0] * 9,
                  max(order.unitsWithControlBytes, order.spaceUnits, order.markedTamilConsonants) >= minimumProof else { return false }
            let shared = indicHighBytes.map { order.highByteCounts[$0] }.max() ?? 0
            return shared * 100 >= order.nonZeroHighBytes * 85
        }

        /// Whether the units show a short Chinese, Japanese, or Korean text,
        /// which has too few anchors for rule 4: every unit with a nonzero high
        /// byte is East Asian, and none mixes Hangul with Han or kana (as GBK
        /// or EUC read two bytes at a time would), and the bytes are not 8-bit
        /// text. Two things prove that: control bytes (half of the punctuation
        /// marks and an eighth of the characters have one), which 8-bit text
        /// lacks; or else at least `minimumProof` anchors, when the bytes with
        /// their NULs left out are no UTF-8 or double-byte text, as they are
        /// in a text file that a few stray NULs damaged.
        static func isShortEastAsian(_ order: Order, in data: Data) -> Bool {
            guard order.nonZeroHighBytes >= minimumShortEastAsianUnits,
                  order.otherUnits == 0,
                  order.hangulUnits == 0 || order.hanOrKanaUnits == 0,
                  order.asciiTextUnits == order.highByteCounts[0] else { return false }
            if order.unitsWithControlBytes >= minimumProof { return true }
            // A single U+3002 can be the only control byte, as in 日本語です。
            // Require four letters and at least one non-ASCII byte as well,
            // so an ASCII record ending in a zero digit and STX cannot win.
            if order.endsInIdeographicFullStop, order.hanOrKanaUnits >= minimumShortEastAsianUnits,
               order.nonZeroHighBytesWithHighBitLow > 0 { return true }
            // The bound on zero low bytes of rule 4, and twice its share of low
            // bytes above ASCII, since so little text proves little: half of
            // East Asian characters have one, and Latin text with stray NULs
            // seldom does.
            return order.asciiTextUnits >= minimumProof
                && order.zeroLowBytes * 4 <= order.highByteCounts[0]
                && order.nonZeroHighBytesWithHighBitLow * 100 >= order.nonZeroHighBytes * 30
                && !isTextWithStrayNULs(data)
        }

        /// Whether `data` without its NUL bytes is valid UTF-8 or valid in one
        /// of the double-byte encodings TextMouth reads.
        private static func isTextWithStrayNULs(_ data: Data) -> Bool {
            let stripped = Data(data.filter { $0 != 0 })
            if String(data: stripped, encoding: .utf8) != nil { return true }
            return TextEncodingByteGrammar.grammarsByIdentifier.contains { $0.grammar.admits(stripped) }
        }

        /// Whether the units show UTF-16 in an alphabet: at least
        /// `minimumNonZeroHighBytes` of them have a nonzero high byte, and
        /// at least 85% of those share one high byte of
        /// `alphabetHighBytes`. Ordinary text has no ETX, EOT, ENQ, or ACK
        /// in it, whichever way its bytes pair, and the share leaves room for
        /// the punctuation among the letters (a dash, a quotation mark).
        static func isAlphabetic(_ order: Order) -> Bool {
            guard order.nonZeroHighBytes >= minimumNonZeroHighBytes else { return false }
            let shared = alphabetHighBytes.map { order.highByteCounts[$0] }.max() ?? 0
            return shared * 100 >= order.nonZeroHighBytes * 85
        }

        /// Whether the units show UTF-16 in some other script by the zeros
        /// of its ASCII characters: at least 8 code units have a zero high
        /// byte and a low byte that is ASCII text (`asciiTextUnits`: a space,
        /// a digit, a line ending), and those are at least 90% of all the
        /// units with a zero high byte, so a few stray NUL bytes in a UTF-8 or
        /// 8-bit text, which make zero-high units of any low byte, show
        /// nothing; at most one unit in four of the zero-high units has a zero
        /// low byte (the characters 一, 가, and a blank braille cell do; read
        /// in the other byte order, the zeros of the ASCII characters are all
        /// low bytes); and at least 15% of the units with a nonzero high byte
        /// have a low byte of 0x80 or more, as Chinese, Japanese, and Korean
        /// characters do, and ASCII text, with or without the zeros a
        /// fixed-width export pads it with, never does. Text in UTF-8 or any
        /// 8-bit encoding holds no zero byte at all, but a stray few are
        /// tolerated (`testStrayNULsDoNotTurnTextIntoUnmarkedUnicode`).
        static func isAnchoredByZeros(_ order: Order) -> Bool {
            let zeroHighBytes = order.highByteCounts[0]
            return order.nonZeroHighBytes >= minimumNonZeroHighBytes
                && order.asciiTextUnits >= minimumAnchors
                && order.asciiTextUnits * 10 >= zeroHighBytes * 9
                && order.zeroLowBytes * 4 <= zeroHighBytes
                && order.nonZeroHighBytesWithHighBitLow * 100 >= order.nonZeroHighBytes * 15
        }
    }
}
