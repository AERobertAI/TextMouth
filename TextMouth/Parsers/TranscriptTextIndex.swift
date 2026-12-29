import Foundation

/// A paragraph's start on the book's playback timeline (FR27). A whole
/// comment on its own line is silent even in readers predating the marker.
/// Keep integer milliseconds, as in the sentence index and transcript.json.
package enum MarkdownTranscriptTime {
    package static let prefix = "<!-- time: "
    private static let suffix = "ms -->"

    /// The line immediately before a paragraph of transcript text.
    package static func marker(_ milliseconds: Int) -> String {
        prefix + String(milliseconds) + suffix
    }

    /// An HTML comment missing its closing bracket can swallow every
    /// sentence up to the next marker. Check the source before the edit
    /// treats those missing words as deliberate deletions.
    package static func hasUnclosedMarker(in markdown: String) -> Bool {
        markdown.utf8.split(whereSeparator: { $0 == 10 || $0 == 13 }).contains { line in
            let start = line.drop(while: { $0 == 32 || $0 == 9 })
            return start.starts(with: prefix.utf8) && start.firstRange(of: "-->".utf8) == nil
        }
    }

    /// Undo one generated prefix, keeping any words that an editor has
    /// joined to its line. Drop only a line holding just the comment.
    package static func contentLine(_ line: String) -> String? {
        guard line.hasPrefix(prefix), let close = line.firstRange(of: "-->"),
              milliseconds(in: String(line[..<close.upperBound])) != nil else { return line }
        let rest = line[close.upperBound...]
        return rest.isEmpty ? nil : String(rest)
    }

    /// Accept just the writer's spelling, including zero. A hand-written
    /// comment, an overflow or a line with words after it is no time.
    package static func milliseconds(in line: String) -> Int? {
        guard line.hasPrefix(prefix) else { return nil }
        let comment = line.trimmingCharacters(in: .newlines)
        guard comment.hasSuffix(suffix),
              let value = Int(comment.dropFirst(prefix.count).dropLast(suffix.count)),
              value >= 0, marker(value) == comment else { return nil }
        return value
    }
}

// MARK: - The Transcript Text in a Content Index

