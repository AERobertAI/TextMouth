import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The sentences a narrated EPUB's transcript is made of
/// (`NarrationTranscript.sentences`, FMT46): how the phrases the narration
/// times, words, sentences, or whole paragraphs, become the sentences a
/// transcript holds. `MediaOverlayImportTests` checks the transcript a
/// book's import writes. Also checks when a track can keep its timed text.
/// Shared with the iPhone's unit bundle.
final class NarrationTranscriptTests: XCTestCase {
    /// A partial download can turn off saving and name missing tracks
    /// without changing the original reading or confusing its two indexes.
    /// Only the reader's data is needed. No reader is made.
    func testPartialDownloadChangesOnlyItsOwnCopyOfTheReading() {
        var index = TranscriptFixtures.indexWithATranscript()
        let content = DocumentContent(
            title: "Tracks", author: "", chapters: [Chapter(title: "One", text: "one two", headings: [])],
            contentIndex: index
        )
        index.totalWordCount = 7
        let original = ReaderViewModel.LoadedContent(
            content: content, index: index, audioFiles: ["one.wav"], audioSegments: nil,
            audioTags: AudioMetadata(title: "Tracks"), shouldPersistContentIndex: true,
            cacheFormatVersion: nil, transcriptWithheld: .textInCloud
        )
        var partial = original
        partial.shouldPersistContentIndex = false
        partial.missingFiles = .chapters("2")
        index.transcript?.audioFiles.removeAll()

        XCTAssertTrue(original.shouldPersistContentIndex)
        XCTAssertNil(original.missingFiles)
        XCTAssertFalse(partial.shouldPersistContentIndex)
        XCTAssertEqual(partial.missingFiles, .chapters("2"))
        XCTAssertEqual(partial.content.contentIndex, TranscriptFixtures.indexWithATranscript())
        XCTAssertEqual(partial.index.totalWordCount, 7)
        XCTAssertEqual(original.index, partial.index)
        XCTAssertNotEqual(partial.index, index)
        XCTAssertEqual(partial.audioTags?.title, "Tracks")
        XCTAssertEqual(partial.transcriptWithheld, .textInCloud)
    }

    /// Taking the cleaned transcript to save must leave the preview and
    /// its original timings intact, even across copies of the preview.
    func testCleanupKeepsBothVersionsOfTheTimedText() throws {
        var source = TranscriptFixtures.twoFiles
        let rule = TranscriptCleanupRule(pattern: "ferry", replacement: "boat", wholeWord: true, evidence: 0, note: nil)
        let cleanup = TranscriptCleanup(rules: [rule])
        let preview = cleanup.preview(of: source)
        let copy = preview
        var forSaving = copy.cleaned
        forSaving.files.removeAll()
        source.files.removeAll()

        XCTAssertTrue(source.files.isEmpty && forSaving.files.isEmpty)
        XCTAssertEqual(preview.original, TranscriptFixtures.twoFiles)
        XCTAssertEqual(preview, cleanup.preview(of: TranscriptFixtures.twoFiles))
        XCTAssertEqual(copy.changedSentences, 1)
        let sentence = try XCTUnwrap(preview.cleaned.files.first?.sentences.first)
        XCTAssertEqual(sentence.text, "Quillwort grows by the boat slip.")
        XCTAssertEqual(sentence.endMilliseconds, 2_400)
    }

    /// One MPEG-1 layer III frame at 128 kb/s, 44.1 kHz, no padding.
    /// Only the header is read. No decoder opens these files.
    private func frame(filledWith byte: UInt8 = 0) -> Data {
        Data([0xFF, 0xFB, 0x90, 0]) + Data(repeating: byte, count: 413)
    }

