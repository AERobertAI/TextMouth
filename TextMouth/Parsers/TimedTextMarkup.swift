import Foundation

// MARK: - Timestamps (FMT23)

/// The timestamps of WebVTT and SubRip cues (FMT23): `[H:]M:S` and a
/// fraction of a second, as both formats write them and as the tools that
/// make them bend them. The two readers share this one grammar, so a time
/// reads alike in either format.
///
/// - Two or three fields separated by colons, every one of ASCII digits
///   alone: no sign, no space.
/// - With three, the hours (1 to 3 digits, any value) and the minutes (1 or
///   2 digits, 0 to 59). With two, the minutes alone (1 to 4 digits, any
///   value, since some tools write "75:00.000").
/// - Last, the seconds (1 or 2 digits, 0 to 59), then optionally a "." or a
///   "," and a fraction of one or more digits, whose first three count as
///   thousandths: "5" is 500 milliseconds, "05" is 50, "005" and "0059"
///   are 5. Without a fraction the time is a whole second.
///
/// Anything else (an empty field, a fourth field, a letter, 60 seconds) is
/// no timestamp. The bounded digit counts keep every time under 1,000
/// hours, far from overflow.
package enum TimedTextTimestamp {
    /// The milliseconds `text` names, or nil when it is not a timestamp.
    package static func milliseconds(_ text: Substring) -> Int? {
        milliseconds(utf8: text.utf8)
    }

    /// The milliseconds the UTF-8 bytes `bytes` name, or nil when they are
    /// not a timestamp: `milliseconds(_:)` for the readers, which hold a
    /// file's lines as bytes.
    package static func milliseconds(utf8 bytes: some Collection<UInt8>) -> Int? {
        // At most four pieces are made, however many colons the text holds:
        // a fourth refuses it anyway.
        let fields = bytes.split(separator: TimedTextMarkup.Byte.colon, maxSplits: 3, omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count), let secondsField = fields.last,
              let seconds = secondsAndMilliseconds(of: secondsField) else { return nil }
        let hours: Int
        let minutes: Int
        if fields.count == 3 {
            guard let readHours = number(fields[0], digitCounts: 1...3),
                  let readMinutes = number(fields[1], digitCounts: 1...2), readMinutes < 60 else { return nil }
            (hours, minutes) = (readHours, readMinutes)
        } else {
            guard let readMinutes = number(fields[0], digitCounts: 1...4) else { return nil }
            (hours, minutes) = (0, readMinutes)
        }
        return ((hours * 60 + minutes) * 60 + seconds.whole) * 1_000 + seconds.milliseconds
    }

    /// The last field of a timestamp, `S`, `S.f`, or `S,f`, read as whole
    /// seconds and the thousandths of its fraction; nil when it does not
    /// read.
    private static func secondsAndMilliseconds(
        of field: some Collection<UInt8>
    ) -> (whole: Int, milliseconds: Int)? {
        let secondsDigits = field.prefix(while: TimedTextMarkup.Byte.isDigit)
        guard let whole = number(secondsDigits, digitCounts: 1...2), whole < 60 else { return nil }
        let rest = field[secondsDigits.endIndex...]
        guard let separator = rest.first else { return (whole, 0) }
        let fraction = rest.dropFirst()
        guard separator == TimedTextMarkup.Byte.period || separator == TimedTextMarkup.Byte.comma,
              !fraction.isEmpty, fraction.allSatisfy(TimedTextMarkup.Byte.isDigit) else { return nil }
        // The first three digits are tenths, hundredths, and thousandths;
        // any after them are finer than a transcript's times, and are dropped.
        let milliseconds = zip([100, 10, 1], fraction).reduce(0) { sum, pair in
            sum + pair.0 * Int(pair.1 - TimedTextMarkup.Byte.zero)
        }
        return (whole, milliseconds)
    }

    /// The value of `digits` when they are ASCII digits alone, as many as
    /// `digitCounts` allows; nil otherwise, an empty field included.
    private static func number(_ digits: some Collection<UInt8>, digitCounts: ClosedRange<Int>) -> Int? {
        guard digitCounts.contains(digits.count), digits.allSatisfy(TimedTextMarkup.Byte.isDigit) else { return nil }
        return digits.reduce(0) { $0 * 10 + Int($1 - TimedTextMarkup.Byte.zero) }
    }
}

// MARK: - What the Readers Share

