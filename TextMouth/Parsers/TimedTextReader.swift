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
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: byteLimit + 1) ?? Data()
        guard data.count <= byteLimit else { throw TimedTextError.tooLarge(byteLimit: byteLimit) }
        return try read(data, as: format)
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
        let decoded = try TextFileDecoder.readDecodedText(at: url, format: format, policy: policy)
        let paragraphs = try bookParagraphs(decoded.text, as: captions)
        return (paragraphs.map(MarkdownLiteral.escaped).joined(separator: "\n\n"), decoded.guessedEncodingIdentifier)
    }

    /// Use the normal cue readers after the book's decoder has chosen an encoding.
    /// Keep line boundaries just long enough to distinguish a rolling display
    /// from two adjacent speakers saying the same words.
    package static func bookParagraphs(_ text: String, as format: TimedTextFormat) throws -> [String] {
        guard let lines = TimedTextMarkup.Lines(bytes: Array(text.utf8)) else {
            throw TimedTextError.notTimedText(format)
        }
        let document: TimedTextDocument
        switch format {
        case .webVTT:
            document = try WebVTTReader.read(lines: lines, keepingLines: true)
        case .subRip:
            guard !WebVTTReader.hasSignature(lines) else { throw TimedTextError.notTimedText(format) }
            document = try SubRipReader.read(lines: lines, keepingLines: true)
        case .podcastJSON:
            throw TimedTextError.notTimedText(format)
        }
        return TranscriptParagraphs.paragraphs(of: joinedFragments(document)).flatMap {
            boundedParagraphs(joined($0.map(\.text)))
        }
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
    private static func endsCaptionSentence(_ text: String) -> Bool {
        TimedTextCue.endsSentence(text) || text.last.map { "。！？؟".contains($0) } == true
    }

    /// Transcript layout puts a long cue on its own. A book can break it
    /// further, preferring a word boundary and never dividing a character.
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
            while end < rest.endIndex {
                let character = rest[end]
                if character == " " { space = end }
                length += character.utf16.count
                if length > limit && end != rest.startIndex { break }
                rest.formIndex(after: &end)
            }
            let cut = end == rest.endIndex ? end : space ?? end
            result.append(String(rest[..<cut]))
            rest = rest[cut...].drop(while: { $0 == " " })
        }
        return result
    }

    /// Read just the new lines of each rolling caption. A typical sequence is
    /// A, A/B, B, B/C. Compare with the previous *display*, even when it
    /// added nothing, and only across a small timing gap. Search at most
    /// three lines of overlap so long, repetitive cues still take linear time.
    private static func newText(in cue: TimedTextCue, after previous: TimedTextCue?) -> String {
        // Cap the array too. One long cue can have millions of short lines.
        let lines = cue.text.split(separator: "\n", maxSplits: 3)
        guard lines.count <= 3 else { return cue.text.replacingOccurrences(of: "\n", with: " ") }
        guard let previous, cue.startMilliseconds - previous.endMilliseconds <= 100,
              previous.lastVoice == nil, cue.lastVoice == nil, previous.voice == cue.voice else {
            return joined(lines)
        }
        let earlier = previous.text.split(separator: "\n", maxSplits: 3)
        // A brief redisplay between two rolling cues can be a single
        // repeated line. Overlapping times alone do not prove a repeat.
        let isFlash = cue.endMilliseconds - cue.startMilliseconds <= 100
        if earlier.count > 1 || lines.count > 1 || isFlash {
            for count in stride(from: min(3, earlier.count, lines.count), through: 1, by: -1)
            where earlier.suffix(count).elementsEqual(lines.prefix(count)) {
                // A leading dash marks a turn in dialogue. Two people can
                // say the same thing even across a change of display.
                if lines.prefix(count).contains(where: { $0.unicodeScalars.first?.properties.isDash == true }) { break }
                return joined(lines.dropFirst(count))
            }
        }
        return joined(lines)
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
