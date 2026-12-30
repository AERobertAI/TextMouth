import Foundation
import TextMouthParsers

/// Writes a transcribed audiobook's transcript text (FR05): lays the
/// transcript's sentences over the book's audio chapters, writes them into
/// the package's content.md, a heading per chapter and a paragraph per few
/// sentences, and indexes the text written, each sentence with its place in
/// the text and its stretch of the chapter's audio
/// (`BookContentTranscriptIndex`).
///
/// A transcript is kept file by file, as the recognizer heard each file,
/// while a book is read chapter by chapter: a chapter is a whole file, a
/// stretch of one (an M4B's chapter markers), or, in a segmented book such
/// as a DAISY book, a list of clips across files. Each sentence goes to the
/// chapter that plays the most of it, so one whose start the recognizer
/// placed in the pause before a chapter, which it counts as part of the
/// sentence's first word, still opens that chapter; and it is timed from the
/// chapter's start as playback counts it (`AudioClipChain`). A sentence that
/// no chapter plays, as in audio a book's navigation skips, is left out.
///
/// What a book's narrator left out (`Transcript.passages`, FR113) stands
/// among the sentences, each passage a paragraph of its own, at the moment
/// where it is read.
enum TranscriptTextBuilder {
    /// The same sentence and paragraph layout as a standalone caption book.
    typealias ChapterSentence = TranscriptParagraphs.Sentence

    /// One chapter's transcript: its title and its sentences in order.
    struct ChapterTranscript: Equatable, Sendable {
        var title: String
        var sentences: [ChapterSentence]
        /// The chapter's start on the same timeline Search in Book uses.
        var bookStartMilliseconds = 0
    }

    // MARK: - Laying a Transcript over Chapters

    /// One stretch of an audio file that a chapter plays, with where it
    /// begins in the chapter, in milliseconds.
    private struct Stretch {
        /// The chapter playing it.
        var chapter: Int
        /// The file, as the transcript names it.
        var file: String
        /// Where the stretch begins in the file.
        var fileStart: Int
        /// Where it ends in the file, or nil when it plays to the file's end.
        var fileEnd: Int?
        /// Where it begins in the chapter.
        var chapterStart: Int

        /// How much of the file's stretch from `start` to `end` this
        /// stretch plays, in milliseconds.
        func overlap(from start: Int, to end: Int) -> Int {
            max(0, min(end, fileEnd ?? Int.max).clampedMinus(max(start, fileStart)))
        }

        /// Whether this stretch plays the file's moment `time`.
        func plays(_ time: Int) -> Bool {
            fileStart <= time && time < (fileEnd ?? Int.max)
        }

        /// `time`, a moment of the file, as a moment of the chapter, held
        /// inside this stretch.
        func chapterTime(of time: Int) -> Int {
            let elapsed = max(0, time.clampedMinus(fileStart))
            return chapterStart.clampedPlus(min(elapsed, fileEnd.map { $0.clampedMinus(fileStart) } ?? elapsed))
        }
    }

    /// Where the words of a chapter are in its transcript.
    enum SentenceAddress: Hashable, Sendable {
        /// A sentence: its file's place among the transcript's files, and
        /// its own among the file's sentences.
        case recorded(file: Int, sentence: Int)
        /// A passage that no audio reads: its place among those.
        case passage(Int)
    }

    /// One sentence of a transcript laid over a chapter, or one passage that
    /// no audio reads, with where it is in the transcript, so an edit of the
    /// chapter's text can be taken back into the transcript
    /// (`TranscriptEditing`).
    struct PlacedSentence: Equatable, Sendable {
        /// Where the sentence is in the transcript.
        var address: SentenceAddress
        /// The sentence as the chapter has it.
        var sentence: ChapterSentence
    }