/// What the WebVTT and SubRip readers share (FMT23): a file's lines, its
/// timing lines, and the markup and character references of a cue's text.
///
/// A file is read as UTF-8 bytes. Every character the formats give a
/// meaning ("-->", "<", "&", the digits of a time) is ASCII, and an ASCII
/// byte of UTF-8 is never part of another character, so the readers find
/// them without decoding the text around them. That keeps a combining mark
/// after a ">" from hiding the tag's end, as it would in Swift's
/// characters, where the two are one.
///
/// Every step is bounded by the text it reads: no character is examined more
/// than a few times, however the file is made, so a hostile file costs no
/// more than a long one.
package enum TimedTextMarkup {
    /// One line of a file, as UTF-8 bytes, without its line feed.
    package typealias Line = ArraySlice<UInt8>

    /// The ASCII characters the readers look for, as UTF-8 bytes.
    package enum Byte {
        package static let tab = UInt8(ascii: "\t")
        package static let lineFeed = UInt8(ascii: "\n")
        package static let space = UInt8(ascii: " ")
        package static let numberSign = UInt8(ascii: "#")
        package static let hyphen = UInt8(ascii: "-")
        package static let ampersand = UInt8(ascii: "&")
        package static let comma = UInt8(ascii: ",")
        package static let period = UInt8(ascii: ".")
        package static let zero = UInt8(ascii: "0")
        package static let nine = UInt8(ascii: "9")
        package static let colon = UInt8(ascii: ":")
        package static let semicolon = UInt8(ascii: ";")
        package static let lessThan = UInt8(ascii: "<")
        package static let greaterThan = UInt8(ascii: ">")
        package static let backslash = UInt8(ascii: "\\")
        package static let lowercaseV = UInt8(ascii: "v")
        package static let lowercaseX = UInt8(ascii: "x")
        package static let uppercaseX = UInt8(ascii: "X")
        package static let leftBracket = UInt8(ascii: "[")
        package static let rightBracket = UInt8(ascii: "]")
        package static let leftBrace = UInt8(ascii: "{")
        package static let rightBrace = UInt8(ascii: "}")

        /// Whether `byte` is a space or a tab: the white space of a line
        /// that both formats allow around their parts.
        package static func isSpaceOrTab(_ byte: UInt8) -> Bool {
            byte == space || byte == tab
        }

        /// Whether `byte` is an ASCII digit, "0" through "9".
        package static func isDigit(_ byte: UInt8) -> Bool {
            (zero...nine).contains(byte)
        }

        /// Whether `byte` is an ASCII letter, in either case.
        package static func isLetter(_ byte: UInt8) -> Bool {
            (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte | 0x20)
        }
    }

    // MARK: Lines

    /// The lines of a file: its text as UTF-8 bytes, held once, and where
    /// each line begins, four bytes to a line.
    ///
    /// An array of one `ArraySlice` per line would take 32 bytes for each
    /// line, so a 20 MB file of nothing but line feeds (20 million empty
    /// lines) would take some 640 MB; this takes 80 MB, and a line is made
    /// only when the reader asks for it. It splits the text exactly as
    /// `split(separator: lineFeed, omittingEmptySubsequences: false)` does:
    /// a text holding n line feeds has n + 1 lines, the first and last
    /// possibly empty.
    package struct Lines: RandomAccessCollection {
        /// The whole text, as UTF-8 bytes.
        private let bytes: [UInt8]
        /// Where each line begins in `bytes`: the first at 0, each other
        /// just after a line feed.
        private let starts: [UInt32]

        /// The lines of `bytes`; nil when they number more than a
        /// four-byte offset reaches (4 GB), far beyond a file TextMouth reads.
        package init?(bytes: [UInt8]) {
            guard bytes.count < Int(UInt32.max) else { return nil }
            var starts: [UInt32] = [0]
            for (offset, byte) in bytes.enumerated() where byte == Byte.lineFeed {
                starts.append(UInt32(offset + 1))
            }
            self.bytes = bytes
            self.starts = starts
        }

        package var startIndex: Int { 0 }
        package var endIndex: Int { starts.count }

        /// The line at `index`, without its line feed.
        package subscript(index: Int) -> Line {
            let start = Int(starts[index])
            // A line ends just before the next one begins, less the line
            // feed between them; the last ends with the text.
            let end = index + 1 < starts.count ? Int(starts[index + 1]) - 1 : bytes.count
            return bytes[start..<end]
        }
    }

    /// The lines of the timed-text file whose bytes are `data`, a file of
    /// `format`. The bytes are read by `TextFileDecoder` as a new text file
    /// is: leading byte-order marks dropped, UTF-8 and UTF-16 recognized, a
    /// legacy encoding guessed, Windows-1252 otherwise, and every line
    /// ending a line feed, at which the text is split.
    /// - Throws: `TimedTextError.notTimedText(format)` when the bytes cannot
    ///   be read as text: a UTF-16 or UTF-32 byte-order mark before bytes
    ///   that are not in its encoding.
    package static func lines(of data: Data, format: TimedTextFormat) throws -> Lines {
        let decoded: DecodedText
        do {
            decoded = try TextFileDecoder.decode(
                data, fileName: "transcript.\(format.fileExtension)", format: .txt, policy: .guess
            )
        } catch {
            // The decoder throws only TextEncodingError, whose reason names
            // the file; a timed-text reader throws its own kind alone.
            throw TimedTextError.notTimedText(format)
        }
        guard let lines = Lines(bytes: Array(decoded.text.utf8)) else {
            throw TimedTextError.notTimedText(format)
        }
        return lines
    }

    /// Whether `line` is blank: empty, or nothing but spaces and tabs.
    package static func isBlank(_ line: Line) -> Bool {
        line.allSatisfy(Byte.isSpaceOrTab)
    }

    /// `text` without the spaces and tabs at either end.
    package static func trimmingSpacesAndTabs(_ text: Line) -> Line {
        let leading = text.drop(while: Byte.isSpaceOrTab)
        guard let last = leading.lastIndex(where: { !Byte.isSpaceOrTab($0) }) else {
            return leading[leading.endIndex...]
        }
        return leading[...last]
    }

    // MARK: Timing Lines

    /// The arrow between a cue's start and end.
    private static let arrow = Array("-->".utf8)

    /// The two times of a timing line, each as `TimedTextTimestamp` reads
    /// it: nil for a time that does not read.
    package struct Timing {
        /// When the cue begins, in milliseconds.
        package var start: Int?
        /// When the cue ends, in milliseconds.
        package var end: Int?

        /// Whether both times read.
        package var reads: Bool { start != nil && end != nil }
    }

    /// Whether `line` holds "-->", which makes it a timing line, readable or
    /// not.
    package static func holdsArrow(_ line: Line) -> Bool {
        arrowStart(in: line) != nil
    }

    /// Where the first "-->" of `line` begins, or nil when it holds none.
    private static func arrowStart(in line: Line) -> Int? {
        var index = line.startIndex
        while let hyphen = line[index...].firstIndex(of: Byte.hyphen) {
            if line[hyphen...].starts(with: arrow) { return hyphen }
            index = hyphen + 1
        }
        return nil
    }

    /// The times of `line`, or nil when it holds no "-->". The start is the
    /// text before the first "-->", without the spaces and tabs around it;
    /// the end is the first run of characters after it that are neither.
    /// Whatever follows the end is ignored: WebVTT's cue settings
    /// (`align:start position:10%`) and SubRip's coordinates (`X1:40`).
    package static func timing(of line: Line) -> Timing? {
        guard let arrowStart = arrowStart(in: line) else { return nil }
        let start = trimmingSpacesAndTabs(line[..<arrowStart])
        let end = line[(arrowStart + arrow.count)...]
            .drop(while: Byte.isSpaceOrTab)
            .prefix(while: { !Byte.isSpaceOrTab($0) })
        return Timing(
            start: TimedTextTimestamp.milliseconds(utf8: start),
            end: TimedTextTimestamp.milliseconds(utf8: end)
        )
    }

    // MARK: Cues

    /// The cue that `timingLine` and the lines of text after it make, or nil
    /// when it cannot be used: a time that does not read, an end before its
    /// start, an end past `TimedTextLimits.maximumCueMilliseconds` (exactly
    /// that is allowed), or text that is blank once its markup is gone. A
    /// time may run past a single file's 100 hours
    /// (`Transcript.maximumMilliseconds`): a book's transcript is timed on
    /// the whole book, whose files it is cut into afterwards
    /// (`OutsideTranscript.split(_:across:)`).
    /// `removingOverrides` removes SubRip's `{\...}` overrides as well.
    package static func cue(
        timingLine: Line, textLines: some Collection<Line>, removingOverrides: Bool, keepingLines: Bool = false
    ) -> TimedTextCue? {
        // The times come first: a cue they refuse needs no text read.
        guard let timing = timing(of: timingLine),
              let start = timing.start, let end = timing.end,
              start <= end, end <= TimedTextLimits.maximumCueMilliseconds else { return nil }
        let (text, voice, lastVoice, wasCut) = cueText(of: textLines, removingOverrides: removingOverrides, keepingLines: keepingLines)
        guard !text.isEmpty else { return nil }
        return TimedTextCue(
            startMilliseconds: start, endMilliseconds: end, text: text, voice: voice, lastVoice: lastVoice,
            isCutShort: wasCut
        )
    }

    // MARK: Markup

    /// The text, voice, and last voice of a cue whose lines of text are `lines`, joined
    /// by line feeds and read once from start to end.
    ///
    /// - Every tag, from a "<" to the next ">", is removed, and its text
    ///   stays: `<b>`, `<i>`, `<c.x>`, `<lang en>`, a timestamp, a closing
    ///   tag. A "<" with no ">" after it is text.
    /// - A voice tag (`<v Ana>`, `<v.loud Ben>`) names the cue's `voice`, the
    ///   first time one names anybody; after that, one naming another voice
    ///   than the voice named last puts "Ben: " where it stood, after a
    ///   space, so the words before it never run into the name.
    /// - With `removingOverrides`, a SubRip override, `{\` up to the next
    ///   `}` (`{\an8}`), is removed too. A `{\` with no `}` after it is text.
    /// - Character references are decoded once the tags are gone (see
    ///   `appendDecodingReferences(_:to:)`), so `&lt;b&gt;` is the text
    ///   "<b>", never a tag.
    /// - Last, the text is finished with `TimedTextCue.plainText`, and kept to
    ///   `TimedTextLimits.maximumCueCharacters`: `wasCut` says whether it
    ///   was longer.
    private static func cueText(
        of lines: some Collection<Line>, removingOverrides: Bool, keepingLines: Bool
    ) -> (text: String, voice: String?, lastVoice: String?, wasCut: Bool) {
        var raw: [UInt8] = []
        for (number, line) in lines.enumerated() {
            if number > 0 { raw.append(Byte.lineFeed) }
            raw.append(contentsOf: line)
        }
        // Where the last ">" and the last "}" lie. A "<" or "{\" after its
        // closer has none, and is text at once: looking for the closer
        // each time would read the rest of the cue once for every such
        // character, which a hostile file could hold by the million.
        let lastTagEnd = raw.lastIndex(of: Byte.greaterThan) ?? -1
        let lastOverrideEnd = removingOverrides ? (raw.lastIndex(of: Byte.rightBrace) ?? -1) : -1
        var text = CueTextBuilder()
        var index = 0
        while index < raw.count {
            let byte = raw[index]
            if byte == Byte.lessThan, index < lastTagEnd,
               let tagEnd = raw[(index + 1)...].firstIndex(of: Byte.greaterThan) {
                text.readTag(raw[(index + 1)..<tagEnd])
                index = tagEnd + 1
            } else if byte == Byte.leftBrace, index + 1 < lastOverrideEnd, raw[index + 1] == Byte.backslash,
                      let overrideEnd = raw[(index + 2)...].firstIndex(of: Byte.rightBrace) {
                // A SubRip override, such as {\an8}, is removed.
                index = overrideEnd + 1
            } else {
                text.append(byte)
                index += 1
            }
        }
        return text.finished(keepingLines: keepingLines)
    }

    /// The annotation of a voice tag, given what lies between the tag's "<"
    /// and ">": what follows the first space or tab after the `v` and its
    /// classes (`<v.loud Ben>` gives "Ben"), empty when nothing does; nil
    /// when the tag is no voice tag, as one whose name is not `v` alone is
    /// not (`<vx>`, `<V Ana>`).
    fileprivate static func voiceAnnotation(ofTag content: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        guard content.first == Byte.lowercaseV else { return nil }
        let afterName = content.dropFirst()
        // The name is `v` alone: a space, a tab, a class's ".", or the tag's
        // end comes next.
        if let next = afterName.first, !Byte.isSpaceOrTab(next), next != Byte.period { return nil }
        guard let gap = afterName.firstIndex(where: Byte.isSpaceOrTab) else {
            return afterName[afterName.endIndex...]
        }
        return afterName[(gap + 1)...]
    }

    // MARK: Character References

    /// The named character references a cue's text may hold, without their
    /// "&", and what each stands for: the marks of text direction stand for
    /// nothing, and are removed.
    private static let namedReferences: [(name: [UInt8], value: [UInt8])] = {
        let references: [(name: String, value: String)] = [
            ("amp;", "&"), ("lt;", "<"), ("gt;", ">"), ("quot;", "\""), ("apos;", "'"),
            ("nbsp;", "\u{00A0}"), ("lrm;", ""), ("rlm;", ""),
        ]
        return references.map { (Array($0.name.utf8), Array($0.value.utf8)) }
    }()

    /// The most digits a numeric character reference may hold.
    private static let maximumReferenceDigits = 7

    /// Appends `text` to `output` with its character references decoded:
    /// `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;`, and `&nbsp;` (a no-break
    /// space) become their characters, `&lrm;` and `&rlm;` are removed, and
    /// `&#233;` and `&#x1F600;` (or `&#X1F600;`) become the character they
    /// number, when that is a Unicode scalar other than U+0000, written in at
    /// most seven digits. Any other `&...;`, and an `&` with no `;`, stay as
    /// written. A decoded character is never read again, so `&amp;lt;` is
    /// the text "&lt;".
    fileprivate static func appendDecodingReferences(_ text: ArraySlice<UInt8>, to output: inout [UInt8]) {
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == Byte.ampersand, let reference = reference(after: text[(index + 1)...]) {
                output.append(contentsOf: reference.value)
                index += 1 + reference.length
            } else {
                output.append(text[index])
                index += 1
            }
        }
    }

    /// The character reference whose "&" comes just before `text`: what it
    /// stands for, as UTF-8, and how many bytes of `text` it takes; nil
    /// when `text` begins no reference.
    private static func reference(after text: ArraySlice<UInt8>) -> (value: [UInt8], length: Int)? {
        if let named = namedReferences.first(where: { text.starts(with: $0.name) }) {
            return (named.value, named.name.count)
        }
        guard let numbered = numberedReference(text) else { return nil }
        return (Array(String(numbered.scalar).utf8), numbered.length)
    }

    /// The numeric character reference `text` begins with, without its "&"
    /// ("#233;", "#x1F600;"): the character it numbers, and how many bytes
    /// it takes; nil when it begins none, or numbers no character it may
    /// (see `appendDecodingReferences(_:to:)`).
    private static func numberedReference(_ text: ArraySlice<UInt8>) -> (scalar: Unicode.Scalar, length: Int)? {
        guard text.first == Byte.numberSign else { return nil }
        var index = text.startIndex + 1
        var radix = 10
        if index < text.endIndex, text[index] == Byte.lowercaseX || text[index] == Byte.uppercaseX {
            radix = 16
            index += 1
        }
        let digitsStart = index
        var value = 0
        // At most seven digits are read, which keeps the value below 2^28;
        // an eighth leaves a digit where the ";" must be.
        while index < text.endIndex, index - digitsStart < maximumReferenceDigits,
              let digit = Character(Unicode.Scalar(text[index])).hexDigitValue, digit < radix {
            value = value * radix + digit
            index += 1
        }
        guard index > digitsStart, index < text.endIndex, text[index] == Byte.semicolon,
              value != 0, let scalar = Unicode.Scalar(UInt32(value)) else { return nil }
        return (scalar, index + 1 - text.startIndex)
    }
}

