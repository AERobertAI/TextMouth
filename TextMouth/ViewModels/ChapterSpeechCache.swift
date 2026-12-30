import Foundation
import TextMouthBase
import TextMouthParsers

extension String {
    /// Both bytes must occur together. Each can belong to another scalar.
    var hasSoftHyphens: Bool { containsUTF8Byte(0xC2, followedBy: 0xAD) }

    /// A discretionary line break is silent in speech. Scan for the exact
    /// UTF-8 pair first so an unmarked chapter needs no copy or map points.
    var joiningSoftHyphens: (text: String, map: OffsetMap) {
        guard hasSoftHyphens else { return (self, .identity) }
        var joined = "", cursor = startIndex, offset = 0
        joined.reserveCapacity(utf8.count)
        var map = SpanReplacementMap()
        map.mapsWholeSpans = true
        // Both edges of a run have the same spoken offset. Seeking into
        // it reaches the next letter, which maps back past the whole run.
        while let first = unicodeScalars[cursor...].firstIndex(of: "\u{AD}") {
            let kept = self[cursor..<first]
            joined += kept
            offset += kept.utf16.count
            cursor = unicodeScalars[first...].firstIndex { $0 != "\u{AD}" } ?? endIndex
            let end = offset + utf16.distance(from: first, to: cursor)
            map.replace(sourceRange: offset..<end, withLength: 0)
            offset = end
        }
        joined += self[cursor...]
        return (joined, map.offsetMap)
    }
}

// MARK: - Inputs

/// Everything one chapter's speech is prepared from, as values: the
/// chapter's text, the sections of it that are skipped, the pictures'
/// words the Pictures setting leaves unspoken and those a sound comes
/// before, the equations and the language to say them in, how runs of a
/// repeated symbol are read, the punctuation pause level, and the substitution rules.
///
/// Preparing speech reads nothing else, so speech prepared from equal inputs
/// is the same speech, and a reader uses what it prepared again for as long
/// as the inputs stay the same (`ChapterSpeechCache`). Being values, the
/// inputs can also be carried off the main actor, where a long chapter is
/// prepared. The voice shapes the audio, which its render signature covers.
/// Only a chapter with equations needs the voice's language for its words.
struct ChapterSpeechInputs: Equatable, Sendable {
    /// The chapter's index in its book.
    let chapterIndex: Int
    /// The chapter's text, as the book holds it.
    let text: String
    /// UTF-16 ends and still encoded MathML comments, in reading order.
    let equations: [EquationMark]
    /// Nil for a chapter with no equations or a voice with no supported language.
    let language: String?
    /// What this chapter leaves out, including any opening under a heading
    /// in an earlier file. Skips elsewhere cannot invalidate this speech.
    let skippedRanges: [Range<Int>]
    /// The places of the pictures' words that are not spoken, as UTF-16
    /// ranges of the text (`PictureLineFilter.silentRanges`), none while
    /// every description is read.
    let silentPictureRanges: [Range<Int>]
    /// Where the pictures' words begin that a short sound comes before, as
    /// UTF-16 offsets of the text (`PictureNoteMark.places`), none while the
    /// sound is off.
    let notedPicturePlaces: [Int]
    /// How runs of a repeated symbol are read.
    let repeatedSymbolRule: RepeatedSymbolRule
    /// The punctuation pause level, 0 for none.
    let punctuationPauseLevel: Double
    /// The substitution rules in force.
    let substitutions: SubstitutionPass

