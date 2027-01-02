import Foundation
import TextMouthParsers

// MARK: - Transcript Text (FR05)

/// A change of an audiobook's transcript text that arrived while its reader
/// was still loading, kept until loading ends.
struct TranscriptTextChange: Sendable {
    /// The text to show, or nil once the book has none.
    let text: TranscriptText?
}

/// Words that the voice speaks in an audiobook that a narrator reads.
struct NarrationSpeech {
    let text: String
    /// Where `text` begins in its chapter's text.
    let start: Int
    /// Where in `text` the voice begins.
    let offset: Int
    /// When these are passages without a recording (FR113), after which the
    /// recording goes on: the last of them, among their chapter's sentences
    /// and passages. Nil for the chapter's text to its end.
    let lastPassage: Int?
    /// The passages and sentences covered by `text`, still in chapter coordinates.
    let entries: ArraySlice<BookContentSentenceIndex>

    /// Move each passage's equations into this stretch of the transcript.
    var equations: [EquationMark] {
        var marks: [EquationMark] = []
        for entry in entries where entry.characterOffset >= start {
            for var mark in entry.equations ?? [] where mark.end > 0 && mark.end <= entry.characterCount {
                mark.end += entry.characterOffset - start
                marks.append(mark)
            }
        }
        return marks
    }
}

/// How an open audiobook's reader follows its transcript: transcribed,
/// transcribed again, edited in the user's editor, or deleted.
///
/// The library sends the transcript text through the readers' usual updates
/// (`LibraryBookEvent.transcriptReplaced`) once it is saved in the book's
/// package. The reader shows it in place of the text it had, at the
/// sentence heard where the cursor stands; its audio plays on, and its
/// cursor, position, and bookmarks are untouched, since they count time,
/// which a transcript does not change.
extension ReaderViewModel {

    /// Shows `text` as this audiobook's transcript text, or none when nil.
    /// A reader still loading keeps it until loading ends, since what it
    /// loads may be the text from before.
    func showTranscript(_ text: TranscriptText?) {
        guard !hasClosed, isAudioBook else { return }
        guard !isLoading, content != nil else {
            transcriptWaitingForLoad = TranscriptTextChange(text: text)
            return
        }
        let earlier = content?.transcript
        content?.transcript = text
        carryPassages(from: earlier)
        // Refetch the words a voice was reading, or a recording whose next
        // stop changed. Keep a paused backend until its owner resumes it.
        // Where Am I? would otherwise have nothing to resume after its sound.
        if transcriptPlay != nil || nextPassageTurn?.time != recordingGivesWayAt {
            startPlayAfresh()
        } else if audioLayout == .multiFile,
                  earlier?.index.transcript.source?.passages != nil || text?.index.transcript.source?.passages != nil {
            // The track playing is unchanged, but a track already queued
            // behind it can have acquired or lost its own passages.
            nameFileAfterCurrentChapter()
        }
        // Text now shown has nothing withheld, and a transcript deleted has
        // no text to withhold: either way the reason it was not shown, from
        // the load, no longer applies.
        transcriptWithheld = nil
        refreshPlaybackUI(forceVisibleTextRefresh: true)
    }

    /// Brings the cursor and the place kept for Return, where they are in
    /// words that no audio reads (FR113), from `earlier`, the text shown
    /// before, into the one shown now. Where it lacks those words, only the
    /// time is left.
    func carryPassages(from earlier: TranscriptText?) {
        func carried(_ place: TextPlace) -> TextPlace {
            place.naming(place.passageMark(in: earlier), in: content?.transcript)
        }
        savedPassage = carried(TextPlace(chapter: savedChapterIndex, offset: savedCharacterOffset, passage: savedPassage)).passage
        if passageCursor != nil { moveCursorWithItsText(to: carried(cursorPlace)) }
    }

    /// Shows the transcript text that changed while this reader loaded, if
    /// any: called as loading ends.
    func showTranscriptWaitingForLoad() {
        guard let change = transcriptWaitingForLoad else { return }
        transcriptWaitingForLoad = nil
        showTranscript(change.text)
    }