/// A transcribed audiobook's transcript text, as its content index records
/// it (FR05): the text's own index, the stretch of each chapter's audio each
/// of its sentences was heard in, and what the text was written from.
///
/// An audiobook's content index stays its audio index, chapter for chapter
/// and second for second: its positions and bookmarks count time, as they
/// always have, and the book plays as it always did. The transcript text is
/// laid over it, the way a DAISY book's text is laid over its audio: one
/// chapter of text for each chapter of audio, written into the package's
/// content.md (a heading per chapter, a paragraph per few sentences), and
/// each sentence aligned with the stretch of its chapter's audio it was
/// heard in, so a place in the text has a time and a time has a place in
/// the text (`TranscriptText`). The text is derived: transcript.json is its
/// source, content.md its cache, fingerprinted as a text book's cache is
/// (TODO T07), and either can be written again from the transcript.
package struct BookContentTranscriptIndex: Codable, Hashable, Sendable {
    /// How the text is written from a transcript and aligned with the audio.
    /// A change to the reading text or alignment changes this version, and each transcribed book's
    /// text is then written again from its transcript.json as it opens.
    /// 1.1.0 (October 23, 2026) escapes only what the reader needs, so a
    /// transcript's text reads in an editor as it was heard; every
    /// transcribed book's text is written again once as it opens.
    /// FR27 deliberately keeps this version. The optional time comments
    /// change neither and must not cause a rebuild on either device.
    /// FR113 keeps it as well: only the text of a book with passages that no
    /// audio reads changes, and `lacksPassages` finds those.
    package static let currentVersion = "1.1.0"

    /// The version of the writing and alignment this index was made by.
    package var version: String
    /// The transcript the text was written from, as the book's record notes
    /// it (`BookState.transcript`).
    package var transcript: TranscriptNote
    /// The transcript.json the text was written from (the source) and the
    /// content.md it was written into (the cache), as each was then.
    package var textCacheFingerprint: TextCacheFingerprint
    /// Each audio file the transcript describes, with its fingerprint when
    /// it was transcribed: a file whose size or contents differ now has
    /// changed since, and the text no longer describes the book's audio.
    package var audioFiles: [TranscriptAudioFile]
    /// The words in the transcript text, as a text book's index counts them.
    package var totalWordCount: Int
    /// The transcript text's length in UTF-16 units.
    package var totalCharacterCount: Int
    /// One entry for each chapter of the audio index, in order.
    package var chapters: [BookContentTranscriptChapterIndex]

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(
        version: String,
        transcript: TranscriptNote,
        textCacheFingerprint: TextCacheFingerprint,
        audioFiles: [TranscriptAudioFile],
        totalWordCount: Int,
        totalCharacterCount: Int,
        chapters: [BookContentTranscriptChapterIndex]
    ) {
        self.version = version
        self.transcript = transcript
        self.textCacheFingerprint = textCacheFingerprint
        self.audioFiles = audioFiles
        self.totalWordCount = totalWordCount
        self.totalCharacterCount = totalCharacterCount
        self.chapters = chapters
    }

    /// Whether this index was made by the current writing and alignment.
    package var isCurrent: Bool {
        version == Self.currentVersion
    }

    /// The transcript text's own index, laid out as a text book's: its
    /// chapters, headings, and counts, with the fingerprints of the files it
    /// came from. A load checks the parsed content.md against it as it
    /// checks a text book's (`BookContentIndex.alignmentFailure`), and the
    /// transcript's text is read with it.
    package var readingIndex: BookContentIndex {
        BookContentIndex(
            version: BookContentIndex.currentVersion,
            kind: .text,
            format: .markdown,
            generatedAt: transcript.createdAt,
            totalWordCount: totalWordCount,
            totalCharacterCount: totalCharacterCount,
            totalAudioDuration: nil,
            audioLayout: nil,
            chapters: chapters.map(\.text),
            textCacheFingerprint: textCacheFingerprint
        )
    }

    /// Why this index cannot be trusted with the audio index `audio`, the
    /// book's own, or nil when it can: it must be current, give each of the
    /// audio's chapters one entry, pass validation as a text index of its
    /// own, and place each chapter's sentences in order inside the
    /// chapter's text and time. The reason names the first offending field
    /// and never quotes the book's text.
    package func validationFailure(against audio: BookContentIndex) -> String? {
        if !isCurrent {
            return "transcript.version \(String(reflecting: version)) is not the current "  // l10n: no (an index's damage reason for the debug log, English by question 3)
                + String(reflecting: Self.currentVersion)
        }
        if chapters.count != audio.chapters.count {
            return "transcript.chapters has \(chapters.count) entries, but the audio has \(audio.chapters.count) chapters"  // l10n: no (an index's damage reason for the debug log, English by question 3)
        }
        if let failure = readingIndex.validationFailure(for: .markdown, audioBaseURL: nil) {
            return "transcript: \(failure)"
        }
        for (number, chapter) in chapters.enumerated() {
            if let failure = chapter.sentenceFailure(field: "transcript.chapters[\(number)]") {
                return failure
            }
        }
        return nil
    }

    /// This index's chapter `chapterIndex`, or nil when there is none.
    package func chapter(_ chapterIndex: Int) -> BookContentTranscriptChapterIndex? {
        chapters.indices.contains(chapterIndex) ? chapters[chapterIndex] : nil
    }

    /// An earlier TextMouth can rewrite a chapter without the passage
    /// markers. Compare the whole count, even if another chapter kept its
    /// markers. Only a narration can have these additional paragraphs.
    package var lacksPassages: Bool {
        guard let source = transcript.source, source.knownOrigin == .narration else { return false }
        return chapters.lazy.flatMap(\.sentences).count { $0.unrecorded != nil } != (source.passages ?? 0)
    }
}

/// One audio file a transcript describes, as the transcript text's index
/// keeps it: its place in the book and its fingerprint when transcribed.
package struct TranscriptAudioFile: Codable, Hashable, Sendable {
    /// The file's path relative to the book's audio folder, or, for a book
    /// of one file, its name (`TranscriptFile.path`).
    package var path: String
    /// The file as it was when transcribed.
    package var fingerprint: FileFingerprint
}

extension Transcript {
    /// The audio files this transcript describes, with their fingerprints
    /// when they were transcribed.
    package var audioFiles: [TranscriptAudioFile] {
        files.map { TranscriptAudioFile(path: $0.path, fingerprint: $0.fingerprint) }
    }
}

