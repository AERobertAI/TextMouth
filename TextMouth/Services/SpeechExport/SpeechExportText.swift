import Foundation
import TextMouthParsers

// MARK: - Preparation Settings

/// The settings a chapter's speech is prepared with besides the chapter
/// itself, as `ChapterSpeechInputs` takes them: how runs of a repeated
/// symbol are read, the punctuation pause level, the substitution rules
/// (FMT43), what is said of pictures and the language of the voice for equations.
///
/// A speech export reads them once, on the main actor, as it is asked for
/// (`current(substitutions:defaults:book:language:)`), then prepares every chapter with
/// them, off the main actor if it likes: being values, they cannot change
/// under an export that is running, so every chapter of one file is spoken
/// alike.
struct SpeechPreparationSettings: Equatable, Sendable {
    /// How runs of a repeated symbol are read.
    var repeatedSymbolRule: RepeatedSymbolRule
    /// The punctuation pause level, 0 for none.
    var punctuationPauseLevel: Double
    /// The substitution rules in force.
    var substitutions: SubstitutionPass
    /// Zero keeps the exporter's original half-second chapter separator.
    var headingPause: TimeInterval = 0
    /// Which descriptions of pictures are spoken (the Pictures setting), so
    /// a spoken export says of a picture what the reader would say.
    var pictureReading: PictureReading = .all
    /// The sound before each description that is spoken, or nil for none, so
    /// that an export has it where the reader does.
    var pictureNote: PictureNoteSound?
    /// The selected voice's language. Only equations depend on it.
    var language: String?

    /// The settings in force now, read as the reader reads them
    /// (`ReaderViewModel.speechInputs(forChapterAt:)`). The repeated-symbol
    /// rule and the substitution rules come from `service`, and the punctuation
    /// pause level stored in `defaults` is validated by the rule the Settings
    /// model validates it with, so a value out of range is clamped and a
    /// missing one is the default.
    /// - Parameters:
    ///   - service: The substitution service, which also keeps the
    ///     repeated-symbol settings, the app's own unless a test gives one.
    ///   - defaults: The preferences store holding the pause level, the
    ///     app's own unless a test gives a sandboxed one.
    ///   - book: The book whose own heading pause takes priority, if any.
    ///   - language: The export voice's language for equations.
    @MainActor
    static func current(
        substitutions service: TextSubstitutionService = .shared,
        defaults: UserDefaults = .standard, book: Book? = nil, language: String? = nil
    ) -> SpeechPreparationSettings {
        SpeechPreparationSettings(
            repeatedSymbolRule: service.repeatedSymbolRule,
            punctuationPauseLevel: SettingsPolicy.punctuationPauseLevel.storedValue(in: defaults),
            substitutions: service.substitutionPass,
            headingPause: book?.ownHeadingPause ?? SettingsPolicy.validatedHeadingPause(SettingsPolicy.headingPauseSeconds.storedValue(in: defaults)),
            pictureReading: PicturePreferences.reading.read(from: defaults),
            pictureNote: SoundEffectService.pictureNote(in: defaults), language: language
        )
    }

    /// What chapter `index` of `content` is prepared from with these
    /// settings, shared by playback and export. Only a chapter with equations
    /// keeps the language. Only a skip in the chapter keeps its headings.
    /// - Parameters:
    ///   - index: The chapter's index. The caller makes sure the book has it.
    ///   - content: The book.
    ///   - headings: `content.allHeadings`, which the caller builds once
    ///     for the book.
    ///   - skippedHeadingIDs: The IDs of the book's skipped headings.
    func inputs(
        forChapterAt index: Int,
        of content: DocumentContent,
        headings: [Heading],
        skippedHeadingIDs: Set<String>
    ) -> ChapterSpeechInputs {
        // Most books skip nothing, and then no heading shapes the speech.
        let chapterHeadings = skippedHeadingIDs.isEmpty ? [] : headings.filter { $0.chapterIndex == index }
        return ChapterSpeechInputs(
            chapterIndex: index,
            text: content.chapters[index].text, equations: content.chapters[index].equations, language: language,
            chapterHeadings: chapterHeadings,
            bookSkippedHeadingIDs: skippedHeadingIDs,
            pictures: content.chapters[index].pictures,
            pictureReading: pictureReading,
            notesPictures: pictureNote != nil,
            repeatedSymbolRule: repeatedSymbolRule,
            punctuationPauseLevel: punctuationPauseLevel,
            substitutions: substitutions
        )
    }
}

// MARK: - Range