    // MARK: Choosing the narrator or the book's text (FR113)

    /// Change only what produces the sound. A paused play starts fresh on
    /// resume, including a pause for Where Am I. A stopped book stays stopped.
    func chooseNarrationText(_ prefersText: Bool) {
        guard isAudioBook, !hasClosed, prefersNarrationText != prefersText else { return }
        prefersNarrationText = prefersText
        guard transcriptPlay != nil || narrationSpeech != nil else { return }
        startPlayAfresh()
    }

    /// Starts the play under way afresh at the cursor, a paused one as it
    /// resumes.
    private func startPlayAfresh() {
        if playbackBackendPaused {
            restartPlaybackBackendOnNextResume = true
            return
        }
        // A chapter downloaded during Where Am I also counts as playing.
        // Leave it to the announcement's end, which plays what is due then.
        guard isPlaybackUnderWay, !isWhereAmIUnderWay, !isWhereAmISpeakingOrSoundingItsEnd,
              !isWaitingOutChapterPause, audioPausedForMove == nil else { return }
        restartPlaybackAtCursor()
    }

    /// The service holding a paused play, including a voice reading timed words.
    var playbackBackendPaused: Bool {
        usesAudioPlayer ? audioPlaybackService.isPaused : speechService.isPaused
    }

    /// The transcript of a book that a narrator reads, whose text the voice
    /// may read too. One that TextMouth recognized is no book's text.
    private var narratedTranscript: TranscriptText? {
        content?.transcript.flatMap { $0.index.transcript.source?.knownOrigin == .narration ? $0 : nil }
    }

    /// The sentences and passages of the cursor's chapter in such a book.
    private var narratedEntries: [BookContentSentenceIndex] {
        narratedTranscript?.index.chapter(currentChapterIndex)?.sentences ?? []
    }

    /// The passages without a recording (FR113) that the recording comes to
    /// next from the cursor on, and the voice reads.
    var nextPassageTurn: TranscriptPassageTurn? {
        narratedTranscript?.passageTurn(
            atAudioOffset: currentCharacterOffset, passage: passageCursor, inChapter: currentChapterIndex
        )
    }

    /// Whether the voice and the recording take turns in the cursor's
    /// chapter, so that the recording can't be played on across its passages.
    var takesPassageTurns: Bool {
        takesPassageTurns(inChapter: currentChapterIndex)
    }

    /// A file with stops for the voice needs its own play limits set
    /// before the first sound, including when it follows another file.
    func takesPassageTurns(inChapter chapter: Int) -> Bool {
        narratedTranscript?.passageRanges(inChapter: chapter).isEmpty == false
    }

    /// A chapter that playback, the heading commands and the timer pass
    /// over: one the listener skips, or one a cut left with no recording.
    /// Keep the latter's place in playback when the voice will read a
    /// passage or the book's text.
    func isSilentSection(_ chapter: Int) -> Bool {
        if skipsAudioChapter(chapter) { return true }
        guard audioSegments.indices.contains(chapter),
              audioSegments[chapter].clips.allSatisfy({ $0.empty == true }),
              !takesPassageTurns(inChapter: chapter) else { return false }
        return !prefersNarrationText || narratedTranscript?.index.chapter(chapter)?.sentences.contains {
            $0.unrecorded == nil
        } != true
    }

