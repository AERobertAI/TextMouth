// tar archives (FMT61): one 512-byte header and the records that extend
// the next one, written for TextMouth from IEEE Std 1003.1's ustar and pax
// formats (pax, "ustar Interchange Format" and "pax Interchange Format"),
// the GNU tar manual's "Basic Tar Format" (documentation only), and
// libarchive's tar.5 manual page (BSD-2-Clause) for the old v7 and GNU
// variants and the base-256 numbers past 8 GB.

import Foundation

/// One tar header block (FMT61): ustar's, GNU tar's, or the v7 format's
/// before them, read field by field with its checksum checked.
package struct TarHeader {
    /// The size of every header, and of the blocks a member's bytes fill.
    package static let blockSize = 512

    /// Which header layout the block uses, told by its magic field.
    package enum Format: Equatable {
        /// POSIX ustar ("ustar" and a NUL): a name may continue in the prefix field.
        case ustar
        /// GNU tar's ("ustar  " and a NUL): the prefix field holds times
        /// and old sparse maps instead.
        case gnu
        /// The v7 format before both: no magic.
        case v7
    }

    package let format: Format
    /// The member's name: ustar's prefix and name joined, or the name field.
    package let name: String
    /// The name a link points at.
    package let linkName: String
    /// The size its header field gives.
    package let size: Int64
    /// The type flag, a byte ("0" for a file, "5" for a folder, and so on).
    package let type: UInt8
    /// Whether an old GNU sparse member's map goes on in the blocks after
    /// this header (its `isextended` byte).
    package let sparseMapContinues: Bool

    /// The header in `block`, 512 bytes.
    /// - Throws: `damaged(.header)` for a block whose checksum does not
    ///   match, or a number field that is not one.
    package init(_ block: [UInt8]) throws {
        guard block.count == Self.blockSize, Self.checksumMatches(block) else { throw TarError.damaged(.header) }
        let magic = block[257..<265]
        if magic.starts(with: Array("ustar  \0".utf8)) { // l10n: no (a format's magic)
            format = .gnu
        } else if magic.starts(with: Array("ustar\0".utf8)) { // l10n: no (a format's magic)
            format = .ustar
        } else {
            format = .v7
        }
        let ownName = Self.text(block[0..<100])
        // Star's ustar ends its block with "tar" and a NUL, and keeps two
        // times after a prefix of 131 bytes (tar.5).
        let prefixEnd = block[508..<512].elementsEqual(Array("tar\0".utf8)) ? 476 : 500 // l10n: no (a format's magic)
        let prefix = format == .ustar ? Self.text(block[345..<prefixEnd]) : ""
        name = prefix.isEmpty ? ownName : prefix + "/" + ownName
        size = try Self.number(block[124..<136])
        type = block[156]
        linkName = Self.text(block[157..<257])
        sparseMapContinues = format == .gnu && block[482] != 0
    }

    /// Whether `block` is a header: whatever its format, every header's
    /// checksum covers it, so only a header's block can match one. A first
    /// block that matches is how a tar archive is told from other files.
    package static func isHeader(_ block: some Collection<UInt8>) -> Bool {
        block.count == blockSize && checksumMatches(Array(block))
    }

    /// Whether the checksum field matches the block: the sum of its bytes
    /// with the field itself counted as eight spaces, as unsigned bytes or,
    /// as some old writers summed them, signed ones.
    private static func checksumMatches(_ block: [UInt8]) -> Bool {
        guard let recorded = try? number(block[148..<156]) else { return false }
        var unsigned = 0
        var signed = 0
        for (index, byte) in block.enumerated() {
            let counted = (148..<156).contains(index) ? 0x20 : byte
            unsigned += Int(counted)
            signed += Int(Int8(bitPattern: counted))
        }
        // An all-zero field reads as 0, which no header's sum is.
        return recorded != 0 && (Int64(unsigned) == recorded || Int64(signed) == recorded)
    }

    // MARK: Fields

    /// A text field: its bytes up to the first NUL, as UTF-8, or as Latin-1
    /// when they are not UTF-8, as an old archive's names may be.
    package static func text(_ field: ArraySlice<UInt8>) -> String {
        let bytes = field.prefix { $0 != 0 }
        return String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    /// A number field: octal digits, after any spaces and before a space or
    /// a NUL; or, when the field's first byte has its high bit set, a
    /// big-endian two's-complement number in the rest of its bits (base
    /// 256, tar.5's "binary numbers"), which GNU tar and star write for a
    /// size past 8 GB. No size or checksum is negative.
    /// - Throws: `damaged(.header)` for anything else, a negative number, or
    ///   one past `Int64.max`.
    package static func number(_ field: ArraySlice<UInt8>) throws -> Int64 {
        guard let first = field.first else { return 0 }
        if first & 0x80 != 0 {
            // Bit 6 of the first byte is the sign.
            guard first & 0x40 == 0 else { throw TarError.damaged(.header) }
            var value = Int64(first & 0x3F)
            for byte in field.dropFirst() {
                guard value <= Int64.max >> 8 else { throw TarError.damaged(.header) }
                value = value << 8 | Int64(byte)
            }
            return value
        }
        var value: Int64 = 0
        var rest = field.drop { $0 == 0x20 }
        // At most twelve octal digits: never past 2^36.
        while let digit = rest.first, (0x30...0x37).contains(digit) {
            value = value * 8 + Int64(digit - 0x30)
            rest = rest.dropFirst()
        }
        guard rest.allSatisfy({ $0 == 0x20 || $0 == 0 }) else { throw TarError.damaged(.header) }
        return value
    }
}

// MARK: - What Extends the Next Header

/// What the extension headers before a member say of it (FMT61): a pax
/// extended header's records (POSIX pax, "pax Extended Header"), and GNU
/// tar's long name and long link name. Each overrides the field of the
/// member's own header it names; a pax global header's records are passed
/// over, as nothing a reader needs is in them.
package struct TarExtensions {
    /// The member's name, link name, and size, where an extension gives them.
    package var name: String?
    package var linkName: String?
    package var size: Int64?
    /// Whether a pax record says the member is a GNU sparse file, whose
    /// bytes are a map and pieces rather than the file.
    package var isSparse = false
    /// Whether a pax extended header came before the member, so that it is
    /// a pax archive's, whose hard links may carry bytes (POSIX pax).
    package var isPax = false

    /// Takes the records of a pax extended header, `data`, in the format's
    /// form: "length key=value" and a newline, the length counting the
    /// whole record in decimal. Only `path`, `linkpath`, `size`, and the
    /// `GNU.sparse.` keys are read; an empty value removes the field's
    /// override, as the format says.
    /// - Throws: `damaged(.extendedHeader)` for a record that is not one,
    ///   or a size that is not a number.
    package mutating func takePaxRecords(_ data: [UInt8]) throws {
        isPax = true
        var rest = data[...]
        // What follows the last record, padding some writers leave, is NULs.
        while let first = rest.first, first != 0 {
            // The length, the space after it, and the newline that ends the record.
            let digits = rest.prefix { (0x30...0x39).contains($0) }
            guard (1...9).contains(digits.count), let length = Int(String(decoding: digits, as: UTF8.self)) else {
                throw TarError.damaged(.extendedHeader)
            }
            let start = rest.startIndex
            let head = digits.count + 1
            guard length > head, length <= rest.count, rest[start + digits.count] == 0x20, rest[start + length - 1] == 0x0A else {
                throw TarError.damaged(.extendedHeader)
            }
            let record = rest[(start + head)..<(start + length - 1)]
            rest = rest.dropFirst(length)
            guard let equals = record.firstIndex(of: 0x3D) else { throw TarError.damaged(.extendedHeader) }
            try take(key: TarHeader.text(record[..<equals]), value: record[(equals + 1)...])
        }
    }

    /// Takes one pax record.
    private mutating func take(key: String, value: ArraySlice<UInt8>) throws {
        // A pax value is UTF-8; a NUL ends a name's bytes, as in a header.
        let text = TarHeader.text(value)
        switch key {
        case "path": // l10n: no (a pax keyword)
            name = text.isEmpty ? nil : text
        case "linkpath": // l10n: no (a pax keyword)
            linkName = text.isEmpty ? nil : text
        case "size": // l10n: no (a pax keyword)
            guard !text.isEmpty else {
                size = nil
                return
            }
            guard text.utf8.count <= 19, text.utf8.allSatisfy({ (0x30...0x39).contains($0) }), let value = Int64(text) else {
                throw TarError.damaged(.extendedHeader)
            }
            size = value
        default:
            if key.hasPrefix("GNU.sparse.") { isSparse = true } // l10n: no (a pax keyword)
        }
    }

    /// Takes a GNU long name's or long link name's data: the name, ended
    /// by a NUL.
    package static func longName(_ data: [UInt8]) throws -> String {
        let name = TarHeader.text(data[...])
        guard !name.isEmpty else { throw TarError.damaged(.extendedHeader) }
        return name
    }
}