/// The part of a book a speech export reads (FMT43): from one heading
/// through another, either end of the book standing in for a heading.
struct SpeechExportRange: Codable, Equatable, Sendable {
    /// The `Heading.id` of the first heading read; nil for the book's
    /// beginning, with any text before its first heading.
    var fromHeadingID: String?
    /// The `Heading.id` of the last heading read, whose section takes its
    /// subheadings with it; nil for the book's end.
    var throughHeadingID: String?
    /// Only this flag goes in the note. The selected words belong to the
    /// open reader and never to a saved range. Old notes have no flag.
    var isSelection: Bool? = nil

    /// The whole book, from its beginning to its end.
    static let wholeBook = SpeechExportRange(fromHeadingID: nil, throughHeadingID: nil)

    /// The text selected when the reader opened Export.
    static let selectedText = SpeechExportRange(fromHeadingID: nil, throughHeadingID: nil, isSelection: true)

    /// Whether this is the whole book.
    var isWholeBook: Bool {
        self == .wholeBook
    }
}

// MARK: - Section

/// One chapter of an exported audio file (FMT43): the section of the book
/// that one heading begins, or the text before the first heading, as the
/// reader speaks it.
struct SpeechExportSection: Equatable, Sendable {
    /// The part of one of the book's chapters (content units) that a section
    /// holds.
    struct Piece: Equatable, Sendable {
        /// The index of the book's chapter the text is from.
        let chapterIndex: Int
        /// An exact slice of that chapter's prepared speech
        /// (`ChapterSpeechInputs.prepare()`).
        let text: String
    }

    /// The chapter marker's title: the heading's text on one line, or the
    /// book's title on one line for the text before the first heading and
    /// for a heading whose text is blank.
    let title: String
    /// The heading's `Heading.id`; nil for the text before the first heading.
    let headingID: String?
    /// One piece for each of the book's chapters the section spans, in
    /// reading order.
    let pieces: [Piece]
    /// Silence closing the preceding audible section. Ignore this on the first one.
    var pauseBefore = SpeechExportJob.chapterGap

    /// The pieces' texts, in order.
    var texts: [String] {
        pieces.map(\.text)
    }

    /// The pieces' total length, in UTF-16 units.
    var utf16Length: Int {
        pieces.reduce(0) { $0 + $1.text.utf16Length }
    }

    /// The pieces' total number of words, each piece's counted as a
    /// chapter's are (`Chapter.wordCount(of:)`).
    var wordCount: Int {
        pieces.reduce(0) { $0 + Chapter.wordCount(of: $1.text) }
    }

    /// What playback would read of this section, or nil if it skips all
    /// the text. Count and render exactly the same pieces.
    var speakable: Self? {
        let reading = pieces.filter { ReaderViewModel.hasSpeakableText($0.text) }
        return reading.isEmpty ? nil : Self(title: title, headingID: headingID, pieces: reading, pauseBefore: pauseBefore)
    }
}

// MARK: - Text

/// The text a speech export speaks (FMT43): a book, or a range of its
/// headings, as the reader would speak it, split into the chapters the
/// audio file has: one for each heading, and one for any text before the
/// first heading when the range starts at the book's beginning.
///
/// The text is the reader's own speech, never a copy of its preparation:
/// each of the book's chapters (content units) is prepared as the reader
/// prepares it (`ChapterSpeechInputs.prepare()`), skipped sections left
/// out, runs of a repeated symbol rewritten, punctuation pauses added, and
/// the substitution rules applied, then cut where the headings fall in it.
/// A section ends where the next one begins, so the whole book's pieces of
/// one chapter, joined in order, are that chapter's prepared speech,
/// character for character.
///
/// Pure: it reads nothing but its arguments, so an export may call it off
/// the main actor.
enum SpeechExportText {
    /// Why the sections of a range cannot be made.
    enum Failure: Error, Equatable {
        /// The range names a heading the book does not have, by its
        /// `Heading.id`: the book was read again with other headings since
        /// the range was chosen.
        case headingNotFound(String)
    }

