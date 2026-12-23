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
        content?.transcript = text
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

    // MARK: Places in the Text Shown

    /// Where the cursor stands in the text shown of its chapter
    /// (`shownText(of:chapterIndex:cursorOffset:)`): the cursor itself, or,
    /// in an audiobook's transcript, the start of the sentence heard there.
    var cursorInShownText: Int {
        guard let content, content.chapters.indices.contains(currentChapterIndex) else { return currentCharacterOffset }
        return Self.shownText(of: content, chapterIndex: currentChapterIndex, cursorOffset: currentCharacterOffset).offset
    }

    /// The cursor for the place `textOffset` in the text shown of chapter
    /// `chapterIndex`, the other way round from `cursorInShownText`: the
    /// same place, or, in an audiobook's transcript, the time the sentence
    /// there was heard, as the audio cursor counts it.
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
            return TextPlace(chapter: chapterIndex, offset: transcript.audioOffset(atTextOffset: textOffset, inChapter: chapterIndex))
        }
        let place = TextPlace(chapter: chapterIndex, offset: textOffset)
        return showsSameText(shown, as: current) ? place : PlaceRelocator.relocate(place, from: shown, to: current)
    }

    /// Where the sentence at `textOffset` in chapter `chapterIndex` begins, the
    /// one `cursor(atTextOffset:chapterIndex:of:in:)` gives the time of, as
    /// the transcript shown there divides its text: captions may have no mark
    /// at a sentence's end. The chapter's heading goes with its first
    /// sentence. Nil in any text but a transcript's.
    nonisolated static func transcriptSentenceStart(in content: DocumentContent, chapterIndex: Int, textOffset: Int) -> Int? {
        guard let sentences = content.transcript?.index.chapter(chapterIndex)?.sentences, !sentences.isEmpty else { return nil }
        let index = sentences.firstIndex { $0.characterEnd > textOffset } ?? sentences.count - 1
        return index == 0 ? 0 : sentences[index].characterOffset
    }

    /// What tells the text shown from any other: the digest of the content.md
    /// it was read from, which changes as an open book is edited, or as its
    /// transcript is made, cleaned up, or deleted. Nil with no such file.
    var shownTextDigest: String? {
        (content?.transcript?.index.textCacheFingerprint ?? content?.contentIndex.textCacheFingerprint)?.cache.digest
    }
}
