import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - A Narration's Transcript (FMT46)

/// Makes the transcript of an audiobook imported from an EPUB's narration
/// (`EPUBNarration`): the book's own words, each sentence timed by the audio
/// that reads it, so the book's text follows the narration as a transcribed
/// audiobook's does. Nothing is recognized. What the narration leaves out is
/// kept beside the sentences, each passage with its place (FR113).
enum NarrationTranscript {
    /// Writes the transcript of `narration` into the package of `staged`, the
    /// audiobook an import made of it, whose audio `index` describes. A
    /// narration that reads no words, as a picture book's may, gets none.
    ///
    /// It blocks while it measures and fingerprints the audio, as an import
    /// does on its own thread.
    /// - Throws: what `TranscriptionPlan.make`,
    ///   `OutsideTranscript.transcript`, or the write throws.
    static func attach(_ narration: EPUBNarration, to staged: Book, index: BookContentIndex) throws {
        let phrases = phrases(of: narration, inFilesOf: index.restoredAudioSegments() ?? [])
        _ = try attach(phrases, passages: narration.unrecorded, source: .narration, to: staged, index: index)
    }

    /// Match the names before audio conversion to those after it, just as
    /// for a narrated EPUB. Tell the import whether any words were saved,
    /// since a text reference alone doesn't give the book a transcript.
    static func attach(_ conversion: DAISYAudioConversion, to staged: Book, index: BookContentIndex) throws -> Bool {
        guard !conversion.phrases.isEmpty || !conversion.unrecorded.isEmpty else { return false }
        let phrases = phrases(
            conversion.phrases, from: conversion.manifest.segments ?? [], inFilesOf: index.restoredAudioSegments() ?? []
        )
        return try attach(
            phrases, passages: conversion.unrecorded, source: .daisyNarration, to: staged, index: index
        )
    }

    /// Build the same timed transcript from either kind of SMIL narration.
    /// A DAISY book can have only an explicit note between audio clips.
    private static func attach(
        _ phrases: [String?: [EPUBNarration.Phrase]], passages: [TranscriptPassage], source: TranscriptSource,
        to staged: Book, index: BookContentIndex
    ) throws -> Bool {
        let plan = try TranscriptionPlan.make(
            for: staged,
            index: index,
            isDataless: DatalessFiles.isDataless,
            measure: TranscriptionPlan.duration(ofAudioFileAt:)
        )
        let languageCode = staged.epubLanguage.flatMap { Locale(identifier: $0).language.languageCode?.identifier }
        var sentencesByFile: [String: [TranscriptSentence]] = [:]
        var lengths: [String: Int] = [:]
        for file in plan.files {
            if !passages.isEmpty { lengths[file.path] = Transcript.milliseconds(file.duration) }
            sentencesByFile[file.path] = sentences(
                of: phrases[file.path] ?? [], fileLasting: file.duration, languageCode: languageCode
            )
        }
        guard sentencesByFile.values.contains(where: { !$0.isEmpty })
            || (source == .daisyNarration && !passages.isEmpty) else { return false }
        // A passage after a phrase that ends past its file belongs at
        // the file's end. Look up each duration once, even in a long book.
        let sections = passages.isEmpty ? [] : index.restoredAudioSegments() ?? []
        let placed = passages.map { passage in
            var held = passage
            let clips = sections.indices.contains(passage.chapter) ? sections[passage.chapter].clips : []
            if clips.indices.contains(passage.clip), let length = lengths[clips[passage.clip].file] {
                held.atMilliseconds = min(passage.atMilliseconds, length)
            }
            return held
        }
        let transcript = try OutsideTranscript.transcript(
            sentencesByFile: sentencesByFile, plan: plan, source: source, passages: placed
        )
        try TranscriptStore.write(transcript, into: staged.tmbDirectory)
        return true
    }

    /// The phrases of `narration` by the file that plays them in its
    /// audiobook, whose sections are `sections`: they list the narration's
    /// own clips, in the same order, each with its file as the import left
    /// it, where an Ogg file is an .m4a now.
    static func phrases(
        of narration: EPUBNarration, inFilesOf sections: [AudioSegment]
    ) -> [String?: [EPUBNarration.Phrase]] {
        phrases(narration.phrases, from: narration.sections, inFilesOf: sections)
    }

