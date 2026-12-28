import Foundation
import TextMouthParsers

// MARK: - Transcript Text (FR05)

/// A change of an audiobook's transcript text that arrived while its reader
/// was still loading, kept until loading ends.
struct TranscriptTextChange: Sendable {
    /// The text to show, or nil once the book has none.
    let text: TranscriptText?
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
        // Speech owns offsets into the old text. Stop it before replacing
        // its map, then start the new sentence (or recording) at the same time.
        let resume = transcriptPlay != nil && isPlaybackUnderWay
        if transcriptPlay != nil { stopTranscriptPlay() }
        // A cursor in words that no audio reads stays in them where the new
        // text has them too, and so does the place kept for Return.
        let earlier = content?.transcript
        func carried(_ place: TextPlace) -> TextPlace {
            var place = place
            place.passage = place.passage.flatMap { earlier?.mark(of: $0, inChapter: place.chapter) }
                .flatMap { text?.place(of: $0, at: place.offset, inChapter: place.chapter) }
            return place
        }
        content?.transcript = text
        savedPassage = carried(TextPlace(chapter: savedChapterIndex, offset: savedCharacterOffset, passage: savedPassage)).passage
        if passageCursor != nil { moveCursorWithItsText(to: carried(cursorPlace)) }
        if resume { playAudioChapter() }
        // Text now shown has nothing withheld, and a transcript deleted has
        // no text to withhold: either way the reason it was not shown, from
        // the load, no longer applies.
        transcriptWithheld = nil
        refreshPlaybackUI(forceVisibleTextRefresh: true)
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
        if playbackBackendPaused {
            restartPlaybackBackendOnNextResume = true
            return
        }
        // A chapter downloaded during Where Am I also counts as playing.
        // Leave it to the announcement's end, which uses the new choice.
        guard isPlaybackUnderWay, !isWhereAmIUnderWay, !isWhereAmISpeakingOrSoundingItsEnd,
              !isWaitingOutChapterPause, audioPausedForMove == nil else { return }
        restartPlaybackAtCursor()
    }

    /// The service holding a paused play, including a voice reading timed words.
    var playbackBackendPaused: Bool {
        usesAudioPlayer ? audioPlaybackService.isPaused : speechService.isPaused
    }

    /// Speak only the transcript, starting at the timed sentence, or in the
    /// passage without a recording at the cursor (FR113). Starting at the
    /// first sentence avoids reading the synthetic chapter label twice.
    /// Where only such passages have words, the recording has more to say.
    var narrationSpeech: (text: String, offset: Int)? {
        guard prefersNarrationText, let transcript = content?.transcript,
              transcript.index.transcript.source?.knownOrigin == .narration,
              let text = transcript.chapterText(currentChapterIndex),
              let entries = transcript.index.chapter(currentChapterIndex)?.sentences,
              let first = entries.first, entries.contains(where: { $0.unrecorded == nil }) else { return nil }
        let offset = max(first.characterOffset, cursorInShownText)
        guard offset >= 0, offset < text.utf16.count else { return nil }
        return (text, offset)
    }

    /// A word advances the audiobook cursor to its sentence's time. Never
    /// rewind within the sentence we joined, even if it began minutes ago.
    /// Words that this time alone wouldn't find again are named beside it.
    func followNarrationWord(at offset: Int) {
        guard transcriptPlay == cursorChapterPlay, let content, let transcript = content.transcript,
              content.chapters.indices.contains(currentChapterIndex) else { return }
        guard let chapter = transcript.index.chapter(currentChapterIndex) else { return }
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

    /// Invalidate speech before stopping it so a late end cannot turn a page.
    func stopTranscriptPlay() {
        guard transcriptPlay != nil else { return }
        chapterPlaybackGeneration += 1
        releaseNarrationVoice()
        isCurrentlyPaused = false
        isCurrentlyPlaying = false
    }

    /// Leave the voice ready for Where Am I when playback returns to audio,
    /// including when a spoken chapter reached its natural end.
    func releaseNarrationVoice() {
        transcriptPlay = nil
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
            let mark = transcript.passage(atTextOffset: start, heardAt: offset, inChapter: chapterIndex)
                .flatMap { transcript.mark(of: $0, inChapter: chapterIndex) }
            return TextPlace(chapter: chapterIndex, offset: offset, passage: mark.flatMap {
                current.transcript?.place(of: $0, at: offset, inChapter: chapterIndex)
            })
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
    nonisolated static func transcriptSentenceStart(in content: DocumentContent, chapterIndex: Int, textOffset: Int) -> Int? {
        guard let transcript = content.transcript,
              let sentences = transcript.index.chapter(chapterIndex)?.sentences, !sentences.isEmpty else { return nil }
        let index = sentences.firstIndex { $0.characterEnd > textOffset } ?? sentences.count - 1
        let start = sentences[index].characterOffset
        if sentences[index].unrecorded != nil, let words = transcript.text(of: sentences[index], inChapter: chapterIndex) {
            let inside = sentenceStart(in: words, before: textOffset - start)
            if inside > 0 { return start + inside }
        }
        return index == 0 ? 0 : start
    }

    /// What tells the text shown from any other: the digest of the content.md
    /// it was read from, which changes as an open book is edited, or as its
    /// transcript is made, cleaned up, or deleted. Nil with no such file.
    var shownTextDigest: String? {
        (content?.transcript?.index.textCacheFingerprint ?? content?.contentIndex.textCacheFingerprint)?.cache.digest
    }
}