    /// What the voice speaks from the cursor on, or nil when the recording
    /// plays there. With Text chosen it is only the transcript, starting at
    /// the timed sentence, or in the passage without a recording (FR113).
    /// Starting at the first sentence avoids reading the synthetic chapter
    /// label twice.
    ///
    /// With Narrator, and where no words are timed, it is only such passages,
    /// when the cursor is at them.
    /// In either case the entries carry any equations in the text to speak.
    var narrationSpeech: NarrationSpeech? {
        let entries = narratedEntries
        guard let text = narratedTranscript?.chapterText(currentChapterIndex), let first = entries.first else { return nil }
        if prefersNarrationText, entries.contains(where: { $0.unrecorded == nil }) {
            // Several cut sentences can all start at zero. The audio
            // cursor selects the last one, but Text reads all of them
            // when entering the heading without an explicit word.
            let atOpening = currentCharacterOffset == 0 && passageCursor == nil && first.endMilliseconds == 0
            let offset = atOpening ? first.characterOffset : max(first.characterOffset, cursorInShownText)
            guard offset >= 0, offset < text.utf16.count else { return nil }
            return NarrationSpeech(text: text, start: 0, offset: offset, lastPassage: nil, entries: entries[...])
        }
        guard let turn = nextPassageTurn, turn.isNow else { return nil }
        // Only their own words, which the voice prepares whole.
        let start = entries[turn.entries.lowerBound].characterOffset
        let end = text.index(atUTF16Offset: entries[turn.entries.upperBound].characterEnd)
        return NarrationSpeech(
            text: String(text[text.index(atUTF16Offset: start)..<end]), start: start,
            offset: max(0, cursorInShownText - start), lastPassage: turn.entries.upperBound, entries: entries[turn.entries]
        )
    }

    /// The recording has stopped where passages follow that nobody recorded
    /// (FR113), and the voice reads them. False when its chapter has ended
    /// instead.
    func readPassagesAfterRecording() -> Bool {
        guard let time = recordingGivesWayAt.map(Transcript.milliseconds) else { return false }
        // Without them, after a change of the text, the recording goes on
        // from the cursor, so that nothing of it is passed over.
        if let passage = narratedTranscript?.firstPassage(atMilliseconds: time, inChapter: currentChapterIndex) {
            moveCursor(toNarrationAt: passage.characterOffset)
        }
        playAudioChapter()
        return true
    }

    /// A passage can end within the last tenth of a second. Test its
    /// exact time against the indexed duration before giving up the tail
    /// of the recording. The ordinary cursor cannot tell those times apart.
    func recordingContinues(afterMilliseconds time: Int) -> Bool {
        guard let chapters = content?.contentIndex.chapters, chapters.indices.contains(currentChapterIndex) else { return false }
        let chapter = chapters[currentChapterIndex]
        let duration = chapter.audio?.duration ?? AudioBookParser.time(forCharacterOffset: chapter.characterCount)
        return time < Transcript.milliseconds(duration)
    }

    /// The voice has read the passages at the cursor, up to entry `last` of
    /// its chapter, and the recording goes on from the moment it stopped at.
    /// False when the chapter has ended instead.
    func playRecordingAfterPassages(upTo last: Int) -> Bool {
        let entries = narratedEntries
        guard let content, content.chapters.indices.contains(currentChapterIndex), entries.indices.contains(last)
        else { return false }
        // On a shared boundary the highlight, Where Am I and a new mark
        // must already refer to the next recorded words. At zero or on a
        // partial tick their time alone can still point to the passage.
        if let next = entries.dropFirst(last + 1).first, next.unrecorded == nil,
           next.startMilliseconds == entries[last].startMilliseconds {
            passageCursor = content.transcript?.passage(
                atTextOffset: next.characterOffset, heardAt: currentCharacterOffset, inChapter: currentChapterIndex
            )
        } else {
            passageCursor = TranscriptPassagePlace(entry: last, offset: entries[last].characterCount)
        }
        guard last + 1 < entries.count || recordingContinues(afterMilliseconds: entries[last].startMilliseconds) else { return false }
        playAudioChapter()
        return true
    }

    /// The voice speaks the word at `offset` in what it was given.
    func followNarrationWord(at offset: Int) {
        // A paused voice awaiting a fresh start still has the old text.
        guard transcriptPlay == cursorChapterPlay, !(restartPlaybackBackendOnNextResume && speechService.isPaused) else { return }
        moveCursor(toNarrationAt: narrationVoiceStart + (currentOffsetMap?.toOriginal(offset) ?? offset))
    }