// MARK: - A Cue's Text

/// A cue's text as `TimedTextMarkup.cueText(of:removingOverrides:)` or the
/// TTML reader reads its markup: the characters outside the tags, the names
/// of the voices that take over in it, and the cue's voice.
///
/// Character references are decoded in the runs of text between the names
/// put in, after the tags are gone, and a name is decoded on its own (as
/// the W3C's reader decodes an annotation), so a name is never decoded a
/// second time with the text around it.
struct CueTextBuilder {
    /// The text since the cue's start or the last name put in, its
    /// character references not decoded yet.
    private var undecoded: [UInt8] = []
    /// The text before `undecoded`, its references decoded and its names
    /// put in.
    private var decoded: [UInt8] = []
    /// The cue's voice: the first one named.
    private var voice: String?
    /// The voice named last in the cue.
    private var namedLast: String?

    /// How many bytes the text holds so far, the names put in it counted.
    var byteCount: Int { decoded.count + undecoded.count }

    /// Adds one byte of the cue's text, outside every tag.
    mutating func append(_ byte: UInt8) {
        undecoded.append(byte)
    }

    /// Adds text of an XML file, its references decoded, in which a line
    /// break is a space.
    mutating func append(decoded text: String) {
        decoded.append(contentsOf: text.utf8.lazy.map { $0 == TimedTextMarkup.Byte.lineFeed ? TimedTextMarkup.Byte.space : $0 })
    }