    /// The inputs of chapter `chapterIndex`, whose text is `text` and whose
    /// skipped sections cover `skippedRanges`. `pictures` are the chapter's pictures, of
    /// which `pictureReading` says whose words are spoken, and
    /// `notesPictures` whether a short sound comes before them.
    /// Only a chapter with `equations` keeps the supported language of its voice.
    init(
        chapterIndex: Int,
        text: String,
        equations: [EquationMark] = [],
        language: String? = nil,
        skippedRanges: [Range<Int>] = [],
        pictures: [PictureLine] = [],
        pictureReading: PictureReading = .all,
        notesPictures: Bool = false,
        repeatedSymbolRule: RepeatedSymbolRule,
        punctuationPauseLevel: Double,
        substitutions: SubstitutionPass
    ) {
        self.chapterIndex = chapterIndex
        self.text = text
        self.equations = equations
        self.language = equations.isEmpty ? nil : language.flatMap(InterfaceLanguage.carriedLanguage)
        self.skippedRanges = skippedRanges
        self.silentPictureRanges = PictureLineFilter.silentRanges(of: pictures, under: pictureReading)
        self.notedPicturePlaces = notesPictures ? PictureNoteMark.places(of: pictures, in: text, under: pictureReading) : []
        self.repeatedSymbolRule = repeatedSymbolRule
        self.punctuationPauseLevel = punctuationPauseLevel
        self.substitutions = substitutions
    }

    /// Whether the chapter is too long to be rendered ahead, so that the
    /// look-ahead prepares its speech off the main actor instead of holding
    /// the main thread for the preparation, a quarter of a second or more
    /// per million UTF-16 units.
    var isLong: Bool {
        text.utf16Length > SpeechRenderCoordinator.maximumTextLength
    }

    /// Chapters and timed passages both join words and expand intact
    /// equations. Walk the cuts alongside the comments so an omitted
    /// reading cannot match an earlier copy. Joining words moves both
    /// the end of the reading and the preceding cut.
    static func spokenWords(
        in filtered: String, marks: [EquationMark], language: String?, filter: OffsetMap = .identity
    ) -> (text: String, hyphens: OffsetMap, equations: OffsetMap) {
        let (text, hyphens) = filtered.joiningSoftHyphens
        guard let language, !marks.isEmpty else { return (text, hyphens, .identity) }
        var map = SpanReplacementMap(), cache: [String: (reading: String, words: String)] = [:]
        map.mapsWholeSpans = true
        var cuts = filter.points[...], delta = 0, boundary = 0
        var output = "", cursor = text.startIndex, copied = 0
        let length = text.utf16.count
        for mark in marks {
            while let cut = cuts.first, cut.targetPos + delta < mark.end {
                delta = cut.cumulativeDelta
                boundary = cut.targetPos
                cuts = cuts.dropFirst()
            }
            guard mark.end > delta + boundary, mark.payload.utf8.count <= Equation.maximumPayloadBytes else { continue }
            let end = hyphens.toTarget(mark.end - delta)
            guard end > copied, end <= length,
                  let stop = text.utf16.index(cursor, offsetBy: end - copied, limitedBy: text.endIndex)?.samePosition(in: text)
            else { continue }
            // MathML can itself hold a discretionary break in a word.
            if cache[mark.payload] == nil, let data = Data(base64Encoded: mark.payload),
               let value = EquationSpeech.words(data, language: language) {
                cache[mark.payload] = (value.reading.joiningSoftHyphens.text, value.words.joiningSoftHyphens.text)
            }
            guard let spoken = cache[mark.payload], !spoken.reading.isEmpty, !spoken.words.isEmpty else { continue }
            let start = end - spoken.reading.utf16.count
            guard start >= hyphens.toTarget(boundary), EquationMark.matches(spoken.reading, before: text[cursor..<stop].utf8),
                  let first = text.utf8.index(stop, offsetBy: -spoken.reading.utf8.count).samePosition(in: text) else { continue }
            output += text[cursor..<first]
            let next = text[stop...].first
            let words = RepeatedSymbolRule.padded(spoken.words, after: output.last, before: next?.isPunctuation == true ? nil : next)
            output += words
            map.replace(sourceRange: start..<end, withLength: words.utf16.count)
            cursor = stop
            copied = end
        }
        return copied == 0 ? (text, hyphens, .identity) : (output + text[cursor...], hyphens, map.offsetMap)
    }