    /// Advances the audiobook cursor to the time of the sentence at `offset`
    /// in the chapter's text. Never rewind within the sentence we joined,
    /// even if it began minutes ago. Words that this time alone wouldn't
    /// find again are named beside it.
    private func moveCursor(toNarrationAt offset: Int) {
        guard let content, let transcript = content.transcript, content.chapters.indices.contains(currentChapterIndex),
              let chapter = transcript.index.chapter(currentChapterIndex) else { return }
        let tick = Self.narrationTick(
            at: offset, among: chapter.sentences, from: currentCharacterOffset,
            length: content.chapters[currentChapterIndex].text.utf16.count
        )
        if tick != currentCharacterOffset { currentCharacterOffset = tick }
        passageCursor = transcript.passage(atTextOffset: offset, heardAt: tick, inChapter: currentChapterIndex)
    }

    /// The recording has played to `offset` in its chapter. Words that the
    /// cursor names (`passageCursor`) stay named until it moves on.
    func followRecording(to offset: Int) {
        let passage = offset == currentCharacterOffset ? passageCursor : nil
        currentCharacterOffset = offset
        passageCursor = passage
    }

    /// Round up to the first tick inside the sentence, so a later Play
    /// selects the same words. Only the end callback can finish a book.
    /// In a passage without a recording (FR113) round down: an earlier
    /// TextMouth plays on from the tick, and must play all the words after it.
    nonisolated static func narrationTick(
        at offset: Int, among sentences: [BookContentSentenceIndex], from current: Int, length: Int
    ) -> Int {
        guard length > 0, !sentences.isEmpty else { return current }
        let time = TranscriptText.chapterTime(atTextOffset: offset, among: sentences)
        let milliseconds = Transcript.milliseconds(time)
        let perTick = Int(1000 / audioCharsPerSecond)
        let entry = TranscriptText.entry(atTextOffset: offset, among: sentences)
        let isRecorded = !sentences.indices.contains(entry) || sentences[entry].unrecorded == nil
        let tick = milliseconds / perTick + (isRecorded && milliseconds % perTick != 0 ? 1 : 0)
        return max(current, min(length - 1, tick))
    }

    /// The audiobook controls keep their multipliers. At normal speed the
    /// listener hears the voice at their usual words per minute.
    func applyNarrationVoiceSettings() {
        speechService.setSpeedRealtime(settingsViewModel.wordsPerMinute * audioSpeed)
        speechService.setPitchRealtime(settingsViewModel.pitchMultiplier * audioPitch)
    }

    /// About how many ticks of the recording's clock the voice takes for a
    /// character of the book's text. The speed changes both alike.
    var narrationTicksPerCharacter: Double {
        let wordsPerMinute = settingsViewModel.wordsPerMinute
        guard let index = content?.transcript?.index, index.totalCharacterCount > 0, wordsPerMinute > 0 else { return 0 }
        let words = Double(index.totalWordCount) / Double(index.totalCharacterCount)
        return words / wordsPerMinute * 60 * Self.audioCharsPerSecond
    }