    /// An ID3v1 title starts after the last frame. The same letters in
    /// the last frame belong to the sound, even at the same distance
    /// from the end. Split the real tag across two reads as well.
    func testOnlyATagAfterTheMP3FramesCanChangeFreely() throws {
        let url = try makeSandboxDirectory("Trailing MP3 Tag").appendingPathComponent("Reading.mp3")
        let firstRead = OwnAudioTagReader.maximumTagBytes + AudioContentSniffer.frameSearchLength
        let sound = frame() + frame()
        // Filling the middle leaves the same two complete final frames.
        let long = sound + Data(repeating: 0, count: firstRead - sound.count * 2 - 64) + sound
        func fingerprint(_ bytes: Data, title: String) throws -> FileFingerprint {
            let tag = Data(("TAG" + title).utf8)
            try (bytes + tag + Data(repeating: 0, count: 128 - tag.count)).write(to: url)
            return try XCTUnwrap(FileFingerprint(of: url, hasher: .md5, forTranscript: true))
        }
        let original = try fingerprint(long, title: "One")
        XCTAssertTrue(try fingerprint(long, title: "Two").fitsTranscript(of: original))
        let inside = try fingerprint(sound.dropLast(128), title: "One")
        XCTAssertFalse(try fingerprint(sound.dropLast(128), title: "Two").fitsTranscript(of: inside))
    }