/// One chapter of a transcribed audiobook's transcript text.
package struct BookContentTranscriptChapterIndex: Codable, Hashable, Sendable {
    /// The chapter's text as a text book's index records a chapter: its
    /// place in the transcript text, length, words, and headings.
    package var text: BookContentChapterIndex
    /// The chapter's sentences, in order, each where it lies in the
    /// chapter's text and when it was heard in the chapter's audio. In a
    /// narrated book, the passages that the narrator left out stand among
    /// them (`BookContentSentenceIndex.unrecorded`).
    package var sentences: [BookContentSentenceIndex]

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(text: BookContentChapterIndex, sentences: [BookContentSentenceIndex]) {
        self.text = text
        self.sentences = sentences
    }

    /// Why the sentences cannot be trusted, naming the first offending one
    /// after `field`, or nil when each lies, in order, inside the chapter's
    /// text, and starts no earlier than the one before it.
    fileprivate func sentenceFailure(field: String) -> String? {
        var previousEnd = 0
        var previousStart = 0
        for (number, sentence) in sentences.enumerated() {
            let field = "\(field).sentences[\(number)]"
            // The length is compared before the subtraction, which it keeps
            // from overflowing; the two numbers came from a file, so the
            // message words them and never adds them.
            if sentence.characterCount <= 0 || sentence.characterOffset < previousEnd
                || sentence.characterCount > text.characterCount
                || sentence.characterOffset > text.characterCount - sentence.characterCount {
                return "\(field) starts at character \(sentence.characterOffset) and is \(sentence.characterCount) long, "  // l10n: no (an index's damage reason for the debug log, English by question 3)
                    + "outside \(previousEnd) through \(text.characterCount)"  // l10n: no (an index's damage reason for the debug log, English by question 3)
            }
            if sentence.startMilliseconds < previousStart || sentence.endMilliseconds < sentence.startMilliseconds {
                return "\(field) runs from \(sentence.startMilliseconds) to \(sentence.endMilliseconds) ms, "  // l10n: no (an index's damage reason for the debug log, English by question 3)
                    + "before \(previousStart) or backwards"  // l10n: no (an index's damage reason for the debug log, English by question 3)
            }
            previousEnd = sentence.characterOffset + sentence.characterCount
            previousStart = sentence.startMilliseconds
        }
        return nil
    }
}

/// One sentence of a chapter's transcript text and the stretch of the
/// chapter's audio it was heard in, the way a DAISY book's synchronization
/// pairs a phrase of text with a clip of audio.
///
/// The index writes a sentence as four whole numbers, since a long book
/// holds tens of thousands: its UTF-16 offset and length in the chapter's
/// text, and its start and end in milliseconds from the chapter's start, as
/// the chapter plays (a segmented chapter's clips one after another), as in
/// `[1204, 61, 95040, 99300]`.
///
/// A whole passage that the recording of a narrated book leaves out (FR113)
/// is an entry too, at the moment between two phrases where it is read. It
/// lasts no time, and a fifth number says what it is, as in
/// `[1266, 140, 99300, 99300, 1]`. An earlier TextMouth reads the four
/// numbers and passes over the fifth, so the passage's words have their
/// place and their time there too.
/// A sixth field, present only for a passage with equations, keeps their
/// marks relative to its words. Older readers pass over this field too.
package struct BookContentSentenceIndex: Hashable, Sendable {
    /// Where the sentence begins in its chapter's text, in UTF-16 units.
    package var characterOffset: Int
    /// The sentence's length in UTF-16 units.
    package var characterCount: Int
    /// When the sentence begins in the chapter's audio, in milliseconds.
    package var startMilliseconds: Int
    /// When it ends, in milliseconds.
    package var endMilliseconds: Int
    /// What a passage that no audio reads is; nil for a sentence.
    package var unrecorded: TranscriptPassage.Kind?
    /// Ends relative to this passage, measured in UTF-16 units.
    package var equations: [EquationMark]?
    /// Whether it is a passage at which the recording gives way to the
    /// voice. A heading right over recorded words is not: the narrator says
    /// what begins there in other words.
    package var stopsRecording: Bool { unrecorded != nil && unrecorded != .heading }

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(
        characterOffset: Int, characterCount: Int, startMilliseconds: Int, endMilliseconds: Int,
        unrecorded: TranscriptPassage.Kind? = nil, equations: [EquationMark]? = nil
    ) {
        self.characterOffset = characterOffset
        self.characterCount = characterCount
        self.startMilliseconds = startMilliseconds
        self.endMilliseconds = endMilliseconds
        self.unrecorded = unrecorded
        self.equations = equations
    }

    /// Where the sentence ends in its chapter's text, in UTF-16 units.
    package var characterEnd: Int {
        characterOffset + characterCount
    }
}