    /// The transcript of each chapter of `audio`, the book's audio index,
    /// in order: each chapter's title and the sentences of `transcript` it
    /// plays. `bookFileName` names a single-file book's one file, as its
    /// transcript does.
    static func chapters(of transcript: Transcript, over audio: BookContentIndex, bookFileName: String) -> [ChapterTranscript] {
        let placed = placedSentences(of: transcript, over: audio, bookFileName: bookFileName)
        return audio.chapters.mapPairs(with: placed) { chapter, sentences in
            ChapterTranscript(
                title: chapter.title,
                sentences: sentences.map(\.sentence),
                bookStartMilliseconds: Transcript.milliseconds(AudioBookParser.time(forCharacterOffset: chapter.startCharacterOffset))
            )
        }
    }

    /// Book Settings needs just one readable sentence that the book plays.
    /// Stop there instead of placing and sorting the whole transcript again.
    static func containsMappedSentence(
        of transcript: Transcript, over audio: BookContentIndex, bookFileName: String,
        matching accepts: (String) -> Bool
    ) -> Bool {
        let byFile = Dictionary(grouping: stretches(of: audio, bookFileName: bookFileName), by: \.file)
        for file in transcript.files {
            guard let stretches = byFile[file.path] else { continue }
            for sentence in file.sentences where bestStretch(for: sentence, among: stretches) != nil {
                if accepts(sentence.text) { return true }
            }
        }
        return false
    }

    /// The sentences of `transcript` each chapter of `audio` plays, in the
    /// order the chapter plays them, each with where it is in the
    /// transcript; sentences heard at the same moment keep the transcript's
    /// order. A sentence no chapter plays is left out.
    ///
    /// The passages that no audio reads stand among them, each before the
    /// first sentence that begins no earlier. One whose clip the book
    /// doesn't have is left out.
    static func placedSentences(of transcript: Transcript, over audio: BookContentIndex, bookFileName: String) -> [[PlacedSentence]] {
        let stretches = stretches(of: audio, bookFileName: bookFileName)
        var placed: [[PlacedSentence]] = Array(repeating: [], count: audio.chapters.count)
        // First, so that sorting keeps each before what begins at its moment.
        if let passages = transcript.passages {
            let stretchesByChapter = Dictionary(grouping: stretches, by: \.chapter)
            for (number, passage) in passages.enumerated() {
                guard let clips = stretchesByChapter[passage.chapter], clips.indices.contains(passage.clip) else { continue }
                // Rounded by itself, a clip's end can come out a millisecond
                // after the start of the next, whose words the passage precedes.
                let next = clips.indices.contains(passage.clip + 1) ? clips[passage.clip + 1].chapterStart : Int.max
                let time = min(clips[passage.clip].chapterTime(of: passage.atMilliseconds), next)
                placed[passage.chapter].append(PlacedSentence(
                    address: .passage(number),
                    sentence: ChapterSentence(
                        text: passage.text, startMilliseconds: time, endMilliseconds: time,
                        unrecorded: passage.kind, equations: passage.equations
                    )
                ))
            }
        }
        let stretchesByFile = Dictionary(grouping: stretches, by: \.file)
        for (fileNumber, file) in transcript.files.enumerated() {
            let stretches = stretchesByFile[file.path] ?? []
            for (sentenceNumber, sentence) in file.sentences.enumerated() {
                guard let stretch = bestStretch(for: sentence, among: stretches) else { continue }
                placed[stretch.chapter].append(PlacedSentence(
                    address: .recorded(file: fileNumber, sentence: sentenceNumber),
                    sentence: ChapterSentence(
                        text: sentence.text,
                        startMilliseconds: stretch.chapterTime(of: sentence.startMilliseconds),
                        endMilliseconds: stretch.chapterTime(of: sentence.endMilliseconds)
                    )
                ))
            }
        }
        return placed.map { sentences in
            sentences.sortedStably { $0.sentence.startMilliseconds < $1.sentence.startMilliseconds }
        }
    }

