import Foundation

/// Reads an LRC file (.lrc) as timed text (FMT37): lyrics, or a recording's
/// words, each line after the time it begins.
///
///     [ti:Four tones]
///     [00:12.00]Line one
///     [00:21.10][00:45.10]A chorus, heard twice
///     [00:30.00]<00:30.04>Each <00:30.16>word <00:30.82>timed
///     [00:33.00]Or [00:33.40]timed [00:33.90]so
///
/// LRC has no standard, so the reader takes the forms that players and tools
/// describe: any number of times before a line, which is heard at each; a
/// time before a word, in either kind of bracket; a colon before the
/// hundredths of a second (`Clock`); and ID tags, of which the offset moves
/// every time, and the title and artist can name a book (`header(of:)`). A
/// line says only when it begins, so it lasts until a later one does, a
/// blank one included (`TimedTextCueList`).
///
/// A line with no tag goes on from the line before it, so a line an editor
/// wrapped loses nothing.
///
/// The file is third-party data: it is never trusted, and the reader never
/// logs (its callers do, without the file's words).
package enum LRCReader {
    private typealias Byte = TimedTextMarkup.Byte

    /// The lines of the LRC file whose bytes are `data`, as cues, with the
    /// count of those that could not be used (`TimedTextDocument`): a time
    /// that does not read, or text before the first time.
    /// - Parameter maximumCues: the most cues the file may hold.
    /// - Throws: `TimedTextError.notTimedText(.lrc)` when the file is not
    ///   text; `.noCues(.lrc)` when no line of it is timed; and
    ///   `.tooManyCues` or `.tooLarge` as `TimedTextCueList.add(_:)` does.
    package static func read(_ data: Data, maximumCues: Int = TimedTextLimits.maximumCues) throws -> TimedTextDocument {
        try read(lines: TimedTextMarkup.lines(of: data, format: .lrc), maximumCues: maximumCues)
    }

    /// Read already decoded lines so a caption book can honor Text Encoding.
    static func read(
        lines: TimedTextMarkup.Lines, maximumCues: Int = TimedTextLimits.maximumCues, keepingLines: Bool = false
    ) throws -> TimedTextDocument {
        var cues = TimedTextCueList(format: .lrc, maximumCues: maximumCues)
        let clock = Clock(lines)
        // The line being gathered: the times it is heard at, nil for one that
        // does not read, and its text with that of the lines going on from it.
        var times: [Int?] = []
        var text: [UInt8] = []
        for line in lines {
            let (lineTimes, rest) = timeTags(of: line, read: clock.milliseconds)
            if !lineTimes.isEmpty {
                try add(text, at: times, clock: clock, forBook: keepingLines, to: &cues)
                (times, text) = (lineTimes, Array(rest))
            } else if !TimedTextMarkup.isBlank(line), idTag(line) == nil {
                // Nothing says when text before the first time is heard.
                if times.isEmpty { cues.passOver() }
                text += [Byte.space] + line
            }
        }
        try add(text, at: times, clock: clock, forBook: keepingLines, to: &cues)
        return try cues.document()
    }

    /// Adds the line `text` to `cues` at each of `times`, moved by the offset
    /// of the file's `clock`, and passes over each time that does not read or
    /// lies past the latest a cue may have. The times of its words, which can
    /// fit only one time of the line, are kept when it has no other.
    private static func add(
        _ text: [UInt8], at times: [Int?], clock: Clock, forBook: Bool, to cues: inout TimedTextCueList
    ) throws {
        guard !times.isEmpty else { return }
        let line = TimedLine(text[...], clock: clock, forBook: forBook)
        let (offset, latest) = (clock.offset, TimedTextLimits.maximumCueMilliseconds)
        for time in times {
            guard let time, time - offset <= latest else {
                cues.passOver()
                continue
            }
            let start = max(0, time - offset)
            /// `moment`, a word's, moved by the offset: never before the line.
            func moved(_ moment: Int) -> Int {
                moment == TimedTextCueList.openEnd ? moment : min(max(start, moment - offset), latest)
            }
            var words = times.count == 1 ? line.words : []
            for index in words.indices {
                words[index].startMilliseconds = moved(words[index].startMilliseconds)
                words[index].endMilliseconds = moved(words[index].endMilliseconds)
            }
            try cues.add(TimedTextCue(
                startMilliseconds: start,
                endMilliseconds: words.last?.endMilliseconds ?? TimedTextCueList.openEnd,
                text: line.text, words: words, isCutShort: line.isCutShort
            ))
        }
    }

    /// The title and the artist that the ID tags of `text`, the beginning of
    /// an LRC file, give; nil for each they do not.
    package static func header(of text: String) -> (title: String?, artist: String?) {
        guard let lines = TimedTextMarkup.Lines(bytes: Array(text.utf8)) else { return (nil, nil) }
        return (value(ofTag: "ti", in: lines), value(ofTag: "ar", in: lines))
    }

    // MARK: - Tags

    /// The marks between a time's digits, and the sign of one below 0.
    private static let timeMarks = Array(":.,-".utf8)

    /// What `read` makes of each time `line` begins with, and what follows
    /// them. Text in brackets that is not a time (`[Chorus]`) is the line's
    /// own.
    private static func timeTags<Reading>(
        of line: TimedTextMarkup.Line, read: (TimedTextMarkup.Line) -> Reading
    ) -> (times: [Reading], rest: TimedTextMarkup.Line) {
        var times: [Reading] = []
        var rest = line
        while true {
            let tag = rest.drop(while: Ascii.isSpaceOrTab)
            guard tag.first == Byte.leftBracket, let end = tag.firstIndex(of: Byte.rightBracket) else { break }
            let time = tag[(tag.startIndex + 1)..<end]
            guard time.contains(Byte.colon),
                  time.allSatisfy({ Ascii.isDigit($0) || timeMarks.contains($0) }) else { break }
            times.append(read(time))
            rest = tag[(end + 1)...]
        }
        return (times, rest)
    }

    /// The type and value of `line` when it is an ID tag, `[type:value]`,
    /// alone on its line, whose type is letters or a comment's `#`.
    private static func idTag(
        _ line: TimedTextMarkup.Line
    ) -> (type: TimedTextMarkup.Line, value: TimedTextMarkup.Line)? {
        let tag = TimedTextMarkup.trimmingSpacesAndTabs(line)
        guard tag.first == Byte.leftBracket, tag.last == Byte.rightBracket,
              let colon = tag.firstIndex(of: Byte.colon) else { return nil }
        let type = tag[(tag.startIndex + 1)..<colon]
        guard !type.isEmpty, type.allSatisfy({ Ascii.isLetter($0) || $0 == Byte.numberSign }) else { return nil }
        return (type, TimedTextMarkup.trimmingSpacesAndTabs(tag[(colon + 1)..<(tag.endIndex - 1)]))
    }

    /// The value of the first ID tag among `lines` whose type is `type`, in
    /// any letter case; nil when there is none, or it is blank.
    private static func value(ofTag type: String, in lines: TimedTextMarkup.Lines) -> String? {
        for line in lines {
            guard let tag = idTag(line),
                  String(decoding: tag.type, as: UTF8.self).lowercased() == type else { continue }
            let value = TimedTextCue.plainText(String(decoding: tag.value, as: UTF8.self))
            return value.isEmpty ? nil : value
        }
        return nil
    }

    // MARK: - Times

    /// What the times of a file count, as its lines say.
    private struct Clock {
        /// How many milliseconds sooner than its time every line is heard, as
        /// the file's `[offset:+500]` says; later when it is below 0. One that
        /// is no whole number, or passes the latest time a cue may have, is 0.
        let offset: Int
        /// Whether a colon stands where others write a point (`[00:12:75]`).
        private let writesPointAsColon: Bool

        /// Reads the tags of `lines`, those of the whole file.
        init(_ lines: TimedTextMarkup.Lines) {
            let latest = TimedTextLimits.maximumCueMilliseconds
            let offset = LRCReader.value(ofTag: "offset", in: lines).flatMap { Int($0) } ?? 0
            self.offset = (-latest...latest).contains(offset) ? offset : 0
            // `00:12:34` could be hours, minutes, and seconds. One time that
            // could not, as 75 is no second, says what all of them are.
            writesPointAsColon = lines.contains { line in
                LRCReader.timeTags(of: line) {
                    TimedTextTimestamp.milliseconds(utf8: $0) == nil
                        && TimedTextTimestamp.milliseconds(utf8: Self.withPoint($0)) != nil
                }.times.contains(true)
            }
        }

        /// The milliseconds that `time`, without its brackets, stands for;
        /// nil when it does not read.
        func milliseconds(_ time: TimedTextMarkup.Line) -> Int? {
            TimedTextTimestamp.milliseconds(utf8: writesPointAsColon ? Self.withPoint(time) : time)
        }

        /// `time` with its last colon written as a point; as it is when it has
        /// a point, or only one colon, the one after its minutes.
        private static func withPoint(_ time: TimedTextMarkup.Line) -> TimedTextMarkup.Line {
            guard let last = time.lastIndex(of: Byte.colon), time[..<last].contains(Byte.colon),
                  !time.contains(Byte.period), !time.contains(Byte.comma) else { return time }
            var pointed = time
            pointed[last] = Byte.period
            return pointed
        }
    }

    /// A line after its time tags: its text, finished as every cue's is, and
    /// each word it times (`<00:12.30>Line <00:12.60>one`), which ends where
    /// the next time stands. Every other bracket is text, and so is `[3:16]`:
    /// a word's time in square brackets counts parts of a second.
    private struct TimedLine {
        /// The text, the same as it would be without its times.
        let text: String
        /// Whether the text was longer than TextMouth keeps.
        let isCutShort: Bool
        /// The timed words, their times as the file gives them; none when
        /// the times go back, which no recording does.
        private(set) var words: [TranscriptWord] = []

        /// How far from its first bracket a time's last is looked for, more
        /// than any time needs, so a line of nothing but "<" is read in one
        /// pass.
        private static let longestTag = 24

        /// Reads `line`, its times by `clock`, for a transcript, or `forBook`,
        /// which keeps all of its text and none of its times.
        init(_ line: TimedTextMarkup.Line, clock: Clock, forBook: Bool) {
            // The line without its times, and where in it each one stood.
            var bare: [UInt8] = []
            var times: [(time: Int, place: Int)] = []
            var rest = line
            while let open = rest.firstIndex(where: { $0 == Byte.lessThan || $0 == Byte.leftBracket }) {
                let isSquare = rest[open] == Byte.leftBracket
                let tag = rest[open...].prefix(Self.longestTag)
                if let close = tag.firstIndex(of: isSquare ? Byte.rightBracket : Byte.greaterThan),
                   !isSquare || tag[..<close].split(whereSeparator: { !Ascii.isDigit($0) }).count > 2,
                   let time = clock.milliseconds(tag[(open + 1)..<close]) {
                    bare += rest[..<open]
                    times.append((time, bare.count))
                    rest = rest[(close + 1)...]
                } else {
                    bare += rest[...open]
                    rest = rest[(open + 1)...]
                }
            }
            bare += rest
            (text, isCutShort) = TimedTextCue.finishedText(
                of: String(decoding: bare, as: UTF8.self),
                characterLimit: forBook ? .max : TimedTextLimits.maximumCueCharacters
            )
            if !forBook, zip(times, times.dropFirst()).allSatisfy({ $0.time <= $1.time }) {
                readWords(at: times, in: bare)
            }
        }

        /// Finds in the text each word of the line `bare` that one of `times`
        /// stands before, up to where the text was cut short.
        private mutating func readWords(at times: [(time: Int, place: Int)], in bare: [UInt8]) {
            /// The text of `piece` alone, finished as the whole line's is.
            func units(_ piece: ArraySlice<UInt8>) -> [UInt16] {
                Array(TimedTextCue.plainText(String(decoding: piece, as: UTF8.self)).utf16)
            }
            guard let first = times.first else { return }
            var rest = Array(text.utf16).dropFirst(units(bare[..<first.place]).count)
            let ends = times.dropFirst() + [(TimedTextCueList.openEnd, bare.count)]
            for (start, end) in zip(times, ends) {
                let word = units(bare[start.place..<end.place])
                if word.isEmpty { continue }
                if rest.first == UInt16(Byte.space) { rest = rest.dropFirst() }
                let found = rest.prefix(word.count)
                guard !found.isEmpty, word.starts(with: found) else { return }
                words.append(TranscriptWord(
                    characterOffset: found.startIndex, characterCount: found.count,
                    startMilliseconds: start.time, endMilliseconds: end.time
                ))
                rest = rest[found.endIndex...]
            }
        }
    }
}
