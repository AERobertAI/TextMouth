import Foundation

// MARK: - Reading a Timed-Text File (FMT23, FMT25)

/// Reads a timed-text file in any format TextMouth reads (`TimedTextFormat`):
/// the one place that picks the reader for a format, and that bounds a file
/// read from disk before any of it is parsed. Attach Transcript…, the
/// import's pairing, and a podcast episode's fetch all read through it.
package enum TimedTextReader {
    /// The document `data` holds, read as `format` by that format's reader,
    /// each cue's count bounded by `TimedTextLimits.maximumCues`.
    /// - Throws: `TimedTextError`, as the format's reader throws it.
    package static func read(_ data: Data, as format: TimedTextFormat) throws -> TimedTextDocument {
        switch format {
        case .webVTT:
            return try WebVTTReader.read(data)
        case .subRip:
            return try SubRipReader.read(data)
        case .podcastJSON:
            return try PodcastTranscriptReader.read(data)
        case .lrc:
            return try LRCReader.read(data)
        case .ttml:
            return try TTMLReader.read(data)
        }
    }

    /// The document the file at `url` holds, read as `format`. At most
    /// `byteLimit` + 1 bytes are read, so a file larger than `byteLimit`,
    /// or one that grows while it is read, is refused before any of it is
    /// parsed and without being read whole.
    /// - Throws: `TimedTextError.tooLarge` for a file larger than
    ///   `byteLimit`; the error that kept the file from being opened or
    ///   read, in the system's words (a missing file, a folder, no
    ///   permission); and what `read(_:as:)` throws.
    package static func read(
        fileAt url: URL,
        as format: TimedTextFormat,
        byteLimit: Int = TimedTextLimits.localFileBytes
    ) throws -> TimedTextDocument {
        try read(bytes(ofFileAt: url, byteLimit: byteLimit), as: format)
    }

    /// The bytes of the timed-text file at `url`.
    /// - Throws: `TimedTextError.tooLarge` for a file of more than
    ///   `byteLimit` bytes, which is never read whole, or the error reading it.
    package static func bytes(ofFileAt url: URL, byteLimit: Int = TimedTextLimits.localFileBytes) throws -> Data {
        guard let data = try SmallTextFile.data(at: url, byteLimit: byteLimit) else {
            throw TimedTextError.tooLarge(byteLimit: byteLimit)
        }
        return data
    }
}

/// Reading a caption file on its own. Attached transcripts retain every cue
/// and its times, including repeated lines needed to follow the audio.
extension TimedTextReader {
    /// Read once for either the cache or the direct reader. A line that
    /// looks like a heading, link or chapter marker is still spoken text.
    package static func bookMarkdown(
        at url: URL, format: BookFormat, policy: TextFileDecoder.EncodingPolicy
    ) throws -> (markdown: String, guessedEncoding: String?) {
        guard let captions = format.captionFormat else { throw FileImportError.unsupportedFormat(url.pathExtension) }
        let paragraphs: [String]
        var guessedEncoding: String?
        if format.usesTextFileDecoder {
            let decoded = try TextFileDecoder.readDecodedText(at: url, format: format, policy: policy)
            guessedEncoding = decoded.guessedEncodingIdentifier
            paragraphs = try bookParagraphs(decoded.text, as: captions)
        } else {
            // TTML, whose XML names its own encoding.
            paragraphs = bookParagraphs(of: try TTMLReader.read(bytes(ofFileAt: url), keepingLines: true))
        }
        return (paragraphs.map(MarkdownLiteral.escaped).joined(separator: "\n\n"), guessedEncoding)
    }

    /// Use the normal cue readers after the book's decoder has chosen an encoding.
    /// A TTML file is never decoded so, and is refused.
    package static func bookParagraphs(_ text: String, as format: TimedTextFormat) throws -> [String] {
        guard let lines = TimedTextMarkup.Lines(bytes: Array(text.utf8)) else {
            throw TimedTextError.notTimedText(format)
        }
        switch format {
        case .webVTT:
            return bookParagraphs(of: try WebVTTReader.read(lines: lines, keepingLines: true))
        case .subRip:
            guard !WebVTTReader.hasSignature(lines) else { throw TimedTextError.notTimedText(format) }
            return bookParagraphs(of: try SubRipReader.read(lines: lines, keepingLines: true))
        case .lrc:
            return bookParagraphs(of: try LRCReader.read(lines: lines, keepingLines: true))
        case .podcastJSON, .ttml:
            throw TimedTextError.notTimedText(format)
        }
    }

    /// The paragraphs of a book made of `document`, which was read keeping its
    /// line boundaries, just long enough to distinguish a rolling display from
    /// two adjacent speakers saying the same words. A line of an LRC file is a
    /// paragraph of its own: few lyrics end a sentence, and joined they would
    /// be read as one endless one.
    package static func bookParagraphs(of document: TimedTextDocument) -> [String] {
        let paragraphs = document.format == .lrc
            ? document.cues.map(\.text)
            : TranscriptParagraphs.paragraphs(of: joinedFragments(document)).map { joined($0.map(\.text)) }
        return paragraphs.flatMap(boundedParagraphs)
    }

    /// Join a physical line, cue or sentence without inserting a space
    /// inside a Japanese or Chinese word. Hangul still uses word spaces.
    private static func separator(between left: String, and right: some StringProtocol) -> String {
        /// Ideographs, kana and their punctuation, including closing quotes.
        func runsTogether(_ scalar: Unicode.Scalar) -> Bool {
            scalar.properties.isIdeographic || (0x3000...0x30FF).contains(scalar.value)
                || "！？，".unicodeScalars.contains(scalar)
        }
        guard let before = left.last?.unicodeScalars.first, let after = right.unicodeScalars.first else { return "" }
        return runsTogether(before) && runsTogether(after) ? "" : " "
    }