    /// Breaks the line.
    mutating func breakLine() {
        decoded.append(TimedTextMarkup.Byte.lineFeed)
    }

    /// Reads a tag, given what lies between its "<" and ">". A voice tag
    /// says who speaks from there on (`speak(_:)`); every other is removed
    /// without a trace.
    mutating func readTag(_ content: ArraySlice<UInt8>) {
        guard let annotation = TimedTextMarkup.voiceAnnotation(ofTag: content) else { return }
        var annotationBytes: [UInt8] = []
        TimedTextMarkup.appendDecodingReferences(annotation, to: &annotationBytes)
        speak(TimedTextCue.voiceName(String(decoding: annotationBytes, as: UTF8.self)))
    }

    /// Has the voice `name` say the text from here on. The first one named
    /// gives the cue its voice; after that, one other than the voice named
    /// last has its name put in the text. "", which is nobody, changes
    /// nothing.
    mutating func speak(_ name: String) {
        guard !name.isEmpty, name != namedLast else { return }
        if voice == nil {
            // The first voice is the cue's own, which a transcript names
            // before the cue's text (`TimedTextDocument.sentences`).
            voice = name
        } else {
            // A space first, which the finishing makes one with any white
            // space beside it, keeps "Hi.<v Ben>Hello" from running the
            // words into the name.
            decodeUndecoded()
            decoded.append(TimedTextMarkup.Byte.space)
            decoded.append(contentsOf: (name + ": ").utf8)
        }
        namedLast = name
    }