    /// The chapter's speech: skipped sections and unspoken pictures' words
    /// removed, words joined across soft hyphens, intact equations spoken in
    /// words, runs of a repeated symbol rewritten, punctuation pauses added,
    /// the substitution rules applied, then a mark put before each
    /// description that a sound comes before, with the map through every
    /// stage.
    ///
    /// Repeated symbols are rewritten before the pauses are added: the pause
    /// marks are periods and commas, which would lengthen runs of those
    /// symbols, and the substitution rules then see the counts.
    ///
    /// Pure: it reads nothing but these inputs, so it may run on any thread.
    func prepare() -> ReaderViewModel.ChapterSpeech {
        // Each stage reports how it shifted character offsets. Composing the
        // stages converts between original chapter text and spoken text.
        // One removal takes out the skipped sections and the pictures'
        // words that are not spoken, so the two never disagree about a
        // picture that stands inside a skipped section.
        let excluded = skippedRanges + silentPictureRanges
        let (filteredText, filterMap) = SkippedSectionFilter.removing(excluded, from: text)
        var (words, hyphens, equationMap) = Self.spokenWords(
            in: filteredText, marks: equations, language: language, filter: filterMap
        )
        var (symbolText, symbolMap) = repeatedSymbolRule.apply(to: words)
        var (pausedText, pauseMap) = ReaderViewModel.applyPunctuationPauses(symbolText, level: punctuationPauseLevel)
        // An explicit rule can turn a silent mark into a spoken word.
        // Keep its own place until the rules finish, or a seek to the
        // mark would skip that word. Reuse the book's spelling when able.
        var marked: (text: String, map: OffsetMap)?
        if hyphens.hasChanges, substitutions.readsSoftHyphens {
            // A count can replace a symbol run without moving any offset.
            if equationMap.hasChanges || pauseMap.hasChanges || !Self.haveSameBytes(symbolText, words) {
                hyphens.carryDeletions(through: &equationMap)
                hyphens.carryDeletions(through: &symbolMap)
                hyphens.carryDeletions(through: &pauseMap)
                marked = (SubstitutionPass.restoringSoftHyphens(in: pausedText, from: hyphens), hyphens)
            } else {
                marked = (filteredText, hyphens)
            }
        }
        let substituted = substitutions.transform(pausedText, marked: marked)
        var stages = [filterMap, symbolMap, pauseMap]
        if equationMap.hasChanges { stages.insert(equationMap, at: 1) }
        if hyphens.hasChanges && marked == nil { stages.insert(hyphens, at: 1) }
        let earlierStages = ComposedOffsetMap(stages: stages)
        // An omitted picture's place maps back to the end of the cut,
        // while a surviving one maps back to itself. Use the two binary
        // lookups instead of scanning a comic's pages for every picture.
        let marks = notedPicturePlaces
            .filter { place in filterMap.toSource(filterMap.toTarget(place)) == place }
            .map { substituted.toModifiedOffset(earlierStages.toModified($0)) }
        let transformation = PictureNoteMark.marking(substituted, at: marks)
        stages += transformation.offsetMap.stages
        if equationMap.hasChanges, pauseMap.hasChanges || substituted.offsetMap.hasChanges {
            stages.append(equationMap.anchors(through: [symbolMap, pauseMap] + transformation.offsetMap.stages))
        }
        return ReaderViewModel.ChapterSpeech(inputs: self, transformation: transformation, offsetMap: ComposedOffsetMap(stages: stages))
    }

    /// Whether two sets of inputs are the same. The texts must be the same
    /// bytes, not only equal as Swift compares strings: two spellings of an
    /// accented letter are equal strings, but their speech is spoken from
    /// other characters, at other offsets.
    static func == (lhs: ChapterSpeechInputs, rhs: ChapterSpeechInputs) -> Bool {
        lhs.chapterIndex == rhs.chapterIndex
            && lhs.language == rhs.language && lhs.equations == rhs.equations
            && lhs.punctuationPauseLevel == rhs.punctuationPauseLevel
            && lhs.repeatedSymbolRule == rhs.repeatedSymbolRule
            && lhs.skippedRanges == rhs.skippedRanges
            && lhs.silentPictureRanges == rhs.silentPictureRanges
            && lhs.notedPicturePlaces == rhs.notedPicturePlaces
            && lhs.substitutions == rhs.substitutions
            && haveSameBytes(lhs.text, rhs.text)
    }