    /// Where a skip of `count` ticks leads from `place` in an audiobook. The
    /// passages of a narrated book that nobody recorded (FR113) count as if
    /// the recording had them, `ticksPerCharacter` for each character: a
    /// skip leads into them, through them, and out again, both ways.
    nonisolated static func place(
        skipping count: Int, from place: TextPlace, in content: DocumentContent, ticksPerCharacter: Double
    ) -> TextPlace {
        guard count != 0 else { return place }
        let recorded = content.chapterStartOffset(place.chapter).clampedPlus(place.offset)
        var end = recorded.clampedPlus(count)
        guard ticksPerCharacter.isFinite, ticksPerCharacter > 0, content.chapters.indices.contains(place.chapter) else {
            return normalizedPlace(chapterIndex: 0, offset: end, in: content)
        }

        /// Saturate estimates like the recording's clock. A saturated
        /// skip still has the passages before it to account for.
        func ticks(_ characters: Int) -> Int {
            let estimate = Double(max(0, characters)) * ticksPerCharacter
            return estimate < Double(Int.max) ? Int(estimate) : Int.max
        }
        // The first passage of the chapter still to be read. A finished
        // book, whose cursor is past its last tick, has read them all.
        let isFinished = recorded >= content.chapterStartOffset(place.chapter + 1)
        let next = isFinished ? nil : content.transcript?.passageTurn(
            atAudioOffset: place.offset, passage: place.passage, inChapter: place.chapter
        )?.entries.lowerBound

        // Where the skip ends, counted from the start of the book through
        // all the passages on the way as well.
        if let named = place.passage, named.entry == next { end = end.clampedPlus(ticks(named.offset)) }
        var passages: [(start: TextPlace, words: BookContentSentenceIndex)] = []
        guard let transcript = content.transcript else { return normalizedPlace(chapterIndex: 0, offset: end, in: content) }
        for (chapter, audio) in content.chapters.enumerated() {
            guard let text = transcript.index.chapter(chapter) else { continue }
            for run in transcript.passageRanges(inChapter: chapter) {
                let tick = narrationTick(
                    at: text.sentences[run.lowerBound].characterOffset, among: text.sentences, from: 0, length: audio.text.utf16Length
                )
                for entry in run {
                    let words = text.sentences[entry]
                    let named = TranscriptPassagePlace(entry: entry, offset: 0)
                    passages.append((TextPlace(chapter: chapter, offset: tick, passage: named), words))
                    if (chapter, entry) < (place.chapter, next ?? .max) { end = end.clampedPlus(ticks(words.characterCount)) }
                }
            }
        }

        // That leaves the recording's own clock, less each passage passed.
        var passed: TextPlace?
        for (start, words) in passages {
            var found = start
            let into = end.clampedMinus(content.globalOffset(chapterIndex: start.chapter, localOffset: start.offset))
            guard into >= 0 else { break }
            guard into >= ticks(words.characterCount) else {
                let text = transcript.text(of: words, inChapter: start.chapter) ?? ""
                found.passage?.offset = text.snappedWordStart(at: Int(Double(into) / ticksPerCharacter))
                return found
            }
            end -= ticks(words.characterCount)
            found.passage?.offset = words.characterCount
            passed = found
        }
        let landed = normalizedPlace(chapterIndex: 0, offset: end, in: content)
        // Right after a passage its own moment goes on, so the place says
        // that the passage has been read.
        if let passed, (passed.chapter, passed.offset) == (landed.chapter, landed.offset) { return passed }
        return landed
    }

    /// Retire either side of a handover before stopping it. A jump while
    /// paused need not start a new play to replace the old end callback.
    func stopTranscriptPlay() {
        // The stretch after the final passage has no stop of its own, but
        // a paused jump or a failure discards that player's end too.
        // On failure the service has already released its player.
        guard transcriptPlay != nil || recordingGivesWayAt != nil || takesPassageTurns else { return }
        chapterPlaybackGeneration += 1
        recordingGivesWayAt = nil
        guard transcriptPlay != nil else { return }
        releaseNarrationVoice()
        isCurrentlyPaused = false
        isCurrentlyPlaying = false
    }

    /// Leave the voice ready for Where Am I when playback returns to audio,
    /// including when a spoken chapter reached its natural end.
    func releaseNarrationVoice() {
        transcriptPlay = nil
        isWaitingForNarrationEnd = false
        currentOffsetMap = nil
        spokenEquations = (false, nil)
        // A plain stop keeps rendered audio for a resume. The next play
        // here starts from the recording clock and may never use speech
        // again. Drop both the chapter string and its rendered samples.
        speechService.releaseSpeech()
        speechService.restoreEngineVolume()
        speechService.setSpeedRealtime(settingsViewModel.wordsPerMinute)
        speechService.setPitchRealtime(settingsViewModel.pitchMultiplier)
    }

    // MARK: Places in the Text Shown