extension BookContentSentenceIndex: Codable {
    /// Reads a sentence as the index writes it: four whole numbers, and a
    /// fifth for a passage that no audio reads. Older passages end there.
    package init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        characterOffset = try container.decode(Int.self)
        characterCount = try container.decode(Int.self)
        startMilliseconds = try container.decode(Int.self)
        endMilliseconds = try container.decode(Int.self)
        unrecorded = try container.isAtEnd ? nil : container.decode(TranscriptPassage.Kind.self)
        equations = try container.isAtEnd ? nil : container.decode([EquationMark].self)
    }

    /// Writes a sentence as four whole numbers, and a passage as five.
    /// Only a passage containing math needs a sixth field.
    package func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(characterOffset)
        try container.encode(characterCount)
        try container.encode(startMilliseconds)
        try container.encode(endMilliseconds)
        if let unrecorded { try container.encode(unrecorded) }
        if unrecorded != nil, let equations { try container.encode(equations) }
    }
}

// MARK: - The Text and Its Timing

/// A transcribed audiobook's transcript text, ready to show: each chapter's
/// reading text, parsed from content.md, with the sentences of its index,
/// which give a place in the text a time in the chapter's audio and a time a
/// place in the text (FR05).
///
/// The cursor follows the narration sentence by sentence: a time places it
/// at the start of the sentence being heard, or, in a pause, of the sentence
/// about to be, since the recognizer counts a pause as part of the word after
/// it; and a place in the text has the time its sentence begins, so playing
/// from a place in the text starts that sentence. Text before a chapter's
/// first sentence, its heading, has the chapter's start.
///
/// All the passages that a narrator left out between two sentences share one
/// time with the sentence after them (FR113), and the time alone means that
/// sentence, on every version of TextMouth. So a place in a passage also
/// says which (`TranscriptPassagePlace`).
///
/// An audiobook's reader keeps its cursor in time (`ReaderViewModel`'s
/// audio cursor counts `ReaderViewModel.audioCharsPerSecond` characters a
/// second), which `textOffset(atAudioOffset:inChapter:)` and
/// `audioOffset(atTextOffset:inChapter:)` convert.
///
/// An object, though it is used as a value: nothing in it ever changes, so
/// every holder can share one, and the many types that hold a document's
/// content copy one reference for it and not the twenty of its index (R08).
package final class TranscriptText: Sendable {
    /// Each chapter's reading text, parsed from content.md, in the order of
    /// the audio's chapters.
    package let chapters: [Chapter]
    /// The transcript text's index, with each chapter's sentences.
    package let index: BookContentTranscriptIndex
    /// Computed once from the stored fingerprints. A move or a new file
    /// date leaves this alone, while a new performance changes it.
    private let recordingDigest: String
    /// Runs of consecutive passages at one boundary, by chapter. Most
    /// chapters have few or none, even when they hold many sentences.
    private let stops: [[ClosedRange<Int>]]

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(chapters: [Chapter], index: BookContentTranscriptIndex) {
        self.chapters = chapters
        self.index = index
        // A cut sentence can need a named place even in a recording
        // with no omitted passages. Only the latter stop the player.
        recordingDigest = Self.recordingDigest(of: index.audioFiles)
        stops = index.transcript.source?.passages == nil ? [] : index.chapters.map { Self.passageRanges(among: $0.sentences) }
    }

    /// Make the runs once, while loading the immutable text. A heading
    /// between passages breaks a run, even when they all share a time.
    private static func passageRanges(among entries: [BookContentSentenceIndex]) -> [ClosedRange<Int>] {
        var ranges: [ClosedRange<Int>] = []
        var next = 0
        while next < entries.count {
            let start = next
            next += 1
            guard entries[start].stopsRecording else { continue }
            while next < entries.count, entries[next].stopsRecording,
                  entries[next].startMilliseconds == entries[start].startMilliseconds {
                next += 1
            }
            ranges.append(start...(next - 1))
        }
        return ranges
    }

    /// The runs of entries in this chapter that take the voice's turn.
    package func passageRanges(inChapter chapter: Int) -> [ClosedRange<Int>] {
        stops.indices.contains(chapter) ? stops[chapter] : []
    }

    /// The reading text of chapter `chapterIndex`, or nil when there is none.
    package func chapterText(_ chapterIndex: Int) -> String? {
        chapters.indices.contains(chapterIndex) ? chapters[chapterIndex].text : nil
    }

    /// The sentence of chapter `chapterIndex` heard `milliseconds` into the
    /// chapter: the last to begin by then, or, past its end in a pause, the
    /// one after it. Nil before the chapter's first sentence, or for a
    /// chapter without sentences.
    package func sentence(atMilliseconds milliseconds: Int, inChapter chapterIndex: Int) -> BookContentSentenceIndex? {
        Self.sentence(atMilliseconds: milliseconds, among: index.chapter(chapterIndex)?.sentences ?? [])
    }

    /// The same sentence for a transcript just read from its file, before
    /// an index was saved. A pause belongs to the following sentence.
    ///
    /// Passages that no audio reads share their moment with the words after
    /// them, and the moment alone means those words. At a chapter's
    /// start, or when no recorded words share the moment, it means the
    /// first passage there.
    package static func sentence(
        atMilliseconds milliseconds: Int, among sentences: [BookContentSentenceIndex]
    ) -> BookContentSentenceIndex? {
        entry(atMilliseconds: milliseconds, among: sentences).map { sentences[$0] }
    }

    /// Which of `sentences` that is.
    private static func entry(atMilliseconds milliseconds: Int, among sentences: [BookContentSentenceIndex]) -> Int? {
        if milliseconds == 0, let first = sentences.first, first.unrecorded != nil, first.startMilliseconds == 0 {
            return 0
        }
        guard let last = lastIndex(in: sentences, where: { $0.startMilliseconds <= milliseconds }) else {
            return nil
        }
        let sentence = sentences[last]
        if milliseconds >= sentence.endMilliseconds, last + 1 < sentences.count,
           sentence.unrecorded == nil || milliseconds > sentence.startMilliseconds {
            return last + 1
        }
        guard sentence.unrecorded != nil else { return last }
        // Uncaptioned clips can separate two groups of passages. Stop at
        // this time, even if no recorded sentence separates the groups.
        let before = lastIndex(in: sentences) { $0.startMilliseconds < sentence.startMilliseconds }
        return before.map { $0 + 1 } ?? 0
    }

    /// Where in chapter `chapterIndex`'s text the narration is `seconds`
    /// into the chapter: the start of the sentence heard then
    /// (`sentence(atMilliseconds:inChapter:)`), or the chapter's start
    /// before its first sentence.
    package func textOffset(atChapterTime seconds: TimeInterval, inChapter chapterIndex: Int) -> Int {
        sentence(atMilliseconds: Transcript.milliseconds(seconds), inChapter: chapterIndex)?.characterOffset ?? 0
    }

    /// How far into chapter `chapterIndex`'s audio, in seconds, the place
    /// `offset` in its text was heard: the start of the sentence holding it,
    /// of the sentence after it when it lies between sentences, or of the
    /// last sentence's end past every sentence; the chapter's start before
    /// its first sentence.
    package func chapterTime(atTextOffset offset: Int, inChapter chapterIndex: Int) -> TimeInterval {
        Self.chapterTime(atTextOffset: offset, among: index.chapter(chapterIndex)?.sentences ?? [])
    }

    /// The time `chapterTime(atTextOffset:inChapter:)` gives in a chapter whose sentences are `sentences`, in order, for a
    /// text that has no index yet.
    package static func chapterTime(atTextOffset offset: Int, among sentences: [BookContentSentenceIndex]) -> TimeInterval {
        guard let holding = lastIndex(in: sentences, where: { $0.characterOffset <= offset }) else { return 0 }
        let sentence = sentences[holding]
        if offset < sentence.characterEnd {
            return Transcript.seconds(sentence.startMilliseconds)
        }
        if holding + 1 < sentences.count {
            return Transcript.seconds(sentences[holding + 1].startMilliseconds)
        }
        return Transcript.seconds(sentence.endMilliseconds)
    }

    /// Where in chapter `chapterIndex`'s text the narration is at
    /// `audioOffset`, a reader's audio cursor in that chapter, which counts
    /// `ReaderViewModel.audioCharsPerSecond` characters a second: the start
    /// of the sentence heard then (`sentence(atAudioOffset:inChapter:)`),
    /// or the chapter's start before its first sentence. A cursor that
    /// names its words, as `passage`, stands in those.
    package func textOffset(
        atAudioOffset audioOffset: Int, passage: TranscriptPassagePlace? = nil, inChapter chapterIndex: Int
    ) -> Int {
        guard let passage, let named = entry(passage.entry, inChapter: chapterIndex) else {
            return sentence(atAudioOffset: audioOffset, inChapter: chapterIndex)?.characterOffset ?? 0
        }
        return named.characterOffset + min(max(0, passage.offset), named.characterCount)
    }

    /// The sentence of chapter `chapterIndex` heard at `audioOffset`, a
    /// reader's audio cursor in that chapter, which counts
    /// `ReaderViewModel.audioCharsPerSecond` characters a second
    /// (`sentence(atMilliseconds:inChapter:)`). The reader's text is shown
    /// around its start, and Where Am I quotes it, so both name the same
    /// sentence.
    package func sentence(atAudioOffset audioOffset: Int, inChapter chapterIndex: Int) -> BookContentSentenceIndex? {
        let seconds = AudioBookParser.time(forCharacterOffset: audioOffset)
        return sentence(atMilliseconds: Transcript.milliseconds(seconds), inChapter: chapterIndex)
    }

    /// The words of the sentence of chapter `chapterIndex` heard at
    /// `audioOffset` (`sentence(atAudioOffset:inChapter:)`), as the
    /// chapter's reading text holds them, or all of those that the cursor
    /// names, as `passage`. Nil before the chapter's first sentence, for a
    /// chapter without sentences or text, and for a sentence reaching past
    /// the end of the text.
    package func sentenceText(
        atAudioOffset audioOffset: Int, passage: TranscriptPassagePlace? = nil, inChapter chapterIndex: Int
    ) -> String? {
        (passage.flatMap { entry($0.entry, inChapter: chapterIndex) }
            ?? sentence(atAudioOffset: audioOffset, inChapter: chapterIndex))
            .flatMap { text(of: $0, inChapter: chapterIndex) }
    }

    /// The words that a cursor at the start of chapter `chapterIndex` has to
    /// name, so that it means the heading there and not the front matter
    /// before it (`TranscriptPassage.Kind.front`). Nil without any.
    package func headingPlace(inChapter chapterIndex: Int) -> TranscriptPassagePlace? {
        let opening = index.chapter(chapterIndex)?.sentences.prefix { $0.startMilliseconds == 0 } ?? []
        guard let last = opening.lastIndex(where: { $0.unrecorded == .front }) else { return nil }
        // Words that begin only later follow audio without any, which is
        // heard first: from the end of the front matter on.
        return last + 1 < opening.endIndex
            ? TranscriptPassagePlace(entry: last + 1, offset: 0)
            : TranscriptPassagePlace(entry: last, offset: opening[last].characterCount)
    }

    /// The words of `entry`, a sentence or a passage of chapter
    /// `chapterIndex`; nil when they reach past the end of the text.
    package func text(of entry: BookContentSentenceIndex, inChapter chapterIndex: Int) -> String? {
        guard let text = chapterText(chapterIndex), entry.characterEnd <= text.utf16Length else { return nil }
        let start = text.index(atUTF16Offset: entry.characterOffset)
        let end = text.index(atUTF16Offset: entry.characterEnd)
        return String(text[start..<end])
    }

    /// Sentence or passage `number` of chapter `chapterIndex`, or nil when
    /// there is none.
    private func entry(_ number: Int, inChapter chapterIndex: Int) -> BookContentSentenceIndex? {
        guard let entries = index.chapter(chapterIndex)?.sentences, entries.indices.contains(number) else { return nil }
        return entries[number]
    }

    /// The reader's audio cursor in chapter `chapterIndex` for the place
    /// `offset` in its text: the time that place was heard
    /// (`chapterTime(atTextOffset:inChapter:)`), as the audio cursor counts it.
    package func audioOffset(atTextOffset offset: Int, inChapter chapterIndex: Int) -> Int {
        AudioBookParser.characterOffset(forTime: chapterTime(atTextOffset: offset, inChapter: chapterIndex))
    }

    // MARK: Places in Passages Without a Recording

    /// The words that a cursor at `audioOffset` has to name, so that it
    /// means the place `offset` in chapter `chapterIndex`'s text: those of
    /// a passage or cut sentence, or the first words following it
    /// where the time alone means other words. Nil when the time is enough.
    package func passage(
        atTextOffset offset: Int, heardAt audioOffset: Int, inChapter chapterIndex: Int
    ) -> TranscriptPassagePlace? {
        let sentences = index.chapter(chapterIndex)?.sentences ?? []
        guard !sentences.isEmpty else { return nil }
        let entry = min(Self.entry(atTextOffset: offset, among: sentences), sentences.count - 1)
        let words = sentences[entry]
        if words.unrecorded != nil || words.startMilliseconds == words.endMilliseconds {
            let inside = max(offset, words.characterOffset) - words.characterOffset
            return TranscriptPassagePlace(entry: entry, offset: min(inside, words.characterCount))
        }
        guard entry > 0 else { return nil }
        // Text starts with the cut words at zero unless the listener
        // chose the sentence that still has its recording.
        let previous = sentences[entry - 1]
        guard previous.unrecorded == nil
                ? previous.endMilliseconds == 0 && audioOffset == 0
                : sentence(atAudioOffset: audioOffset, inChapter: chapterIndex) != words
        else { return nil }
        return TranscriptPassagePlace(entry: entry, offset: 0)
    }

    /// Whether the place `offset` in chapter `chapterIndex`'s text is in a
    /// passage that no audio reads, or in the space before one.
    package func isUnrecorded(atTextOffset offset: Int, inChapter chapterIndex: Int) -> Bool {
        let sentences = index.chapter(chapterIndex)?.sentences ?? []
        return entry(min(Self.entry(atTextOffset: offset, among: sentences), sentences.count - 1), inChapter: chapterIndex)?
            .unrecorded != nil
    }

    /// When the words that `place` names are read, in seconds into chapter
    /// `chapterIndex`: exactly, where a cursor counts only whole ticks.
    package func chapterTime(of place: TranscriptPassagePlace, inChapter chapterIndex: Int) -> TimeInterval? {
        entry(place.entry, inChapter: chapterIndex).map { Transcript.seconds($0.startMilliseconds) }
    }

    /// The passages that a narrator's recording comes to next, and gives way
    /// to (`BookContentSentenceIndex.stopsRecording`), from a reader's cursor
    /// in chapter `chapterIndex` on; nil when there are none.
    package func passageTurn(
        atAudioOffset audioOffset: Int, passage: TranscriptPassagePlace?, inChapter chapterIndex: Int
    ) -> TranscriptPassageTurn? {
        let runs = passageRanges(inChapter: chapterIndex)
        guard !runs.isEmpty else { return nil }
        let entries = index.chapter(chapterIndex)?.sentences ?? []
        let named = passage.flatMap { entries.indices.contains($0.entry) ? $0 : nil }
        let time = named.map { entries[$0.entry].startMilliseconds }
            ?? Transcript.milliseconds(AudioBookParser.time(forCharacterOffset: audioOffset))
        // A passage read to its end is past.
        let from = named.map { $0.offset < entries[$0.entry].characterCount ? $0.entry : $0.entry + 1 }
            ?? Self.entry(atMilliseconds: time, among: entries) ?? 0
        // A resume in the middle of a run reads only what remains.
        guard let run = Self.nextRun(in: runs, among: entries, from: from, atOrAfter: time) else { return nil }
        let start = entries[run.lowerBound].startMilliseconds
        return TranscriptPassageTurn(
            entries: max(from, run.lowerBound)...run.upperBound, time: Transcript.seconds(start), isNow: start == time
        )
    }

    /// The first passage at a cut, or nil if a new transcript has moved it.
    package func firstPassage(atMilliseconds time: Int, inChapter chapter: Int) -> BookContentSentenceIndex? {
        let runs = passageRanges(inChapter: chapter)
        guard let entries = index.chapter(chapter)?.sentences,
              let run = Self.nextRun(in: runs, among: entries, from: 0, atOrAfter: time) else { return nil }
        let passage = entries[run.lowerBound]
        return passage.startMilliseconds == time ? passage : nil
    }

    /// Both the entry numbers and the times are in reading order. Skip
    /// runs that end before the cursor or start before the recording.
    private static func nextRun(
        in runs: [ClosedRange<Int>], among entries: [BookContentSentenceIndex], from: Int, atOrAfter time: Int
    ) -> ClosedRange<Int>? {
        let past = lastIndex(in: runs) { $0.upperBound < from || entries[$0.lowerBound].startMilliseconds < time }
        let next = past.map { $0 + 1 } ?? 0
        return runs.indices.contains(next) ? runs[next] : nil
    }

    /// `place`, which a reader's audio cursor at `audioOffset` in chapter
    /// `chapterIndex` names, as the record of that cursor's place keeps it.
    package func mark(
        of place: TranscriptPassagePlace, at audioOffset: Int, inChapter chapterIndex: Int
    ) -> TranscriptPassageMark? {
        entry(place.entry, inChapter: chapterIndex).flatMap { identity(of: $0, inChapter: chapterIndex) }.map {
            TranscriptPassageMark(
                chapter: chapterIndex, cursor: audioOffset, entry: place.entry, offset: place.offset,
                words: $0
            )
        }
    }

    /// What a record of the cursor `audioOffset` in chapter `chapterIndex`
    /// keeps of the words at `offset` in its text, which are heard then
    /// (`passage(atTextOffset:heardAt:inChapter:)`).
    package func mark(
        atTextOffset offset: Int, heardAt audioOffset: Int, inChapter chapterIndex: Int
    ) -> TranscriptPassageMark? {
        passage(atTextOffset: offset, heardAt: audioOffset, inChapter: chapterIndex)
            .flatMap { mark(of: $0, at: audioOffset, inChapter: chapterIndex) }
    }

    /// Where `mark`, which stands beside the place `audioOffset` in chapter
    /// `chapterIndex`, is in this text. Nil when the place has moved since,
    /// or the words don't stand at its moment any more: then only the time
    /// says where it is.
    package func place(
        of mark: TranscriptPassageMark, at audioOffset: Int, inChapter chapterIndex: Int
    ) -> TranscriptPassagePlace? {
        guard mark.belongs(toChapter: chapterIndex, cursor: audioOffset) else { return nil }
        let entries = index.chapter(chapterIndex)?.sentences ?? []
        // The cursor counts whole ticks, and stays a tick short of the end
        // of its chapter, so it can be up to two away from the words' moment.
        let time = Transcript.milliseconds(AudioBookParser.time(forCharacterOffset: audioOffset))
        let reach = Transcript.milliseconds(AudioBookParser.time(forCharacterOffset: 2))
        /// The time window permits rounding of the cursor, never a move
        /// of the actual paragraph, whose precise time is in its identity.
        func holdsWords(_ number: Int) -> Bool {
            abs(entries[number].startMilliseconds - time) < reach
                && identity(of: entries[number], inChapter: chapterIndex) == mark.words
        }
        // An edit elsewhere in the chapter changes the numbers and not these
        // words. Of several with the same words none is picked.
        var found: Int?
        if entries.indices.contains(mark.entry), holdsWords(mark.entry) {
            found = mark.entry
        } else {
            let earlier = Self.lastIndex(in: entries) { $0.startMilliseconds <= time - reach }
            for number in entries.indices[(earlier.map { $0 + 1 } ?? 0)...] {
                if entries[number].startMilliseconds - time >= reach { break }
                guard holdsWords(number) else { continue }
                guard found == nil else { return nil }
                found = number
            }
        }
        return found.map {
            TranscriptPassagePlace(entry: $0, offset: min(max(0, mark.offset), entries[$0].characterCount))
        }
    }

    /// An edit before the passage may renumber it. Bind the words to
    /// their role and exact boundary in this recording, leaving out the
    /// number so the same passage can still be found after such an edit.
    private func identity(of entry: BookContentSentenceIndex, inChapter chapterIndex: Int) -> String? {
        guard let words = text(of: entry, inChapter: chapterIndex) else { return nil }
        return Self.identity(of: words, kind: entry.unrecorded, at: entry.startMilliseconds, recording: recordingDigest)
    }

    /// The same recording on either side of a rename or a change to tags.
    package static func recordingDigest(of files: [TranscriptAudioFile]) -> String {
        digest(of: files.map { $0.fingerprint.mp3PlaybackDigest ?? $0.fingerprint.digest }.joined(separator: "\n"))
    }

    /// The editor renews a mark only where the same passage survived.
    package static func identity(of words: String, kind: TranscriptPassage.Kind?, at time: Int, recording: String) -> String {
        digest(of: "\(recording)|\(kind?.rawValue ?? 0)|\(time)|\(words)")
    }

    /// Only the digest leaves the book.
    private static func digest(of words: String) -> String {
        FingerprintHasher.md5.digestOfData(Data(words.utf8))
    }

    /// Which of `sentences`, in order, holds the place `offset` in their
    /// text, or follows it when it lies between two; their number past them.
    package static func entry(atTextOffset offset: Int, among sentences: [BookContentSentenceIndex]) -> Int {
        lastIndex(in: sentences) { $0.characterEnd <= offset }.map { $0 + 1 } ?? 0
    }

    /// The last index of ordered sentences or chapters at which
    /// `isBefore` holds, found by halving: `isBefore` holds for a leading
    /// run of them and for none after. Nil when it holds for none.
    package static func lastIndex<Element>(
        in entries: [Element],
        where isBefore: (Element) -> Bool
    ) -> Int? {
        var low = 0
        var high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if isBefore(entries[middle]) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 ? low - 1 : nil
    }
}