    /// Whether two texts are the same bytes. A chapter's text and the inputs
    /// made from it share their storage, which is noticed without reading a
    /// byte; other texts of the same length are compared in one call.
    private static func haveSameBytes(_ lhs: String, _ rhs: String) -> Bool {
        guard lhs.utf8.count == rhs.utf8.count else { return false }
        guard !lhs.isEmpty else { return true }
        let compared = lhs.utf8.withContiguousStorageIfAvailable { left in
            rhs.utf8.withContiguousStorageIfAvailable { right in
                guard let leftStart = left.baseAddress, let rightStart = right.baseAddress else { return false }
                return leftStart == rightStart || memcmp(leftStart, rightStart, left.count) == 0
            }
        }
        // A text bridged from Objective-C may keep no contiguous bytes.
        return (compared ?? nil) ?? lhs.utf8.elementsEqual(rhs.utf8)
    }
}

// MARK: - Cache

/// The speech a reader prepared, so each chapter is prepared once for as
/// long as everything it is prepared from stays the same (PERF02).
///
/// Speech used to be prepared afresh at Play, when the look-ahead chose the
/// next chapter, when its render finished, at the chapter's end, and at
/// every speed, pitch, or voice step in Settings: about 36 ms of silence at
/// each boundary of a 40,000-character chapter, and 3.4 s for a chapter of a
/// million. Each prepared chapter records the inputs it was prepared from
/// (`ChapterSpeechInputs`), and is used again only while they are all the
/// same, so no change to any of them, made anywhere, is ever missed.
///
/// The cache keeps the chapters prepared last, and, apart from them, the
/// speech the look-ahead chose for the next chapter, carried to the moment
/// that chapter begins however many other chapters are prepared meanwhile.
/// It also remembers which long chapters are being prepared in the
/// background, and which of them the look-ahead, or Play, waits for.
///
/// A value stored in its reader and changed only on the main actor, where
/// the reader lives.
struct ChapterSpeechCache {
    /// All readers normally share the system's dictionaries.
    var wordDictionaries = WordDictionaryWarmUp.shared

    /// How many recently prepared chapters are kept besides the
    /// look-ahead's: room for the cursor's chapter, the next one, and the
    /// silent chapters a search passes over between them.
    static let capacity = 4

    /// The chapters prepared last, the one used most recently last; at most
    /// one for each chapter.
    private var recent: [ReaderViewModel.ChapterSpeech] = []

    /// The speech the look-ahead chose for the next chapter, kept until the
    /// look-ahead is forgotten whatever else is prepared meanwhile, so the
    /// chapter end finds it ready.
    var lookAheadSpeech: ReaderViewModel.ChapterSpeech?

    /// The inputs of the long chapter the look-ahead waits for while it is
    /// prepared in the background, or nil.
    var awaitedByLookAhead: ChapterSpeechInputs?

    /// The inputs of the long chapter Play waits for while it is prepared in
    /// the background, and, once prepared, while a Where Am I announcement
    /// holds the play, or nil (`ReaderViewModel.isWaitingForChapterSpeech`).
    var awaitedByPlay: ChapterSpeechInputs?

    /// The inputs of the long chapters being prepared in the background.
    private var preparingInBackground: [ChapterSpeechInputs] = []

    /// How many times speech was asked for and none was kept for its
    /// inputs: each such request is prepared. Read by the tests.
    private(set) var misses = 0

    /// Whether nothing is kept, being prepared, or waited for, as after
    /// `removeAll()`.
    var isEmpty: Bool {
        recent.isEmpty && lookAheadSpeech == nil && awaitedByLookAhead == nil && awaitedByPlay == nil
            && preparingInBackground.isEmpty
    }