    /// Every section of `range` in `content`, in reading order, each with a
    /// piece for every chapter it spans, even one with nothing to speak (a
    /// section the skipped headings emptied keeps its empty piece), so that
    /// the pieces can be compared with the reader's speech.
    ///
    /// - Parameters:
    ///   - content: The book, as the reader reads it.
    ///   - range: The headings to read.
    ///   - skippedHeadingIDs: The IDs of the book's skipped headings.
    ///   - settings: The settings each chapter's speech is prepared with.
    ///   - bookTitle: The book's title, which names the text before the
    ///     first heading, and a heading with blank text.
    /// - Returns: No section for a book with no chapters, or for a range
    ///   that ends before it begins.
    /// - Throws: `Failure.headingNotFound` when either end of `range` names
    ///   a heading `content` does not have.
    static func allSections(
        of content: DocumentContent,
        range: SpeechExportRange,
        skippedHeadingIDs: Set<String>,
        settings: SpeechPreparationSettings,
        bookTitle: String
    ) throws -> [SpeechExportSection] {
        try mapSections(
            of: content, range: range, skippedHeadingIDs: skippedHeadingIDs, settings: settings, bookTitle: bookTitle
        ) { $0 }
    }

    /// The cumulative word and chapter counts after the opening and
    /// after each heading, even an empty or skipped one. The dialog can
    /// change speed and format without keeping or rereading any book text.
    struct Measure: Sendable {
        private let totals: [(words: Int, chapters: Int)]
        /// Cumulative pauses before the audible chapters, independent of speaking speed.
        private let pauses: [TimeInterval]
        /// The selected passage's prepared word count when it can be spoken.
        let selectedWords: Int?
        /// A selection is a snapshot. Keep its marks with its count, never in the saved export note.
        var selectedEquations: [EquationMark] = []

        /// Count only nonempty sections as audio chapters.
        init(wordCounts: [Int], selectedWords: Int? = nil, gaps: [TimeInterval] = []) {
            self.selectedWords = selectedWords
            var sums = [(words: 0, chapters: 0)]
            var words = 0
            var chapters = 0
            var silence: [TimeInterval] = [0]
            for (index, count) in wordCounts.enumerated() {
                words += count
                if count > 0 {
                    let gap = gaps.indices.contains(index) ? gaps[index] : SpeechExportJob.chapterGap
                    silence.append(silence[chapters] + gap)
                    chapters += 1
                }
                sums.append((words, chapters))
            }
            totals = sums
            pauses = silence
        }

        /// Count a range of headings. Only From the beginning includes
        /// the opening, which occupies the first place in the sums.
        func count(_ headings: Range<Int>, includingOpening: Bool, after recorded: Int = 0) -> (words: Int, chapters: Int, silence: TimeInterval)? {
            guard headings.lowerBound >= 0, headings.upperBound < totals.count - 1 else { return nil }
            var first = includingOpening ? 0 : headings.lowerBound + 1
            let end = headings.upperBound + 1
            guard recorded >= 0, recorded <= totals[end].chapters - totals[first].chapters else { return nil }
            if recorded > 0 {
                // Empty or skipped headings take no chapter. Find where
                // the recorded prefix ends without walking the range on
                // every slider step.
                let wanted = totals[first].chapters + recorded
                var high = end
                while first < high {
                    let middle = first + (high - first) / 2
                    if totals[middle].chapters < wanted { first = middle + 1 }
                    else { high = middle }
                }
            }
            // Nothing before the first chapter. A kept chapter already includes its trailing pause.
            let last = totals[end].chapters, start = totals[first].chapters
            return (totals[end].words - totals[first].words, last - start, pauses[last] - pauses[min(start + 1, last)])
        }
    }

    /// Measure with the reader's substitutions and skipped headings.
    /// Release each prepared section after counting it.
    static func measure(
        _ content: DocumentContent, skipping skipped: Set<String>, settings: SpeechPreparationSettings, bookTitle: String,
        selectedText: String? = nil
    ) throws -> Measure {
        let counts = try mapSections(
            of: content, range: .wholeBook, skippedHeadingIDs: skipped, settings: settings, bookTitle: bookTitle
        ) { ($0.speakable?.wordCount ?? 0, $0.pauseBefore) }
        let marks = selectedText.map { selectionMarks($0, in: content) } ?? []
        let selection = selectedText.flatMap { selectedSection($0, bookTitle: bookTitle, settings: settings, equations: marks) }
        var measure = Measure(wordCounts: counts.map(\.0), selectedWords: selection?.wordCount, gaps: counts.map(\.1))
        measure.selectedEquations = marks
        return measure
    }