    /// The stretch `sentence` is placed by: within the chapter whose
    /// stretches play the most of it, the one of them that plays the most;
    /// for a sentence lasting no time, the first stretch playing its start.
    /// Nil when no stretch plays any of it.
    private static func bestStretch(for sentence: TranscriptSentence, among stretches: [Stretch]) -> Stretch? {
        let start = sentence.startMilliseconds
        let end = sentence.endMilliseconds
        if start == end, let chapter = sentence.silentChapter {
            // A fully cut sentence can stand at a clip's exclusive end, or
            // away from its section where its sound was moved first.
            let own = stretches.filter { $0.chapter == chapter }
            return own.first { $0.fileStart <= start && ($0.fileEnd ?? Int.max) >= start } ?? own.first
        }
        guard end > start else { return stretches.first { $0.plays(start) } }
        var chapterOverlaps: [Int: Int] = [:]
        for stretch in stretches {
            chapterOverlaps[stretch.chapter] = (chapterOverlaps[stretch.chapter] ?? 0)
                .clampedPlus(stretch.overlap(from: start, to: end))
        }
        // The chapter playing the most, the earlier of two that play as much.
        guard let chapter = chapterOverlaps
            .filter({ $0.value > 0 })
            .max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) })?.key else { return nil }
        return stretches
            .filter { $0.chapter == chapter }
            .max { $0.overlap(from: start, to: end) < $1.overlap(from: start, to: end) }
    }

    /// The stretches of files the chapters of `audio` play, in chapter
    /// order, each with where it begins in its chapter, as playback times
    /// them: a segmented chapter's clips one after another
    /// (`AudioClipChain`), a multi-file book's whole files, and a single
    /// file's chapters at the starts the reader plays them from, the
    /// lengths of the chapters before each at
    /// `ReaderViewModel.audioCharsPerSecond` characters a second.
    private static func stretches(of audio: BookContentIndex, bookFileName: String) -> [Stretch] {
        if audio.audioLayout == .segmented, let segments = audio.restoredAudioSegments() {
            return segments.enumerated().flatMap { chapter, segment in
                // The chain's folder only names its clips' files, which are
                // matched here by their paths in the book instead.
                let chain = AudioClipChain(segment: segment, folder: URL(fileURLWithPath: "/", isDirectory: true))
                return segment.clips.indices.map { clip in
                    Stretch(
                        chapter: chapter,
                        file: segment.clips[clip].file,
                        fileStart: Transcript.milliseconds(chain.clips[clip].start),
                        fileEnd: chain.clips[clip].end.map(Transcript.milliseconds),
                        chapterStart: Transcript.milliseconds(chain.startTimes[clip])
                    )
                }
            }
        }
        if audio.audioLayout?.namesChapterFiles == true {
            return audio.chapters.enumerated().compactMap { chapter, entry in
                entry.audioFilePath.map { Stretch(chapter: chapter, file: $0, fileStart: 0, fileEnd: nil, chapterStart: 0) }
            }
        }
        // One file: one chapter, or chapters played one after another.
        var stretches: [Stretch] = []
        var charactersBefore = 0
        for (chapter, entry) in audio.chapters.enumerated() {
            let start = Transcript.milliseconds(AudioBookParser.time(forCharacterOffset: charactersBefore))
            charactersBefore = charactersBefore.clampedPlus(entry.characterCount)
            let end = chapter + 1 < audio.chapters.count
                ? Transcript.milliseconds(AudioBookParser.time(forCharacterOffset: charactersBefore))
                : nil
            stretches.append(Stretch(chapter: chapter, file: bookFileName, fileStart: start, fileEnd: end, chapterStart: 0))
        }
        return stretches
    }

    // MARK: - content.md

    /// The title a chapter's heading shows: its own, on one line, or, for a
    /// chapter without one, "Heading" and its number, counting from 1, so
    /// every chapter has a heading and none is dropped from content.md.
    static func headingTitle(of chapter: ChapterTranscript, number: Int) -> String {
        let title = chapter.title.whitespaceCollapsed
        return title.isEmpty ? "Heading \(number + 1)" : title  // l10n: no (stored in the book's content.md, which keeps its words as saved (question 9))
    }

    /// Group the chapter's sentences by length, count and gaps in speech.
    static func paragraphs(of sentences: [ChapterSentence]) -> [[ChapterSentence]] {
        TranscriptParagraphs.paragraphs(of: sentences)
    }

    /// Only an unrecorded opening heading can share the chapter title.
    /// A recorded sentence of the very same words keeps its own line.
    static func usesTitle(_ first: ChapterSentence?, title: String) -> Bool {
        guard let first, first.unrecorded == .heading else { return false }
        return first.text.utf16.elementsEqual(title.utf16)
    }

    /// content.md for `chapters`: each chapter begins with its chapter
    /// marker and a level-1 heading of its title, then its paragraphs, each
    /// one line of its sentences with a space between them.
    ///
    /// A transcript's text counts time, not characters, and it is read in an
    /// editor and on a braille display, so it is written with only the
    /// backslashes TextMouth's own reader needs
    /// (`MarkdownLiteral.minimallyEscaped` with `smartPunctuation`, and
    /// `guardingLineStart` for a line's start): Markdown's own characters,
    /// quotes, and runs of dashes or dots, which the reader would turn into
    /// curly quotes, dashes, and ellipses. Commas, a single period, a colon,
    /// and a question mark stay as they were heard. The reader then reads the
    /// text back as exactly the transcript's characters, so each sentence is
    /// found where it lies
    /// (`locate`).
    static func markdown(of chapters: [ChapterTranscript]) -> String {
        chapters.enumerated().map { number, chapter in
            let title = headingTitle(of: chapter, number: number)
            let opening = MarkdownCacheService.chapterMarker(title: title)
                + "\n# " + MarkdownLiteral.minimallyEscaped(title, smartPunctuation: true)
            // An unrecorded heading always occupies a paragraph of its own.
            let skip = usesTitle(chapter.sentences.first, title: title) ? 1 : 0
            let paragraphs = paragraphs(of: chapter.sentences).dropFirst(skip).compactMap { paragraph -> String? in
                guard let first = paragraph.first else { return nil }
                let start = chapter.bookStartMilliseconds.clampedPlus(first.startMilliseconds)
                // Joined first, so a run of dashes or dots across a join is
                // seen as the one piece the reader sees.
                let joined = paragraph.map(\.text).joined(separator: " ")
                let line = MarkdownLiteral.guardingLineStart(MarkdownLiteral.minimallyEscaped(joined, smartPunctuation: true))
                return MarkdownTranscriptTime.marker(start) + "\n" + line
            }
            return ([opening] + paragraphs).joined(separator: "\n\n")
        }.joined(separator: "\n\n")
    }

    // MARK: - Existing Text

    /// Refresh only time lines in an editor's save, or supply them in memory
    /// for an export of a pre-FR27 book. Match the writer's layout against
    /// the actual reading paragraphs, since a person can split or join them
    /// without changing a sentence. Leave custom Markdown alone if the lines
    /// cannot be paired exactly. Never regenerate the person's words.
    static func refreshingTimes(
        in markdown: String, chapters: [Chapter], sentences: [[BookContentSentenceIndex]], audio: BookContentIndex
    ) -> String {
        guard chapters.count == sentences.count, chapters.count == audio.chapters.count else { return markdown }
        // A marker can be the only break between paragraphs. Remember
        // its position before stripping it, even when it shares a line.
        var lines: [String] = []
        var markedStarts = Set<Int>()
        for line in markdown.components(separatedBy: "\n") {
            let content = MarkdownTranscriptTime.contentLine(line)
            if content != line { markedStarts.insert(lines.count) }
            if let content { lines.append(content) }
        }
        // Keep blank lines exactly as an editor saved them.
        func isBlank(_ line: String) -> Bool { line.utf8.allSatisfy { $0 == 32 || $0 == 9 } }
        let chapterPrefix = "<!-- chapter: "
        var cursor = 0
        for (number, chapter) in chapters.enumerated() {
            let start = Transcript.milliseconds(AudioBookParser.time(forCharacterOffset: audio.chapters[number].startCharacterOffset))
            guard lines.indices.contains(cursor), lines[cursor].hasPrefix(chapterPrefix) else { return markdown }
            cursor += 1
            var offset = 0
            for (part, words) in chapter.text.components(separatedBy: "\n\n").enumerated() {
                guard lines.indices.contains(cursor) else { return markdown }
                let line = lines[cursor]
                if part == 0 {
                    guard line.hasPrefix("# ") else { return markdown }
                } else {
                    let first = cursor
                    while cursor + 1 < lines.count, !markedStarts.contains(cursor + 1),
                          !isBlank(lines[cursor + 1]), !lines[cursor + 1].hasPrefix(chapterPrefix) {
                        cursor += 1
                    }
                    guard isParagraph(lines[first...cursor], reading: words) else { return markdown }
                    let time = TranscriptText.chapterTime(atTextOffset: offset, among: sentences[number])
                    lines[first] = MarkdownTranscriptTime.marker(start.clampedPlus(Transcript.milliseconds(time))) + "\n" + line
                }
                offset += words.utf16.count + 2
                cursor += 1
                while lines.indices.contains(cursor), isBlank(lines[cursor]) { cursor += 1 }
            }
        }
        guard cursor == lines.count else { return markdown }
        let marked = lines.joined(separator: "\n")
        guard !marked.utf8.elementsEqual(markdown.utf8) else { return markdown }
        // A comment can split a Markdown block. Check exact offsets before
        // adopting any changed markup under the editor's existing index.
        let read = MarkdownCacheService.parseMultiChapterMarkdown(marked, bookTitle: "", bookAuthor: "").chapters
        guard read.count == chapters.count, zip(read, chapters).allSatisfy({ pair in
            pair.0.text.utf8.elementsEqual(pair.1.text.utf8) && pair.0.headings == pair.1.headings
        }) else { return markdown }
        return marked
    }

    /// Most paragraphs are still one line of literal words. For a hand
    /// edit with emphasis, smart punctuation or wrapping, ask the parser
    /// whether the lines still form one paragraph. The final read above
    /// checks the words and offsets in the context of the whole chapter.
    private static func isParagraph(_ lines: ArraySlice<String>, reading words: String) -> Bool {
        if lines.count == 1, let line = lines.first, RawChapterLines.unescaped(line).utf8.elementsEqual(words.utf8) {
            return true
        }
        let single = try? MarkdownTree.read(lines.joined(separator: "\n"), within: MarkupGuard.limits) { document in
            document.firstChild?.kind == .paragraph && document.firstChild?.next == nil
        }
        return single == true
    }

    // MARK: - The Index

    /// A transcript text written and read back: content.md's text, the
    /// chapters it parses to, and their index with each sentence placed.
    struct Text {
        /// content.md as written.
        var markdown: String
        /// The reading text, parsed from `markdown` as any content.md is.
        var chapters: [Chapter]
        /// The reading text's index, as a text book's is made.
        var readingIndex: BookContentIndex
        /// Each chapter's sentences, where each lies in its chapter's text.
        var sentences: [[BookContentSentenceIndex]]
    }

    /// The text of `chapters`, the transcript of a book titled `bookTitle`
    /// by `bookAuthor`: written as content.md and parsed back as content.md
    /// is read, so its index and sentence offsets describe exactly the text
    /// the reader shows. Nil when the parse does not give back one chapter
    /// for each, which a heading in every chapter prevents.
    static func text(of chapters: [ChapterTranscript], bookTitle: String, bookAuthor: String) -> Text? {
        let markdown = markdown(of: chapters)
        let parsed = MarkdownCacheService.parseMultiChapterMarkdown(markdown, bookTitle: bookTitle, bookAuthor: bookAuthor)
        guard parsed.chapters.count == chapters.count else { return nil }
        let readingIndex = BookContentIndex.build(fromChapters: parsed.chapters, format: .markdown)
        let sentences = chapters.mapPairs(with: parsed.chapters) { chapter, parsedChapter in
            locate(chapter.sentences, in: parsedChapter)
        }
        return Text(markdown: markdown, chapters: parsed.chapters, readingIndex: readingIndex, sentences: sentences)
    }

    /// A recorded sentence always belongs in the body below the heading.
    static func bodyStart(in chapter: Chapter) -> Int {
        TranscriptEditing.headingRanges(in: chapter).first?.upperBound ?? 0
    }

    /// Where each of `sentences` lies in `chapter`, the chapter's reading
    /// text, in order: each found as written, starting where the one before
    /// it ended. Written as `markdown(of:)` writes it, a sentence reads back as
    /// itself, a separator away from the one before, so each is found at
    /// once; one not found, which would mean the text was not read back as
    /// written, is left out rather than placed wrongly.
    static func locate(_ sentences: [ChapterSentence], in chapter: Chapter) -> [BookContentSentenceIndex] {
        let haystack = Array(chapter.text.utf16)
        var located: [BookContentSentenceIndex] = []
        let title = chapter.headings.first?.text ?? ""
        var cursor = usesTitle(sentences.first, title: title) ? 0 : bodyStart(in: chapter)
        for sentence in sentences {
            let needle = Array(sentence.text.utf16)
            guard !needle.isEmpty, let found = firstOccurrence(of: needle, in: haystack, from: cursor) else { continue }
            located.append(BookContentSentenceIndex(
                characterOffset: found,
                characterCount: needle.count,
                startMilliseconds: sentence.startMilliseconds,
                endMilliseconds: max(sentence.endMilliseconds, sentence.startMilliseconds),
                unrecorded: sentence.unrecorded, equations: sentence.equations
            ))
            cursor = found + needle.count
        }
        return located
    }

    /// Where `needle` first occurs in `haystack` at or after `start`, or nil.
    private static func firstOccurrence(of needle: [UTF16.CodeUnit], in haystack: [UTF16.CodeUnit], from start: Int) -> Int? {
        guard needle.count <= haystack.count else { return nil }
        var position = start
        while position <= haystack.count - needle.count {
            if haystack[position] == needle[0], haystack[position..<(position + needle.count)].elementsEqual(needle) {
                return position
            }
            position += 1
        }
        return nil
    }

    /// The index of `text`, written from `transcript`, whose transcript.json
    /// and content.md `fingerprint` describes. Its note counts the passages
    /// that the index has, since an earlier TextMouth that saved an edit
    /// kept the count and not the passages (`lacksPassages`).
    static func index(of text: Text, from transcript: Transcript, fingerprint: TextCacheFingerprint) -> BookContentTranscriptIndex {
        var note = transcript.note
        let passages = text.sentences.joined().count { $0.unrecorded != nil }
        note.source?.passages = passages == 0 ? nil : passages
        return BookContentTranscriptIndex(
            version: BookContentTranscriptIndex.currentVersion,
            transcript: note,
            textCacheFingerprint: fingerprint,
            audioFiles: transcript.audioFiles,
            totalWordCount: text.readingIndex.totalWordCount,
            totalCharacterCount: text.readingIndex.totalCharacterCount,
            chapters: text.readingIndex.chapters.mapPairs(with: text.sentences) {
                BookContentTranscriptChapterIndex(text: $0, sentences: $1)
            }
        )
    }
}