    /// The app writes series and narrator as named text frames. Ignore
    /// those corrections, while still counting an unfamiliar frame of
    /// exactly the same form and size (FU108).
    func testMP3BookDetailsCanChangeButOtherCustomTagsStillCount() throws {
        let url = try makeSandboxDirectory("MP3 details").appendingPathComponent("Talk.MP3")
        let sound = frame() + frame()
        // Keep the timestamp and tag length fixed, as a tag editor can.
        func saved(_ series: String, _ number: String, _ narrator: String, custom: Bool = false) throws -> FileFingerprint {
            let details = NamedDetails(series: series, number: number, narrators: [narrator])
            var tag = MP3Tag(details: details).encoded()
            if custom {
                let name = try XCTUnwrap("NARRATOR".data(using: .utf16LittleEndian))
                let range = try XCTUnwrap(tag.range(of: name))
                tag.replaceSubrange(range, with: try XCTUnwrap("DURATION".data(using: .utf16LittleEndian)))
            }
            try (tag + sound).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: url.path)
            return try XCTUnwrap(FileFingerprint(of: url, hasher: .md5, forTranscript: true))
        }
        let original = try saved("Unit 3", "1", "Renée")
        let corrected = try saved("Unit 4", "2", "Agnès")
        XCTAssertEqual(original.stamp, corrected.stamp)
        XCTAssertNotEqual(original.digest, corrected.digest)
        XCTAssertTrue(corrected.fitsTranscript(of: original))
        let custom = try saved("Unit 3", "1", "10000", custom: true)
        XCTAssertFalse(try saved("Unit 3", "1", "15000", custom: true).fitsTranscript(of: custom))
    }

    /// Correcting an MP3 title in place leaves the sentences where they
    /// were. A different delay moves them, even with identical sound bytes.
    func testCorrectingAnMP3TitleKeepsTheTranscriptButChangingTheTimingOrSoundDoesNot() throws {
        let folder = try makeSandboxDirectory("Transcript MP3")
        let url = folder.appendingPathComponent("Reading.mp3")
        let book = Book(title: "Reading", format: .audio, filePath: url.path, md5Hash: "test",
                        tmbDirectoryName: folder.lastPathComponent + ".tmb")
        let index = BookContentIndex.build(fromChapters: [], format: .audio)
        let plan = TranscriptionPlan(files: [.init(path: url.lastPathComponent, url: url, duration: 1)])

        // An atomic write changes the file's identity even on a fast disk.
        func write(_ title: String, delay: Int = 576, byte: UInt8 = 0) throws {
            let gapless = MP3GaplessInfo(priming: delay, padding: 96, sampleCount: 44_100)
            let tag = MP3Tag(title: title, gapless: gapless).encoded()
            let audio = frame(filledWith: byte)
            try (tag + audio + audio).write(to: url, options: .atomic)
            let date = Date(timeIntervalSince1970: 1_000)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        try write("Part one")
        let words = TranscriptSentence(text: "Tickets, please.", startMilliseconds: 0, endMilliseconds: 900, words: [])
        let made = try OutsideTranscript.transcript(
            sentencesByFile: [url.lastPathComponent: [words]], plan: plan,
            source: TranscriptSource(origin: .attached, format: .webVTT)
        )
        let saved = try JSONDecoder().decode(Transcript.self, from: JSONEncoder().encode(made))
        let secondLook = TranscriptAudioSecondLook(for: book, audioChecks: folder)
        // Use the reader's check again after the finding has been cached.
        func fits(_ transcript: Transcript) -> Bool {
            if case .current = TranscriptTextLoader.audioCheck(
                of: transcript.audioFiles, for: book, audioIndex: index, isDataless: { _ in false },
                hasher: .md5, secondLook: secondLook
            ) { return true }
            return false
        }
        XCTAssertTrue(fits(saved))
        try write("Part two")
        let old = try XCTUnwrap(saved.files.first?.fingerprint)
        let new = try XCTUnwrap(FileFingerprint(of: url, hasher: .md5))
        XCTAssertEqual(old.stamp, new.stamp)
        XCTAssertNotEqual(old.digest, new.digest)
        XCTAssertTrue(fits(saved))
        XCTAssertTrue(fits(saved))
        // With no evidence of the old sound, even a cached new digest
        // cannot vouch for a transcript made by an older version.
        var legacy = saved
        legacy.files = saved.files.map { file in
            var copy = file
            copy.fingerprint.mp3PlaybackDigest = nil
            return copy
        }
        XCTAssertFalse(fits(legacy))
        try write("Part two", delay: 1152)
        XCTAssertFalse(fits(saved))
        try write("Part two", byte: 1)
        XCTAssertFalse(fits(saved))
    }

    /// The phrase heard from `start` to `end` that reads `texts`, each with
    /// its paragraph's number.
    private func phrase(_ start: Double, _ end: Double, _ texts: (paragraph: Int, text: String)...) -> EPUBNarration.Phrase {
        EPUBNarration.Phrase(
            clip: DAISYPlaybackSequence.Clip(audioPath: "voice.wav", startTime: start, endTime: end),
            passages: texts.map { EPUBNarration.Passage(text: $0.text, paragraph: $0.paragraph) }
        )
    }

    /// The sentences of `phrases` in a file of 60 seconds, each as
    /// "start-end text", its times in milliseconds, and then the number of
    /// its words that have times of their own, unless none has.
    private func sentences(of phrases: [EPUBNarration.Phrase], in language: String = "en") -> [String] {
        NarrationTranscript.sentences(of: phrases, fileLasting: 60, languageCode: language).map { sentence in
            "\(sentence.startMilliseconds)-\(sentence.endMilliseconds) \(sentence.text)"
                + (sentence.words.isEmpty ? "" : " (\(sentence.words.count))")
        }
    }

    /// The notice about timed words must still name a neighbouring book.
    /// Without a saved transcript the archive alone holds the DAISY text.
    func testDAISYNoticeNamesOtherBooksWithOrWithoutTimedWords() {
        var archive = ArchiveLeftovers(archiveName: "Talks.zip", holdsText: true, otherBooks: ["Notes.pdf"])
        let other = " Not imported from the archive: “Notes.pdf”. To import the rest, unpack the archive."
        XCTAssertEqual(
            ArchiveLeftoversWording.originalKept(bookTitle: "Talks", leftovers: archive),
            "The original file was kept: TextMouth imported the audio of “Talks” from the archive “Talks.zip”, "
                + "and the archive is the only copy of its text." + other
        )
        archive.importedTimedText = true
        XCTAssertEqual(
            ArchiveLeftoversWording.originalKept(bookTitle: "Talks", leftovers: archive),
            "TextMouth imported the audio of “Talks” with its timed text "
                + "and kept the archive “Talks.zip” in case it holds more text." + other
        )
    }

    /// Both readers preserve the original tick while repeating a sentence
    /// and choose the first representable tick inside the next one (FR113).
    func testSpokenWordsAdvanceOnlyOnTheRecordingClock() {
        let sentences = [
            BookContentSentenceIndex(characterOffset: 7, characterCount: 5, startMilliseconds: 0, endMilliseconds: 3050),
            BookContentSentenceIndex(characterOffset: 13, characterCount: 6, startMilliseconds: 3050, endMilliseconds: 4200),
        ]
        XCTAssertEqual(ReaderViewModel.narrationTick(at: 8, among: sentences, from: 23, length: 42), 23)
        XCTAssertEqual(ReaderViewModel.narrationTick(at: 13, among: sentences, from: 23, length: 42), 31)
        XCTAssertEqual(ReaderViewModel.narrationTick(at: 19, among: sentences, from: 31, length: 42), 41)
        XCTAssertEqual(ReaderViewModel.narrationTick(at: 17, among: [], from: 23, length: 42), 23)
    }

    /// Words the narration times one by one make whole sentences, and keep
    /// their times.
    func testWordsTimedOneByOneMakeSentences() {
        XCTAssertEqual(sentences(of: [
            phrase(0, 0.5, (0, "The")), phrase(0.5, 1, (0, " ferry")), phrase(1, 1.5, (0, " left.")),
            phrase(1.5, 2, (0, " Nobody")), phrase(2, 2.5, (0, " waved.")),
        ]), ["0-1500 The ferry left. (3)", "1500-2500 Nobody waved. (2)"])
    }

    /// A paragraph the narration times as a whole is divided into sentences,
    /// each given the share of the time that its letters have of the
    /// paragraph, with no word claiming such an estimate as its own. That
    /// goes for a language that puts no space between sentences too.
    func testAParagraphTimedAsAWholeIsDividedByItsLetters() {
        XCTAssertEqual(
            sentences(of: [phrase(10, 20, (0, "One two. Six is."))]), ["10000-15000 One two.", "15000-20000 Six is."]
        )
        XCTAssertEqual(
            sentences(of: [phrase(0, 4, (0, "猫が来た。犬も来た。"))], in: "ja"), ["0-2000 猫が来た。", "2000-4000 犬も来た。"]
        )
    }

    /// A heading is a sentence of its own, whether it is read apart from the
    /// text under it or in one phrase with it.
    func testAHeadingDoesNotRunIntoTheTextUnderIt() {
        XCTAssertEqual(
            sentences(of: [phrase(0, 1, (0, "Chapter One")), phrase(1, 2, (1, "It rained."))]),
            ["0-1000 Chapter One", "1000-2000 It rained."]
        )
        XCTAssertEqual(
            sentences(of: [phrase(0, 2.1, (0, "Chapter One"), (1, "It rained."))]),
            ["0-1100 Chapter One", "1100-2100 It rained."]
        )
    }

    /// The transcript follows the file, whatever order the book plays it in:
    /// a refrain played twice is in it once, and a phrase with no end, or
    /// one past the file's, ends with the file.
    func testTheSentencesFollowTheFile() {
        XCTAssertEqual(sentences(of: [
            phrase(5, 6, (3, "Refrain.")), phrase(0, 1, (0, "Verse.")), phrase(5, 6, (9, "Refrain.")),
            phrase(58, 0, (10, "The end.")), phrase(59, 60.5, (11, "Past the end.")),
        ]), [
            "0-1000 Verse. (1)", "5000-6000 Refrain. (1)", "58000-60000 The end.", "59000-60000 Past the end.",
        ])
    }
}