    /// The selection supplies only visible characters. Require one exact
    /// source span, since identical readings can have different MathML.
    private static func selectionMarks(_ text: String, in content: DocumentContent) -> [EquationMark] {
        guard !text.isEmpty, content.chapters.contains(where: { !$0.equations.isEmpty }) else { return [] }
        var found: [EquationMark]?
        for chapter in content.chapters {
            guard let span = chapter.text.range(of: text, options: .literal) else { continue }
            guard found == nil, chapter.text.range(of: text, options: [.literal, .backwards]) == span else { return [] }
            let start = span.lowerBound.utf16Offset(in: chapter.text), end = span.upperBound.utf16Offset(in: chapter.text)
            found = chapter.equations.compactMap { mark in
                guard mark.end > start, mark.end <= end else { return nil }
                var local = mark
                local.end -= start
                return local
            }
        }
        return found ?? []
    }

    /// Read exactly what was selected as one chapter. These are displayed
    /// words, already free of markup. The reader's speech settings apply,
    /// but a heading outside the passage cannot hide any of its words.
    static func selectedSection(
        _ text: String, bookTitle: String, settings: SpeechPreparationSettings, equations: [EquationMark] = []
    ) -> SpeechExportSection? {
        guard !text.isEmpty else { return nil }
        let passage = DocumentContent(title: bookTitle, author: "", chapters: [Chapter(text: text, equations: equations)])
        let speech = settings.inputs(forChapterAt: 0, of: passage, headings: [], skippedHeadingIDs: []).prepare()
        return SpeechExportSection(
            title: title(of: nil, bookTitle: bookTitle), headingID: nil, pieces: [.init(chapterIndex: 0, text: speech.text)]
        ).speakable
    }

    /// Visit each section in reading order, keeping only the result that
    /// the caller needs from it.
    private static func mapSections<Value>(
        of content: DocumentContent,
        range: SpeechExportRange,
        skippedHeadingIDs: Set<String>,
        settings: SpeechPreparationSettings,
        bookTitle: String,
        checkCancelled: () throws -> Void = {},
        transform: (SpeechExportSection) -> Value
    ) throws -> [Value] {
        guard !content.chapters.isEmpty else { return [] }
        let headings = content.allHeadings
        var speech = SpeechCutter(
            content: content,
            headings: headings,
            skippedHeadingIDs: skippedHeadingIDs,
            settings: settings
        )
        // A rule can silence the group's first title. Only an audible section spends the pause.
        var pendingPause: TimeInterval = 0
        return try spans(of: range, in: content, headings: headings, bookTitle: bookTitle).map { span in
            let pieces = try speech.pieces(from: span.start, to: span.end, checkCancelled: checkCancelled)
            if settings.headingPause > 0, let index = span.headingIndex,
               ChapterPauses.beginsGroup(at: index, among: headings, in: content, skipping: skippedHeadingIDs) {
                pendingPause = settings.headingPause
            }
            let pause = settings.headingPause > 0 ? pendingPause : SpeechExportJob.chapterGap
            if pendingPause > 0, pieces.contains(where: { ReaderViewModel.hasSpeakableText($0.text) }) { pendingPause = 0 }
            return transform(SpeechExportSection(
                title: span.title, headingID: span.headingIndex.map { headings[$0].id }, pieces: pieces, pauseBefore: pause
            ))
        }
    }

    /// What an export of `range` in `content` speaks: `allSections` with
    /// each piece that holds nothing speakable taken out
    /// (`ReaderViewModel.hasSpeakableText`), as playback passes over such
    /// text, then each section left with no piece taken out. A skipped
    /// heading's section is therefore not a chapter of the file.
    ///
    /// The parameters, the result, and the errors are those of
    /// `allSections(of:range:skippedHeadingIDs:settings:bookTitle:)`.
    static func sections(
        of content: DocumentContent,
        range: SpeechExportRange,
        skippedHeadingIDs: Set<String>,
        settings: SpeechPreparationSettings,
        bookTitle: String,
        checkCancelled: () throws -> Void = {}
    ) throws -> [SpeechExportSection] {
        try mapSections(
            of: content,
            range: range,
            skippedHeadingIDs: skippedHeadingIDs,
            settings: settings,
            bookTitle: bookTitle,
            checkCancelled: checkCancelled
        ) { $0.speakable }.compactMap { $0 }
    }

    // MARK: Where Sections Begin and End