    /// Keep the spaces the speaker supplied within each piece.
    private static func joined<Parts: Sequence>(_ parts: Parts) -> String where Parts.Element: StringProtocol {
        var text = ""
        for part in parts {
            let gap = separator(between: text, and: part)
            text += gap
            text.append(contentsOf: part)
        }
        return text
    }

    /// These sentence endings count toward the four-sentence break in
    /// caption books only. The audio transcript's rules stay unchanged.
    private static func endsCaptionSentence(_ text: some BidirectionalCollection<Character>) -> Bool {
        TimedTextCue.endsSentence(text) || text.last.map { "。！？؟".contains($0) } == true
    }

    /// Whether a sentence, with its closing quotes, is over between `read`
    /// and the `next` character. A space says so, except in Japanese and
    /// Chinese, which put none between sentences.
    private static func sentenceIsOver(after read: Substring, before next: Character) -> Bool {
        if next == " " { return endsCaptionSentence(read) }
        let closingMarks = "」』）”’"
        guard !closingMarks.contains(next) else { return false }
        return read.last { !closingMarks.contains($0) }.map { "。！？".contains($0) } == true
    }

    /// Transcript layout puts a long cue on its own. A book can break it
    /// further: after the last sentence that fits, since a break is heard as
    /// a pause, else at a space, and never inside a character.
    /// Walk the remaining slice without copying or measuring the whole tail.
    private static func boundedParagraphs(_ text: String) -> [String] {
        let limit = TranscriptParagraphs.paragraphLength
        guard text.utf16.count > limit else { return [text] }
        var result: [String] = []
        var rest = text[...]
        while !rest.isEmpty {
            var length = 0
            var end = rest.startIndex
            var space: String.Index?
            var sentence: String.Index?
            while end < rest.endIndex {
                let character = rest[end]
                if character == " " { space = end }
                if sentenceIsOver(after: rest[..<end], before: character) { sentence = end }
                length += character.utf16.count
                if length > limit && end != rest.startIndex { break }
                rest.formIndex(after: &end)
            }
            let cut = end == rest.endIndex ? end : sentence ?? space ?? end
            result.append(String(rest[..<cut]))
            rest = rest[cut...].drop(while: { $0 == " " })
        }
        return result
    }

    /// Stream the lines of even a very long cue. An array of all its
    /// one-word lines could take many times the file's size.
    private static func lines(of text: Substring) -> some Sequence<Substring> {
        sequence(state: text) { rest in
            guard !rest.isEmpty else { return nil }
            let end = rest.firstIndex(of: "\n") ?? rest.endIndex
            defer { rest = rest[end...].dropFirst() }
            return rest[..<end]
        }
    }

    /// Read just the new lines of each rolling caption. Compare with the
    /// previous display even when it added nothing (A, A/B, B, B/C).
    /// At most three prefix comparisons keep even repetitive cues linear.
    private static func newText(in cue: TimedTextCue, after previous: TimedTextCue?) -> String {
        var fresh = cue.text[...]
        if let previous, cue.startMilliseconds - previous.endMilliseconds <= 100,
           previous.lastVoice == nil, cue.lastVoice == nil, previous.voice == cue.voice,
           // A brief redisplay between two rolling cues can be a single
           // repeated line. Overlapping times alone do not prove a repeat.
           cue.text.contains("\n") || previous.text.contains("\n") || cue.endMilliseconds - cue.startMilliseconds <= 100 {
            for line in lines(of: fresh).prefix(3) {
                // A dash marks a new speaker, even for the same words.
                if line.unicodeScalars.first?.properties.isDash == true { break }
                let prefix = cue.text[..<line.endIndex]
                // Match whole lines only. Keep the longest overlap found.
                if previous.text == prefix || previous.text.hasSuffix("\n" + prefix) {
                    fresh = cue.text[line.endIndex...].dropFirst()
                }
            }
        }
        return joined(lines(of: fresh))
    }

    /// The transcript formatter counts finished sentences. Let short pieces
    /// of one sentence count together, bounding unpunctuated runs too.
    private static func joinedFragments(_ document: TimedTextDocument) -> [TranscriptParagraphs.Sentence] {
        var previous: TimedTextCue?
        var reading = TimedTextDocument(format: document.format, cues: [])
        for var cue in document.cues {
            let added = newText(in: cue, after: previous)
            previous = cue
            if added.isEmpty, let last = reading.cues.indices.last {
                reading.cues[last].endMilliseconds = max(reading.cues[last].endMilliseconds, cue.endMilliseconds)
            } else {
                cue.text = added
                reading.cues.append(cue)
            }
        }

        // Apply the transcript's voice labels after filtering repeated lines.
        var sentences: [TranscriptParagraphs.Sentence] = []
        for part in reading.sentences {
            if let last = sentences.indices.last,
               part.startMilliseconds - sentences[last].endMilliseconds < TranscriptParagraphs.paragraphPause,
               sentences[last].text.utf16.count + 1 + part.text.utf16.count <= TranscriptParagraphs.paragraphLength,
               !endsCaptionSentence(sentences[last].text) {
                let gap = separator(between: sentences[last].text, and: part.text)
                sentences[last].text += gap + part.text
                sentences[last].endMilliseconds = max(sentences[last].endMilliseconds, part.endMilliseconds)
            } else {
                sentences.append(.init(text: part.text, startMilliseconds: part.startMilliseconds, endMilliseconds: part.endMilliseconds))
            }
        }
        return sentences
    }
}