    /// The speech prepared from exactly `inputs`, when it is kept; a miss
    /// otherwise.
    mutating func speech(for inputs: ChapterSpeechInputs) -> ReaderViewModel.ChapterSpeech? {
        if let carried = lookAheadSpeech, carried.inputs == inputs {
            return carried
        }
        guard let index = recent.lastIndex(where: { $0.inputs == inputs }) else {
            misses += 1
            return nil
        }
        // Used again, it becomes the most recent.
        let speech = recent.remove(at: index)
        recent.append(speech)
        return speech
    }

    /// Keep `speech` as the most recent, in place of any speech of its
    /// chapter prepared from other inputs, which those inputs' change made
    /// stale, and forget the chapter used longest ago beyond `capacity`.
    mutating func keep(_ speech: ReaderViewModel.ChapterSpeech) {
        // The opened chapter, direct speech and the look-ahead all pass
        // here once per preparation. Scan the reading text for navigation
        // and highlighting, even when speech leaves out a passage.
        wordDictionaries.prepare(for: speech.inputs.text)
        recent.removeAll { $0.chapterIndex == speech.chapterIndex }
        recent.append(speech)
        if recent.count > Self.capacity {
            recent.removeFirst(recent.count - Self.capacity)
        }
    }

    /// Note that `inputs` are being prepared in the background. False, and
    /// nothing noted, when they already are, so they are never prepared
    /// twice at once.
    mutating func beginPreparingInBackground(_ inputs: ChapterSpeechInputs) -> Bool {
        guard !isPreparingInBackground(inputs) else { return false }
        preparingInBackground.append(inputs)
        return true
    }

    /// Note that the background preparation of `inputs` has ended.
    mutating func endPreparingInBackground(_ inputs: ChapterSpeechInputs) {
        if let index = preparingInBackground.firstIndex(of: inputs) {
            preparingInBackground.remove(at: index)
        }
    }

    /// Whether `inputs` are being prepared in the background.
    func isPreparingInBackground(_ inputs: ChapterSpeechInputs) -> Bool {
        preparingInBackground.contains(inputs)
    }

    /// Whether speech prepared from exactly `inputs` is kept, or is being
    /// prepared in the background, asked without counting a miss or making
    /// any kept speech the most recent, as `speech(for:)` would.
    func isKeptOrPreparing(_ inputs: ChapterSpeechInputs) -> Bool {
        isKept(inputs) || isPreparingInBackground(inputs)
    }

    /// Whether `inputs` are being prepared in the background while no
    /// speech is kept for them yet, so that a caller can wait for that
    /// preparation rather than prepare them again; asked without counting a
    /// miss, as `isKeptOrPreparing(_:)` is.
    func isOnlyBeingPreparedInBackground(_ inputs: ChapterSpeechInputs) -> Bool {
        isPreparingInBackground(inputs) && !isKept(inputs)
    }

    /// Whether speech prepared from exactly `inputs` is kept, asked without
    /// counting a miss or making any kept speech the most recent.
    func isKept(_ inputs: ChapterSpeechInputs) -> Bool {
        lookAheadSpeech?.inputs == inputs || recent.contains { $0.inputs == inputs }
    }

    /// Forget the look-ahead's speech and the preparation it waits for, as
    /// the look-ahead itself is forgotten. Its speech stays among the
    /// recent chapters.
    mutating func forgetLookAhead() {
        lookAheadSpeech = nil
        awaitedByLookAhead = nil
    }

    /// Forget all kept speech, and the preparations the look-ahead and Play
    /// wait for, as a closed reader does. Background preparations still
    /// running end as usual, and keep nothing.
    mutating func removeAll() {
        recent.removeAll()
        lookAheadSpeech = nil
        awaitedByLookAhead = nil
        awaitedByPlay = nil
        preparingInBackground.removeAll()
    }
}