    /// The places in `headings` of the headings `range` reads: from the
    /// "From" heading, or the first for the book's beginning, through the
    /// "To" heading and its subheadings, up to the next heading of its level
    /// or above, or through the last heading for the book's end. Should two
    /// headings share an ID (the same text, level, and place), the range
    /// starts at the first and runs through the last, so neither one's text
    /// is left out. Nil for a range that ends before it begins, which holds
    /// nothing; only a range naming both ends can, and the Export dialog
    /// never asks for one.
    ///
    /// The text cuts its sections by these places, and the Export dialog's
    /// options count the chapters a range makes by them.
    /// - Throws: `Failure.headingNotFound` for a heading `headings` lacks.
    static func headingPlaces(of range: SpeechExportRange, in headings: [Heading]) throws -> Range<Int>? {
        guard range.isSelection != true else { return nil }
        var first = 0
        if let id = range.fromHeadingID {
            guard let index = headings.firstIndex(where: { $0.id == id }) else { throw Failure.headingNotFound(id) }
            first = index
        }
        guard let id = range.throughHeadingID else { return first..<headings.count }
        guard let last = headings.lastIndex(where: { $0.id == id }) else { throw Failure.headingNotFound(id) }
        guard first <= last else { return nil }
        let level = headings[last].level
        let pastLast = headings[(last + 1)...].firstIndex { $0.level <= level } ?? headings.count
        return first..<pastLast
    }

    /// A place in a book's text: a chapter, and a UTF-16 offset in that
    /// chapter's text as the book holds it, before any preparation.
    private struct Place: Comparable {
        /// The chapter's index in the book.
        let chapterIndex: Int
        /// The UTF-16 offset in the chapter's text.
        let offset: Int

        /// Reading order: by chapter, then by offset in the chapter.
        static func < (lhs: Place, rhs: Place) -> Bool {
            (lhs.chapterIndex, lhs.offset) < (rhs.chapterIndex, rhs.offset)
        }
    }

    /// A section before its speech is cut: its title, its heading's ID, and
    /// where it begins and ends in the book's text.
    private struct Span {
        /// The section's title (`SpeechExportSection.title`).
        let title: String
        /// Nil for the opening. The index distinguishes even headings with the same ID.
        let headingIndex: Int?
        /// Where the section begins.
        let start: Place
        /// Where the section ends, and the next one begins.
        let end: Place
    }

    /// The sections of `range` in `content`, in reading order, before their
    /// speech is cut: the text before the first heading when `range` starts
    /// at the book's beginning, then one section for each heading from the
    /// "From" heading through the "To" heading and its subheadings, each
    /// running to the next heading of any level, or to the book's end.
    ///
    /// - Parameters:
    ///   - range: The headings to read.
    ///   - content: The book, which has at least one chapter.
    ///   - headings: `content.allHeadings`, in reading order.
    ///   - bookTitle: The book's title.
    /// - Throws: `Failure.headingNotFound` for a heading `headings` lacks.
    private static func spans(
        of range: SpeechExportRange,
        in content: DocumentContent,
        headings: [Heading],
        bookTitle: String
    ) throws -> [Span] {
        let bookEnd = end(of: content)
        /// Where heading `index` begins, and the book's end for the index
        /// past the last heading.
        func start(ofHeadingAt index: Int) -> Place {
            headings.indices.contains(index) ? place(of: headings[index], in: content) : bookEnd
        }

        // The headings read: the "To" heading's section takes its
        // subheadings with it, so a range from a chapter to the same chapter
        // is the whole chapter. A range that ends before it begins holds
        // nothing.
        guard let places = try headingPlaces(of: range, in: headings) else { return [] }

        var spans: [Span] = []
        // From the book's beginning, the text before the first heading comes
        // first, under the book's title: up to that heading, or the whole
        // book when it has no headings.
        if range.fromHeadingID == nil {
            spans.append(Span(
                title: title(of: nil, bookTitle: bookTitle),
                headingIndex: nil,
                start: Place(chapterIndex: 0, offset: 0),
                end: start(ofHeadingAt: 0)
            ))
        }

        for index in places {
            spans.append(Span(
                title: title(of: headings[index], bookTitle: bookTitle),
                headingIndex: index,
                start: start(ofHeadingAt: index),
                end: start(ofHeadingAt: index + 1)
            ))
        }
        return spans
    }

    /// The book's end: the end of its last chapter's text. The book has a
    /// chapter.
    private static func end(of content: DocumentContent) -> Place {
        let last = content.chapters.count - 1
        return Place(chapterIndex: last, offset: content.chapters[last].text.utf16Length)
    }

    /// Where `heading` begins: its chapter, and its offset clamped into that
    /// chapter's text. A heading of a chapter the book does not have, which
    /// only a content index made for other chapters could give, is placed
    /// at the book's nearer end, so no chapter the book lacks is ever read.
    private static func place(of heading: Heading, in content: DocumentContent) -> Place {
        guard heading.chapterIndex >= 0 else { return Place(chapterIndex: 0, offset: 0) }
        guard heading.chapterIndex < content.chapters.count else { return end(of: content) }
        let length = content.chapters[heading.chapterIndex].text.utf16Length
        return Place(chapterIndex: heading.chapterIndex, offset: min(max(0, heading.characterOffset), length))
    }