    /// Cap each attached cue as before. A standalone book keeps its lines
    /// and splits the full text into paragraphs under the file's byte limit.
    mutating func finished(keepingLines: Bool) -> (text: String, voice: String?, lastVoice: String?, wasCut: Bool) {
        decodeUndecoded()
        // The voice speaking last is told apart only when it is not the
        // cue's own (`TimedTextCue.lastVoice`).
        let (text, wasCut) = TimedTextCue.finishedText(
            of: String(decoding: decoded, as: UTF8.self),
            characterLimit: keepingLines ? .max : TimedTextLimits.maximumCueCharacters, keepingLines: keepingLines
        )
        return (text, voice, namedLast == voice ? nil : namedLast, wasCut)
    }

    /// Moves the text not yet decoded to the decoded text, its character
    /// references decoded.
    private mutating func decodeUndecoded() {
        TimedTextMarkup.appendDecodingReferences(undecoded[...], to: &decoded)
        undecoded.removeAll(keepingCapacity: true)
    }
}

// MARK: - Finishing a File

/// The cues a reader keeps as it reads a file, and how many it passes over,
/// finished into the file's `TimedTextDocument`.
package struct TimedTextCueList {
    /// The end of a cue whose file says only when it begins, and of the last
    /// word such a cue times, until `document()` closes both.
    package static let openEnd = Int.max

    /// The format of the file read.
    package let format: TimedTextFormat
    /// The most cues the file may hold.
    package let maximumCues: Int
    /// The most bytes of text they may hold together.
    private let maximumTextBytes: Int
    /// Only a caption book needs to recognize lines repeated across cues.
    private let keepingLines: Bool
    /// The cues kept, in the file's order.
    private var cues: [TimedTextCue] = []
    /// How many cues were passed over as unusable.
    private var skippedCueCount = 0
    /// How many bytes of text the cues kept hold, as UTF-8, their voices'
    /// names counted.
    private var textByteCount = 0

    /// An empty list for a file of `format` that may hold `maximumCues`, and
    /// `maximumTextBytes` of text.
    package init(
        format: TimedTextFormat, maximumCues: Int, maximumTextBytes: Int = TimedTextLimits.maximumTextBytes,
        keepingLines: Bool = false
    ) {
        self.keepingLines = keepingLines
        self.format = format
        self.maximumCues = maximumCues
        self.maximumTextBytes = maximumTextBytes
    }

    /// Reads the cue of `timingLine` and the lines of text after it
    /// (`TimedTextMarkup.cue(timingLine:textLines:removingOverrides:)`):
    /// keeps it, or counts it passed over when it cannot be used. SubRip's
    /// overrides are removed from a SubRip file's cues alone.
    /// - Throws: what `add(_:)` throws.
    package mutating func read(timingLine: TimedTextMarkup.Line, textLines: some Collection<TimedTextMarkup.Line>) throws {
        guard let cue = TimedTextMarkup.cue(
            timingLine: timingLine, textLines: textLines, removingOverrides: format == .subRip, keepingLines: keepingLines
        ) else { return passOver() }
        try add(cue)
    }

    /// Keeps `cue`, whose end may be `openEnd`. One without text is no part
    /// of the document: it only ends the open cues before it, as a blank LRC
    /// line clears the display.
    /// - Throws: `TimedTextError.tooManyCues` as soon as more than
    ///   `maximumCues` are kept, so a file holding millions is not read to
    ///   its end; and what `checkRoom(for:)` throws.
    package mutating func add(_ cue: TimedTextCue) throws {
        cues.append(cue)
        guard cues.count <= maximumCues else { throw TimedTextError.tooManyCues(limit: maximumCues) }
        textByteCount += cue.text.utf8.count + (cue.voice?.utf8.count ?? 0)
        try checkRoom()
    }

    /// Checks that `byteCount` bytes, those of a cue still being read, can
    /// join the text kept.
    /// - Throws: `TimedTextError.tooLarge` when they pass the most text the
    ///   file may hold (`TimedTextLimits.maximumTextBytes`).
    func checkRoom(for byteCount: Int = 0) throws {
        guard textByteCount + byteCount <= maximumTextBytes else {
            throw TimedTextError.tooLarge(byteLimit: TimedTextLimits.localFileBytes)
        }
    }

    /// Counts a cue passed over as unusable.
    package mutating func passOver() {
        skippedCueCount += 1
    }

    /// The file read: its cues sorted by start, those that begin together
    /// in the file's order, each open end closed, and the count of those
    /// passed over.
    /// - Throws: `TimedTextError.noCues(format)` when no cue was kept.
    package func document() throws -> TimedTextDocument {
        // Each cue's place in the file settles a tie, which keeps the sort
        // stable whatever the sorting algorithm.
        let sorted = cues.enumerated()
            .sortedStably { ($0.element.startMilliseconds, $0.offset) < ($1.element.startMilliseconds, $1.offset) }
            .map(\.element)
        let kept = Self.closingOpenEnds(of: sorted).filter { !$0.text.isEmpty }
        guard !kept.isEmpty else { throw TimedTextError.noCues(format) }
        return TimedTextDocument(format: format, cues: kept, skippedCueCount: skippedCueCount)
    }

    /// `cues`, in the order they begin, with each open end closed: a cue lasts
    /// until the first that begins after it, or after its last timed word, so
    /// a line sung on under an echo outlasts the echo's start; and that word
    /// ends with it. After the last cue there is none, and it lasts for
    /// `TimedTextLimits.pastTheEndMarginMilliseconds`, the longest time with
    /// which a line that begins inside the audio never seems made for other
    /// audio.
    private static func closingOpenEnds(of cues: [TimedTextCue]) -> [TimedTextCue] {
        let starts = cues.map(\.startMilliseconds)
        return cues.map { cue in
            guard cue.endMilliseconds == openEnd else { return cue }
            let begun = cue.words.last?.startMilliseconds ?? cue.startMilliseconds
            // The first start after `begun`, by halving the stretch it lies in.
            var (low, high) = (0, starts.count)
            while low < high {
                let middle = (low + high) / 2
                if starts[middle] <= begun { low = middle + 1 } else { high = middle }
            }
            let next = low < starts.count ? starts[low] : begun + TimedTextLimits.pastTheEndMarginMilliseconds
            var closed = cue
            closed.endMilliseconds = min(next, TimedTextLimits.maximumCueMilliseconds)
            if let last = closed.words.indices.last {
                closed.words[last].endMilliseconds = closed.endMilliseconds
            }
            return closed
        }
    }
}