    /// Where the cursor stands in the text shown of its chapter
    /// (`shownText(of:chapterIndex:cursorOffset:passage:)`): the cursor
    /// itself, or, in an audiobook's transcript, the start of the sentence
    /// heard there, or its place in the words that it names.
    var cursorInShownText: Int {
        guard let content, content.chapters.indices.contains(currentChapterIndex) else { return currentCharacterOffset }
        return Self.shownText(
            of: content, chapterIndex: currentChapterIndex, cursorOffset: currentCharacterOffset, passage: passageCursor
        ).offset
    }

    /// The cursor for the place `textOffset` in the text shown of chapter
    /// `chapterIndex`, the other way round from `cursorInShownText`: the
    /// same place, or, in an audiobook's transcript, the time the sentence
    /// there was heard, as the audio cursor counts it. In a passage that no
    /// audio reads (FR113) it names the start of the sentence there as well.
    ///
    /// `shown` is the book's text, `current`, or the one it had before, which
    /// Book content keeps while VoiceOver is in it. A time is the same in
    /// both; any other place is found again by its words, as the cursor is
    /// when the text is replaced (`showEditedText(_:movedPlaces:)`).
    nonisolated static func cursor(
        atTextOffset textOffset: Int,
        chapterIndex: Int,
        of shown: DocumentContent,
        in current: DocumentContent
    ) -> TextPlace {
        if let transcript = shown.transcript {
            let offset = transcript.audioOffset(atTextOffset: textOffset, inChapter: chapterIndex)
            let start = transcriptSentenceStart(in: shown, chapterIndex: chapterIndex, textOffset: textOffset) ?? textOffset
            let mark = transcript.mark(atTextOffset: start, heardAt: offset, inChapter: chapterIndex)
            return TextPlace(chapter: chapterIndex, offset: offset).naming(mark, in: current.transcript)
        }
        let place = TextPlace(chapter: chapterIndex, offset: textOffset)
        return showsSameText(shown, as: current) ? place : PlaceRelocator.relocate(place, from: shown, to: current)
    }

    /// Where the sentence at `textOffset` in chapter `chapterIndex` begins, the
    /// one `cursor(atTextOffset:chapterIndex:of:in:)` gives the time of, as
    /// the transcript shown there divides its text: captions may have no mark
    /// at a sentence's end. The chapter's heading goes with its first
    /// sentence. A passage that no audio reads (FR113) is divided as a text
    /// book's paragraph is. Nil in any text but a transcript's.
    ///
    /// At the start of a page fitted backwards, `afterPartialEntry` asks
    /// only for the entry after a cut through a timed one. Starting halfway
    /// through it would put words before the page at the page's audio time.
    nonisolated static func transcriptSentenceStart(
        in content: DocumentContent, chapterIndex: Int, textOffset: Int, afterPartialEntry: Bool = false
    ) -> Int? {
        guard let transcript = content.transcript,
              let sentences = transcript.index.chapter(chapterIndex)?.sentences, !sentences.isEmpty else { return nil }
        let index = min(TranscriptText.entry(atTextOffset: textOffset, among: sentences), sentences.count - 1)
        let start = sentences[index].characterOffset
        if afterPartialEntry {
            guard textOffset > start, sentences[index].unrecorded == nil, index + 1 < sentences.count else { return nil }
            return sentences[index + 1].characterOffset
        }
        if textOffset > start, sentences[index].unrecorded != nil,
           let words = transcript.text(of: sentences[index], inChapter: chapterIndex) {
            let inside = sentenceStart(in: words, before: textOffset - start)
            if inside > 0 { return start + inside }
        }
        return index == 0 ? 0 : start
    }

    /// What tells the text shown from any other: the digest of the content.md
    /// it was read from, which changes as an open book is edited, or as its
    /// transcript is made, cleaned up, or deleted. Empty for a text with no
    /// such file, as an unlocked book's (FR41), and nil only with no text.
    var shownTextDigest: String? {
        content.map {
            ($0.transcript?.index.textCacheFingerprint ?? $0.contentIndex.textCacheFingerprint)?.cache.digest ?? ""
        }
    }
}
