import Foundation

/// How much of one file name's limit a piece of text takes, and the cut that
/// keeps a name within it (B44): the one rule behind a book's package name
/// (`TextMouthPaths.tmbName`) and a downloaded file's (`WebFetcher.fileName`).
///
/// A name has two limits. Apple's file systems (APFS and HFS+) take at most
/// 255 UTF-16 code units, counted in the form Foundation hands them a name:
/// decomposed, as HFS+ stored names, so "é" takes two units (its letter and its
/// accent), a Hangul syllable two or three, and "ǖ", two bytes as written,
/// three. Measured with `FileManager` on macOS 27: 85 "가" (255 bytes, 170
/// units) and 255 "一" (765 bytes, 255 units) were made; 86 "Ǖ" (172 bytes,
/// 258 units) and 256 "一" were refused. TextMouth also keeps a name to 255
/// bytes of UTF-8 as written, the limit of the file systems that count bytes,
/// so a name within both can be made on either kind.
///
/// Whatever its length, a name is refused too when a letter in it carries
/// more combining marks than `mostMarksInARow`, which
/// `droppingMarksAFileNameRefuses()` keeps every run of marks to.
struct FileNameLength: Equatable, Sendable {
    /// Bytes of UTF-8, as the text is written.
    var bytes: Int
    /// UTF-16 code units, once decomposed as Foundation hands a name to the
    /// file system (`decomposedUnits(of:)`).
    var units: Int

    /// The most one file name may take: 255 bytes and 255 units.
    static let limit = FileNameLength(bytes: 255, units: 255)

    /// The most combining marks (scalars of a nonzero canonical combining
    /// class) a file name may hold in a row, counted once decomposed, as the
    /// file system counts them: APFS refuses a letter under more with EILSEQ
    /// ("Illegal byte sequence"), however short the name. Measured
    /// with mkdir on macOS 27: a letter under 31 acute accents was made and
    /// one under 32 refused, as were "ǖ" (two marks of its own) under 30 and
    /// the angstrom sign (one) under 31; a mark of class 0, such as U+FE0F,
    /// starts a new run. Marks with no letter before them, at the very start
    /// of a name, were made up to 32 and refused at 33; they are held to 31
    /// too, so one cap covers every run.
    static let mostMarksInARow = 31

    /// No length at all.
    static let zero = FileNameLength(bytes: 0, units: 0)

    /// A length of `bytes` bytes and `units` units.
    init(bytes: Int, units: Int) {
        self.bytes = bytes
        self.units = units
    }

    /// The length of `text`.
    init(of text: some StringProtocol) {
        self = .zero
        for scalar in text.unicodeScalars {
            add(scalar)
        }
    }

    /// Adds the length of `scalar` to this one.
    mutating func add(_ scalar: Unicode.Scalar) {
        bytes += UTF8.width(scalar)
        units += Self.decomposedUnits(of: scalar)
    }

    /// Whether this length is within `room` in both measures.
    func fits(in room: FileNameLength) -> Bool {
        bytes <= room.bytes && units <= room.units
    }

    /// This length with each measure held to `cap`'s.
    func atMost(_ cap: FileNameLength) -> FileNameLength {
        FileNameLength(bytes: min(bytes, cap.bytes), units: min(units, cap.units))
    }

    /// Half of this length in each measure, rounded down.
    var half: FileNameLength {
        FileNameLength(bytes: bytes / 2, units: units / 2)
    }

    /// The two lengths together.
    static func + (lhs: FileNameLength, rhs: FileNameLength) -> FileNameLength {
        FileNameLength(bytes: lhs.bytes + rhs.bytes, units: lhs.units + rhs.units)
    }

    /// What is left of `lhs` once `rhs` is taken from it.
    static func - (lhs: FileNameLength, rhs: FileNameLength) -> FileNameLength {
        FileNameLength(bytes: lhs.bytes - rhs.bytes, units: lhs.units - rhs.units)
    }

    /// The UTF-16 code units `scalar` takes in a name Foundation hands the file
    /// system: those of its canonical decomposition, or its own where they are
    /// more, since Foundation leaves whole the few characters HFS+ never
    /// decomposed (the compatibility ideograph U+2F800 stays two units, where
    /// its decomposition, U+4E3D, is one).
    private static func decomposedUnits(of scalar: Unicode.Scalar) -> Int {
        max(decomposed(scalar).utf16.count, UTF16.width(scalar))
    }

    /// `scalar`'s canonical decomposition, the form a file system reads it
    /// in. ASCII never decomposes, so it is passed over without the lookup.
    fileprivate static func decomposed(_ scalar: Unicode.Scalar) -> String {
        let alone = String(Character(scalar))
        return scalar.isASCII ? alone : alone.decomposedStringWithCanonicalMapping
    }
}

extension StringProtocol {
    /// The longest run of whole characters this text starts with whose length
    /// (`FileNameLength`) fits in `room`: a letter keeps every mark it carries
    /// or goes with them, so the cut never leaves part of one.
    func fileNamePrefix(within room: FileNameLength) -> String {
        var kept = ""
        var length = FileNameLength.zero
        for character in self {
            for scalar in character.unicodeScalars {
                length.add(scalar)
                // The first scalar past the room ends the cut, so a letter under
                // thousands of marks is never measured to its end.
                guard length.fits(in: room) else { return kept }
            }
            kept.append(character)
        }
        return kept
    }

    /// This text without the combining marks a file name refuses: those past
    /// the most it may hold in a row (`FileNameLength.mostMarksInARow`),
    /// counted decomposed, so a letter keeps its first 31 marks and loses the
    /// rest. Text with no longer run comes back as it was.
    func droppingMarksAFileNameRefuses() -> String {
        var kept = String.UnicodeScalarView()
        // The marks in a row just before the next scalar.
        var run = 0
        scalars: for scalar in unicodeScalars {
            var after = run
            for part in FileNameLength.decomposed(scalar).unicodeScalars {
                after = part.properties.canonicalCombiningClass == .notReordered ? 0 : after + 1
                // A scalar that would lengthen the run too far is left out whole.
                guard after <= FileNameLength.mostMarksInARow else { continue scalars }
            }
            kept.append(scalar)
            run = after
        }
        return String(kept)
    }
}