    /// Group the original phrases under the names of the tracks that play them.
    private static func phrases(
        _ phrases: [EPUBNarration.Phrase], from original: [AudioSegment], inFilesOf sections: [AudioSegment]
    ) -> [String?: [EPUBNarration.Phrase]] {
        let names = Dictionary(
            zip(original.flatMap(\.clips), sections.flatMap(\.clips)).map { ($0.file, $1.file) },
            uniquingKeysWith: { first, _ in first }
        )
        return Dictionary(grouping: phrases) { names[$0.clip.audioPath] }
    }

    /// One paragraph's words, in the order an audio file reads them.
    private struct Paragraph {
        /// The paragraph's number in the book.
        var number: Int
        var pieces: [TranscribedPiece] = []
        /// Whether the narration gave every piece its time itself, as it does
        /// where it times each word; an estimate is never kept as a word's.
        var isTimedByPiece = true
    }

    /// The sentences that `phrases`, all the narration has in one audio file
    /// `duration` seconds long, read, in the order they are heard there.
    ///
    /// Each paragraph is divided into sentences by itself, so a heading never
    /// runs into the text under it. A sentence that begins inside a phrase,
    /// as where the narration times whole paragraphs, begins at the time its
    /// share of the phrase's letters gives, which is an estimate.
    static func sentences(
        of phrases: [EPUBNarration.Phrase], fileLasting duration: TimeInterval, languageCode: String?
    ) -> [TranscriptSentence] {
        var paragraphs: [Paragraph] = []
        var last: EPUBNarration.Phrase?
        for phrase in phrases.sortedStably(by: { $0.clip.startTime < $1.clip.startTime }) {
            // Words the book plays twice from one stretch are in the file once.
            if let last, last.clip == phrase.clip, last.passages.map(\.text) == phrase.passages.map(\.text) { continue }
            last = phrase
            let parts = phrase.passages.flatMap { passage in
                pieces(of: passage.text).map { (paragraph: passage.paragraph, text: $0) }
            }
            let start = min(phrase.clip.startTime, duration)
            let end = phrase.clip.endTime == 0 ? duration : min(phrase.clip.endTime, duration)
            let length = parts.reduce(0) { $0 + $1.text.utf16.count }
            var read = 0
            for part in parts {
                let partStart = start + (end - start) * Double(read) / Double(length)
                read += part.text.utf16.count
                let partEnd = start + (end - start) * Double(read) / Double(length)
                if paragraphs.last?.number != part.paragraph { paragraphs.append(Paragraph(number: part.paragraph)) }
                let current = paragraphs.count - 1
                paragraphs[current].pieces.append(TranscribedPiece(text: String(part.text), start: partStart, end: partEnd))
                if parts.count > 1 { paragraphs[current].isTimedByPiece = false }
            }
        }

        // One builder for the file, since it keeps the sentences in order.
        var builder = TranscriptSentenceBuilder(languageCode: languageCode)
        var sentences: [TranscriptSentence] = []
        for paragraph in paragraphs {
            builder.add(TranscribedResult(
                start: paragraph.pieces.first?.start ?? 0,
                end: paragraph.pieces.last?.end ?? 0,
                pieces: paragraph.pieces
            ))
            for var sentence in builder.sentences.dropFirst(sentences.count) {
                if !paragraph.isTimedByPiece { sentence.words = [] }
                sentences.append(sentence)
            }
        }
        return sentences
    }

    /// `text` cut wherever a sentence can begin: at each space, which goes
    /// with the word after it, and, for the scripts that put no space between
    /// sentences, such as Japanese, after a full stop and what closes it.
    private static func pieces(of text: String) -> [Substring] {
        var pieces: [Substring] = []
        var start = text.startIndex
        var sentenceEnded = false
        for index in text.indices {
            let properties = text.unicodeScalars[index].properties
            let ends = properties.isSentenceTerminal && !text[index].isASCII
            let closes = properties.generalCategory == .closePunctuation || properties.generalCategory == .finalPunctuation
            if index > start, text[index].isWhitespace || (sentenceEnded && !ends && !closes) {
                pieces.append(text[start..<index])
                start = index
            }
            sentenceEnded = ends || (sentenceEnded && closes)
        }
        return pieces + [text[start...]].filter { !$0.isEmpty }
    }
}