    /// The title of `heading`'s section, or of the text before the first
    /// heading when `heading` is nil: the heading's text on one line, or the
    /// book's title on one line when there is no heading or its text is
    /// blank; empty only when the book's title is blank too.
    private static func title(of heading: Heading?, bookTitle: String) -> String {
        heading.flatMap { oneLine($0.text) } ?? oneLine(bookTitle) ?? ""
    }

    /// `text` on one line, as a chapter marker shows it
    /// (`SpeechExportWording.oneLine(_:)`); nil when nothing but white space
    /// is left.
    private static func oneLine(_ text: String) -> String? {
        let line = SpeechExportWording.oneLine(text)
        return line.isEmpty ? nil : line
    }

    // MARK: Cutting the Speech

    /// The prepared speech of a book's chapters, cut into sections' pieces.
    ///
    /// Each section starts where the preceding section ends. Only the
    /// latest chapter can be needed by another section, even for a book
    /// with no headings, where one section spans the entire book.
    private struct SpeechCutter {
        /// The book.
        let content: DocumentContent
        /// `content.allHeadings`.
        let headings: [Heading]
        /// The IDs of the book's skipped headings.
        let skippedHeadingIDs: Set<String>
        /// The settings each chapter is prepared with.
        let settings: SpeechPreparationSettings
        /// The most recently prepared chapter, with its offset map.
        private var prepared: ReaderViewModel.ChapterSpeech?

        /// A cutter that has prepared nothing yet.
        init(
            content: DocumentContent,
            headings: [Heading],
            skippedHeadingIDs: Set<String>,
            settings: SpeechPreparationSettings
        ) {
            self.content = content
            self.headings = headings
            self.skippedHeadingIDs = skippedHeadingIDs
            self.settings = settings
        }

        /// The pieces of the section from `start` to `end`: one for each
        /// chapter from `start`'s through `end`'s, each the slice of that
        /// chapter's speech the section covers, from its start in the first
        /// chapter (from the speech's start in every other) to its end in
        /// the last (to the speech's end in every other). An `end` before
        /// `start` is taken as `start`, an empty section.
        mutating func pieces(
            from start: Place, to end: Place, checkCancelled: () throws -> Void
        ) throws -> [SpeechExportSection.Piece] {
            let end = max(start, end)
            var pieces: [SpeechExportSection.Piece] = []
            for chapterIndex in start.chapterIndex...end.chapterIndex {
                // A book without headings can be one long section.
                try checkCancelled()
                let speech = preparedSpeech(ofChapterAt: chapterIndex)
                let lower = chapterIndex == start.chapterIndex ? speech.spokenOffset(of: start.offset) : 0
                let upper = chapterIndex == end.chapterIndex
                    ? speech.spokenOffset(of: end.offset)
                    : speech.text.utf16Length
                pieces.append(SpeechExportSection.Piece(
                    chapterIndex: chapterIndex,
                    text: Self.slice(of: speech.text, from: lower, to: upper)
                ))
            }
            return pieces
        }

        /// Chapter `index`'s prepared speech, prepared now unless it is kept
        /// already.
        private mutating func preparedSpeech(ofChapterAt index: Int) -> ReaderViewModel.ChapterSpeech {
            if let prepared, prepared.inputs.chapterIndex == index { return prepared }
            prepared = nil
            let speech = settings.inputs(
                forChapterAt: index,
                of: content,
                headings: headings,
                skippedHeadingIDs: skippedHeadingIDs
            ).prepare()
            prepared = speech
            return speech
        }

        /// The part of `text` between UTF-16 offsets `lower` and `upper`, each
        /// clamped into the text and `upper` to no less than `lower`, cut
        /// where `index(atUTF16Offset:)` places them: on a character's
        /// boundary, so a piece that ends inside a character ends before it,
        /// and the next piece, which begins at the same offset, begins with
        /// it.
        private static func slice(of text: String, from lower: Int, to upper: Int) -> String {
            let length = text.utf16Length
            let start = min(max(0, lower), length)
            let end = min(max(start, upper), length)
            return String(text[text.index(atUTF16Offset: start)..<text.index(atUTF16Offset: end)])
        }
    }
}
