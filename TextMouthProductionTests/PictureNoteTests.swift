import AVFoundation
import os
import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

/// The short sound as a picture's description starts (FR64): which
/// descriptions have it, that places and words stay what they were, and that
/// the reader's direct speech, its rendered speech and a spoken export have
/// it at the same places. Nothing here speaks or plays: the voices are fakes
/// that hand over silence, and the sounds are recorded or read as samples.
@MainActor
final class PictureNoteTests: XCTestCase {
    /// The mark as text.
    private static let mark = String(PictureNoteMark.character)
    /// The sound the tests mix in.
    private static let sound = PictureNoteSound(name: BundledSound.highTone.rawValue, volume: 0.5)
    /// The sample rate the fakes write at.
    private nonisolated static let sampleRate = 22_050.0

    /// A chapter with a picture its author described, in a sentence, then one
    /// the computer described, then one with nothing to say of it.
    private func harbour() throws -> Chapter {
        let machine = "Image, described by the computer: A chart."
        let nothing = PictureWording.noDescription
        let markdown = try [
            "The harbour ![a small boat](<boat.png>) at dawn.",
            described(machine),
            described(nothing),
            "The end.",
        ].joined(separator: "\n\n")
        return try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
    }

    /// A picture with the computer's `words`, as content.md holds it.
    private func described(_ words: String) throws -> String {
        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: PictureFixtures.digest("3fa9c1d2e4b60718"), text: words))
        return "![" + MarkdownLiteral.escaped(words) + "](<fig.png>)" + marker.markdown
    }

    /// The speech of a chapter with the chosen pictures and sections.
    private func speech(
        of chapter: Chapter, under reading: PictureReading = .all, notes: Bool = true, skipping: [SkippedHeading] = [],
        pauses: Double = 0
    ) -> ReaderViewModel.ChapterSpeech {
        ChapterSpeechInputs(
            chapterIndex: 0, text: chapter.text,
            skippedRanges: chapter.skippedRanges(for: skipping),
            pictures: chapter.pictures, pictureReading: reading, notesPictures: notes,
            repeatedSymbolRule: RepeatedSymbolRule(
                style: .repeatEach,
                threshold: SettingsPolicy.repeatedSymbolThreshold.defaultValue,
                symbols: SettingsPolicy.repeatedSymbolSet.defaultValue
            ),
            punctuationPauseLevel: pauses, substitutions: .none
        ).prepare()
    }

    // MARK: - Which Descriptions

    /// The author's and the computer's descriptions each have a mark before
    /// their first word, words that say there is none have none, and without
    /// the marks the speech is what it is with the sound off.
    func testEachSpokenDescriptionHasAMarkBeforeIt() throws {
        let chapter = try harbour()
        let marked = speech(of: chapter)

        XCTAssertEqual(marked.text.components(separatedBy: Self.mark).count - 1, 2)
        XCTAssertTrue(marked.text.contains("harbour \(Self.mark)a small boat at dawn."), marked.text)
        XCTAssertTrue(marked.text.contains("\(Self.mark)Image, described by the computer: A chart."), marked.text)
        XCTAssertEqual(marked.text.replacingOccurrences(of: Self.mark, with: ""), speech(of: chapter, notes: false).text)
    }

    /// A description that isn't spoken has no mark: the computer's under
    /// "Author's descriptions only", and any under "Not at all", whose speech
    /// is then the same as with the sound off.
    func testASilentDescriptionHasNoMark() throws {
        let chapter = try harbour()

        let authorOnly = speech(of: chapter, under: .authorOnly).text
        XCTAssertEqual(authorOnly.components(separatedBy: Self.mark).count - 1, 1)
        XCTAssertTrue(authorOnly.contains("\(Self.mark)a small boat"), authorOnly)
        XCTAssertEqual(speech(of: chapter, under: .none).inputs, speech(of: chapter, under: .none, notes: false).inputs)
        XCTAssertFalse(PictureNoteMark.isIn(speech(of: chapter, under: .none).text))
    }

    /// A picture of a chapter's first letter is part of a word, which no
    /// sound splits; Chinese, which puts no space between words, has the
    /// sound; so has a description beside a comma or a bracket.
    func testNoMarkSplitsAWord() {
        let samples: [(before: String, words: String, after: String, isMarked: Bool)] = [
            ("", "T", "he tide turned.", false),
            ("The ti", "d", "e turned.", false),
            ("Chapter 1", "2", " begins.", false),
            ("", "A boat", ", then a quay.", true),
            ("The harbour (", "a boat", ") lay still.", true),
            ("老周推船", "一只小船", "下水。", true),
        ]
        for sample in samples {
            let line = PictureLine(characterOffset: sample.before.utf16Length, length: sample.words.utf16Length, source: .author)
            let text = sample.before + sample.words + sample.after
            XCTAssertEqual(
                PictureNoteMark.places(of: [line], in: text, under: .all), sample.isMarked ? [line.characterOffset] : [], text
            )
        }
        // A place outside the text, which no parse gives, marks nothing.
        XCTAssertEqual(PictureNoteMark.places(of: [PictureLine(characterOffset: 3, length: 9, source: .author)], in: "Short.", under: .all), [])
    }

    /// A description in a skipped section isn't spoken, and has no mark.
    func testADescriptionInASkippedSectionHasNoMark() throws {
        let markdown = "# One\n\nWords.\n\n# Two\n\n![A boat](<boat.png>)\n\n# Three\n\n![A quay](<quay.png>)"
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        let skipped = try XCTUnwrap(chapter.headings.first { $0.text == "Two" })

        let text = speech(of: chapter, skipping: [SkippedHeading(skipped)]).text

        XCTAssertFalse(text.contains("boat"))
        XCTAssertTrue(text.contains("\(Self.mark)A quay"), text)
        XCTAssertEqual(text.components(separatedBy: Self.mark).count - 1, 1)
    }

    /// A skipped part of a comic can cut several consecutive descriptions.
    /// Keep a mark at the shared boundary only for a picture that survives.
    func testOnlyTheFirstPictureAfterAdjacentCutsKeepsItsMark() {
        let part = Heading(level: 1, text: "One")
        let page = Heading(level: 3, text: "Two", characterOffset: 4)
        let peer = Heading(level: 1, text: "End", characterOffset: 8)
        let headings = [part, page, peer]
        for endsWithPicture in [false, true] {
            let pictures = headings.filter { endsWithPicture || $0.id != peer.id }.map {
                PictureLine(characterOffset: $0.characterOffset, length: 3, source: .author)
            }
            let chapter = Chapter(text: "One\nTwo\nEnd", headings: headings, pictures: pictures)
            // Two older choices and one new choice remove the same pictures.
            for skips in [[SkippedHeading(part), SkippedHeading(page)], [SkippedHeading(part, includesSubheadings: true)]] {
                let spoken = speech(of: chapter, skipping: skips)
                XCTAssertEqual(spoken.text, endsWithPicture ? "\(Self.mark)End" : "End")
                XCTAssertEqual(spoken.offsetMap.toOriginal(0), 8)
            }
        }
    }

    // MARK: - Places

    /// Every place in the book is where it was in the speech, a mark later
    /// for each description before it, and back again. A description's own
    /// place is its mark, so that speech started there starts with the sound.
    func testPlacesFollowTheMarks() throws {
        let chapter = try harbour()
        for pauses in [0.0, 2.0] {
            let marked = speech(of: chapter, pauses: pauses)
            let plain = speech(of: chapter, notes: false, pauses: pauses)
            let starts = PictureNoteMark.places(of: chapter.pictures, in: chapter.text, under: .all)
            XCTAssertEqual(starts.count, 2)
            for offset in 0...chapter.text.utf16Length {
                let before = starts.filter { $0 < offset }.count
                XCTAssertEqual(marked.offsetMap.toModified(offset), plain.offsetMap.toModified(offset) + before, "\(offset), pauses \(pauses)")
            }
            for start in starts {
                let place = marked.offsetMap.toModified(start)
                XCTAssertTrue(marked.text[marked.text.index(atUTF16Offset: place)...].hasPrefix(Self.mark))
                XCTAssertEqual(marked.offsetMap.toOriginal(place), start)
                XCTAssertEqual(marked.offsetMap.toOriginal(place + 1), start, "the description's first word")
            }
        }
    }

    // MARK: - Chunks

    /// A description begins an utterance, which ends before the next one,
    /// and the utterances together are the whole text. A place inside a
    /// description begins none.
    func testADescriptionBeginsAnUtterance() throws {
        let text = speech(of: try harbour()).text
        let chunks = DirectSpeechChunk.all(of: text, maximumLength: 1_000)

        XCTAssertEqual(chunks.map(\.startsDescription), [false, true, true])
        XCTAssertEqual(chunks.map { $0.words(of: text) }.joined(), text)
        XCTAssertEqual(chunks[1].words(of: text), "\(Self.mark)a small boat at dawn.\n\n")
        let inside = DirectSpeechChunk.starting(at: chunks[1].start + 3, in: text, maximumLength: 1_000)
        XCTAssertFalse(inside.startsDescription)
        XCTAssertEqual(inside.end, chunks[1].end)
    }

    /// White space before a chapter's first description makes no utterance
    /// of its own, and marks that touch characters which join what follows
    /// them still let the chunks go on to the text's end.
    func testTheChunksAlwaysGoOn() {
        let spaced = DirectSpeechChunk.all(of: "\n\n\(Self.mark)A boat.", maximumLength: 50)
        XCTAssertEqual(spaced, [DirectSpeechChunk(start: 0, end: 10, isPartial: false, startsDescription: true)])
        for text in ["\u{600}\(Self.mark)A boat.", "A\(Self.mark)\u{301}b", "\(Self.mark)\(Self.mark)A", Self.mark] {
            for limit in 1...4 {
                let chunks = DirectSpeechChunk.all(of: text, maximumLength: limit)
                XCTAssertLessThanOrEqual(chunks.count, text.utf16Length + 1)
                XCTAssertEqual(chunks.last?.end, text.utf16Length)
            }
        }
    }

    /// No voice is handed a mark: the guard makes it a space.
    func testNoVoiceIsHandedAMark() {
        let text = "\(Self.mark)A boat < b > here."
        for guarded in [SpeechMarkupGuard.neutralized(text), SpeechMarkupGuard.neutralizedStrictly(text)] {
            XCTAssertTrue(guarded.hasPrefix(" A boat"), guarded)
            XCTAssertEqual(guarded.utf16Length, text.utf16Length)
        }
    }

    // MARK: - Direct Speech

    /// Two pictures inside a stretch that a substitution rewrote can have
    /// their places in the speech out of order, or one place: each place has
    /// one mark, and the speech is whole.
    func testMarksMayComeOutOfOrder() {
        let speech = TextTransformation(modifiedText: "A pier.", offsetMaps: [])
        for offsets in [[5, 2], [2, 5, 5], [2, 2, 5]] {
            let marked = PictureNoteMark.marking(speech, at: offsets)
            XCTAssertEqual(marked.modifiedText, "A \(Self.mark)pie\(Self.mark)r.", "\(offsets)")
            XCTAssertEqual((0...9).map(marked.offsetMap.toOriginal), [0, 1, 2, 2, 3, 4, 5, 5, 6, 7], "\(offsets)")
        }
    }

    /// The sound is asked for once what stands before a description has been
    /// said, and the voice gets the description only when the sound has been
    /// heard, so that it covers no word however fast the speech is. No other
    /// utterance has it, nor does a start in the middle of a description. A
    /// pause, a stop, or a move while the sound is heard lets go of the
    /// description, which is never spoken behind the listener's back.
    func testDirectSpeechPlaysTheSoundBeforeADescriptionsFirstWord() throws {
        let text = speech(of: try harbour()).text
        let service = SpeechService(userDefaults: makeSandboxedPreferences("picture-note-speech"))
        defer { service.stop() }
        var utterances: [AVSpeechUtterance] = []
        /// The system's uptime when the last of them was handed over.
        var handedOverAt: TimeInterval = 0
        service._directUtteranceRecorderForTesting = {
            utterances.append($0)
            handedOverAt = ProcessInfo.processInfo.systemUptime
        }
        let sounds = TimedSoundEffects(preferences: makeSandboxedPreferences("picture-note-sounds"), player: SilentSoundEffectPlayer())
        service.soundEffects = sounds
        // Longer than a render may be, so that no voice is asked for one.
        let long = text + String(repeating: "\nThe tide turned.", count: SpeechRenderCoordinator.maximumTextLength / 16)
        /// The utterance `index` of those handed over.
        func utterance(_ index: Int) throws -> AVSpeechUtterance {
            try XCTUnwrap(utterances.indices.contains(index) ? utterances[index] : nil, "no utterance \(index)")
        }
        /// Tells speech that the utterance `index` started.
        func start(_ index: Int) throws {
            service.speechSynthesizer(AVSpeechSynthesizer(), didStart: try utterance(index))
            waitForMainQueueTurn()
        }
        /// Tells speech that the utterance `index` ended, and does `next` right after, while a sound that follows is still heard.
        func finish(_ index: Int, then next: @escaping @Sendable () -> Void = {}) throws {
            service.speechSynthesizer(AVSpeechSynthesizer(), didFinish: try utterance(index))
            DispatchQueue.main.async(execute: next)
            waitForMainQueueTurn()
        }
        /// Waits for the description `index` of the utterances, and checks that its sound came as long before it as it is heard.
        func waitForDescription(_ index: Int, line: UInt = #line) throws {
            XCTAssertTrue(eventually { utterances.count > index }, "the description was never handed over", line: line)
            let wait = try handedOverAt - XCTUnwrap(sounds.times.last, line: line)
            XCTAssertGreaterThanOrEqual(wait, PictureNoteSound.longestLead, line: line)
        }

        service.speak(long)
        try start(0)
        XCTAssertEqual(utterances.count, 1, "a description waits for the end of what stands before it")
        XCTAssertEqual(sounds.times.count, 0)
        for description in 1...2 {
            try finish(description - 1)
            XCTAssertEqual(sounds.times.count, description)
            try waitForDescription(description)
            try start(description)
            XCTAssertEqual(sounds.times.count, description, "the sound is not heard again as the words start")
        }
        XCTAssertEqual(utterances.count, 4, "the text after the last description is queued behind it, as any other")
        try finish(2)
        try start(3)
        XCTAssertEqual(sounds.times.count, 2, "the text after the last description")
        XCTAssertFalse(utterances.contains { PictureNoteMark.isIn($0.speechString) })

        utterances.removeAll()
        service.speak(long, fromCharOffset: DirectSpeechChunk.all(of: long, maximumLength: .max)[1].start + 3)
        XCTAssertEqual(utterances.count, 1, "a start inside a description is spoken at once")
        XCTAssertEqual(sounds.times.count, 2, "a start inside a description")

        // Paused as the words before a description end: neither it nor its sound is heard until Play.
        utterances.removeAll()
        service.speak(long)
        try start(0)
        service.pause()
        try finish(0)
        XCTAssertEqual([utterances.count, sounds.times.count], [1, 2])
        XCTAssertTrue(service.resume())
        XCTAssertEqual(sounds.times.count, 3)
        try waitForDescription(1)
        XCTAssertTrue(try utterance(1).speechString.contains("a small boat"))

        // Paused while the sound is heard: Play begins the same description again, sound and all.
        try finish(1) { service.pause() }
        spinMainRunLoop(for: PictureNoteSound.longestLead * 2)
        XCTAssertEqual([utterances.count, sounds.times.count], [2, 4], "nothing is spoken while paused")
        XCTAssertTrue(service.resume())
        XCTAssertEqual(sounds.times.count, 5)
        try waitForDescription(2)
        XCTAssertTrue(try utterance(2).speechString.contains("A chart"))

        /// Checks that the start is spoken `count` times, and the description never, when speech does `leave` while the sound is heard.
        func assertOnlyTheStartIsSpoken(_ count: Int, after leave: @escaping @Sendable () -> Void, line: UInt = #line) throws {
            utterances.removeAll()
            service.speak(long)
            try finish(0, then: leave)
            spinMainRunLoop(for: PictureNoteSound.longestLead * 2)
            XCTAssertEqual(utterances.count, count, line: line)
            XCTAssertFalse(utterances.contains { $0.speechString.contains("a small boat") }, line: line)
        }
        try assertOnlyTheStartIsSpoken(1, after: { service.stop() })
        try assertOnlyTheStartIsSpoken(2, after: { service.seek(toCharOffset: 0) })
        XCTAssertEqual(sounds.times.count, 7)

        // With the sound off, a text prepared before that is spoken without a wait.
        utterances.removeAll()
        sounds.soundsEnabled = false
        service.speak(long)
        try start(0)
        XCTAssertEqual(utterances.count, 2)
        XCTAssertEqual(sounds.times.count, 7)
    }

    // MARK: - Audio

    /// The sound's samples at `Self.sampleRate`, and the frames before the
    /// first that isn't silent.
    private func samples() throws -> [Float] {
        let samples = Self.sound.samples(atRate: Self.sampleRate)
        XCTAssertEqual(Double(samples.count) / Self.sampleRate, 0.15, accuracy: 0.02)
        let peak = try XCTUnwrap(samples.map(abs).max())
        XCTAssertGreaterThan(peak, 0.05)
        XCTAssertLessThanOrEqual(peak, 0.5, "louder than its volume lets it be")
        return samples
    }

    /// The bundled sound is read at any rate, at its volume, and a name with
    /// no file is no sound.
    func testTheSoundIsReadAtItsVolume() throws {
        let loud = try XCTUnwrap(PictureNoteSound(name: Self.sound.name, volume: 1).samples(atRate: Self.sampleRate).map(abs).max())
        XCTAssertEqual(try XCTUnwrap(try samples().map(abs).max()), loud / 2, accuracy: 0.001)
        XCTAssertEqual(PictureNoteSound(name: "No Such Sound", volume: 1).samples(atRate: Self.sampleRate), [])
    }

    /// Rendered speech has the sound before each description's words and
    /// nowhere else, and the map from text to audio leads to the sound at the
    /// description's own place, and to its words right after.
    func testRenderedSpeechHasTheSoundWhereADescriptionStarts() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let text = speech(of: try harbour()).text
        let written = OSAllocatedUnfairLock<[String]>(initialState: [])
        let engine = AudioEngineService(makeWriter: { SilentSpeechWriter(sampleRate: Self.sampleRate, written: written) })
        defer { engine.discardRenderedAudio() }
        let outcome = OSAllocatedUnfairLock<Bool?>(initialState: nil)

        engine.render(SpeechRenderRequest(text: text, voice: nil, pictureNote: Self.sound)) { installed in
            outcome.withLock { $0 = installed }
        }
        XCTAssertTrue(waitUntil(timeout: 20) { outcome.withLock { $0 } != nil }, "the render never ended")
        XCTAssertEqual(outcome.withLock { $0 }, true)

        let chunks = DirectSpeechChunk.all(of: text, maximumLength: .max)
        XCTAssertEqual(written.withLock { $0 }, chunks.map { SpeechMarkupGuard.neutralized($0.words(of: text)) })
        let lead = try leadFrameCount()
        var leads = 0
        for chunk in chunks {
            let start = chunk.start * SilentSpeechWriter.framesPerUnit + leads
            XCTAssertEqual(engine._frameForCharOffsetForTesting(chunk.start), AVAudioFramePosition(start))
            guard chunk.startsDescription else { continue }
            XCTAssertEqual(engine._frameForCharOffsetForTesting(chunk.start + 1), AVAudioFramePosition(start + lead), "its first word")
            leads += lead
        }
        let audio = try XCTUnwrap(engine._renderedSamplesForTesting())
        XCTAssertEqual(engine._frameForCharOffsetForTesting(text.utf16Length), AVAudioFramePosition(audio.count))
        try assertTheSoundStands(at: chunks, of: text, in: audio)
    }

    /// A spoken export has the same sound at the same places, for either
    /// kind of sample a voice writes.
    func testASpokenExportHasTheSoundWhereTheReaderDoes() throws {
        let text = speech(of: try harbour()).text
        for kind in [AVAudioCommonFormat.pcmFormatFloat32, .pcmFormatInt16] {
            let url = try makeSandboxDirectory("PictureNoteExport").appendingPathComponent("chapter.caf")
            // Louder than what counts as no sound, and far below the sound.
            let voice = FakeSpeechBufferSynthesizer(framesPerUnit: SilentSpeechWriter.framesPerUnit, amplitude: 0.0015, commonFormat: kind)

            let chapter = try SpeechChapterRenderer.render(
                title: "Harbour", texts: [text], voiceIdentifier: "voice", wordsPerMinute: 200, pitch: 1, trailingSilence: 0, to: url,
                synthesizer: voice, cancellation: BookExportCancellation(), pictureNote: Self.sound
            )

            let file = try AVAudioFile(forReading: url)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let channel = try XCTUnwrap(buffer.floatChannelData?[0])
            let audio = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            XCTAssertEqual(chapter.frameCount, Int64(audio.count))
            try assertTheSoundStands(at: DirectSpeechChunk.all(of: text, maximumLength: .max), of: text, in: audio)
        }
    }

    /// How many frames of the sound come before a description's words: all of
    /// it, but no more than 0.15 seconds.
    private func leadFrameCount() throws -> Int {
        min(try samples().count, Int(0.15 * Self.sampleRate))
    }

    /// Asserts that `audio`, made of the `chunks` of `text` with
    /// `SilentSpeechWriter.framesPerUnit` frames to a unit, holds the sound
    /// before the words of each chunk that begins a description, near silence
    /// elsewhere, and nothing more.
    private func assertTheSoundStands(at chunks: [DirectSpeechChunk], of text: String, in audio: [Float]) throws {
        let sound = try samples()
        let lead = try leadFrameCount()
        let descriptions = chunks.filter(\.startsDescription)
        XCTAssertEqual(audio.count, text.utf16Length * SilentSpeechWriter.framesPerUnit + descriptions.count * lead)
        var expected = [Float](repeating: 0, count: audio.count)
        for (number, chunk) in descriptions.enumerated() {
            let start = chunk.start * SilentSpeechWriter.framesPerUnit + number * lead
            for (index, sample) in sound.enumerated() where start + index < expected.count {
                expected[start + index] += sample
            }
        }
        let worst = zip(audio, expected).map { abs($0 - $1) }.max() ?? 1
        XCTAssertLessThan(worst, 0.003)
    }

    /// The sound doesn't hide a voice that says nothing: the export of a
    /// chapter in a script the voice can't speak still says so.
    func testTheSoundDoesNotHideASilentVoice() throws {
        let url = try makeSandboxDirectory("PictureNoteSilentVoice").appendingPathComponent("chapter.caf")
        XCTAssertThrowsError(try SpeechChapterRenderer.render(
            title: "Harbour", texts: ["\(Self.mark)A boat."], voiceIdentifier: "voice", wordsPerMinute: 200, pitch: 1, trailingSilence: 0,
            to: url, synthesizer: FakeSpeechBufferSynthesizer(isSilent: { _ in true }), cancellation: BookExportCancellation(),
            pictureNote: Self.sound
        )) { XCTAssertEqual($0 as? SpeechRenderFailure, .noSound("Harbour")) }
    }

    /// Audio rendered with another sound, or none, is not the audio wanted,
    /// but only for a text with a description in it.
    func testTheRendersSignatureNamesTheSound() {
        let other = PictureNoteSound(name: BundledSound.lowTone.rawValue, volume: 0.5)
        let marked = "\(Self.mark)A boat."
        XCTAssertNotEqual(
            SpeechRenderRequest(text: marked, voice: nil, pictureNote: Self.sound).signature,
            SpeechRenderRequest(text: marked, voice: nil, pictureNote: other).signature
        )
        XCTAssertEqual(
            SpeechRenderRequest(text: "A boat.", voice: nil, pictureNote: Self.sound).signature,
            SpeechRenderRequest(text: "A boat.", voice: nil).signature
        )
    }

    // MARK: - The Setting

    /// The sound is on until the user chooses None for it, also for one whose
    /// sounds were saved before there was one; None is kept; and the sound
    /// effects' switch and volume hold for it.
    func testTheSettingIsKeptWithTheSounds() {
        let store = makeSandboxedPreferences("picture-note-setting")
        let expected = PictureNoteSound(name: "tm-highTone", volume: 0.5)
        XCTAssertEqual(SoundEffectService.pictureNote(in: store), expected)
        SoundEffectService.assignmentsPreference.write([.play: "None"], to: store)
        XCTAssertEqual(SoundEffectService.pictureNote(in: store), expected)

        let sounds = SoundEffectService(preferences: store, player: SilentSoundEffectPlayer())
        XCTAssertEqual(sounds.pictureNote, expected)
        sounds.choose(SoundEffectService.noSound, for: .pictureDescription)
        XCTAssertNil(sounds.pictureNote)
        XCTAssertNil(SoundEffectService.pictureNote(in: store))
        XCTAssertEqual(SoundEffectService.assignmentsPreference.read(from: store)[.pictureDescription], "None")

        sounds.choose("tm-dip", for: .pictureDescription)
        XCTAssertEqual(sounds.pictureNote?.name, "tm-dip")
        sounds.volume = 0
        XCTAssertNil(sounds.pictureNote)
        sounds.volume = 0.25
        XCTAssertEqual(SoundEffectService.pictureNote(in: store), PictureNoteSound(name: "tm-dip", volume: 0.25))
        sounds.soundsEnabled = false
        XCTAssertNil(sounds.pictureNote)
        XCTAssertNil(SoundEffectService.pictureNote(in: store))
    }

    /// The sound's row stands beside Pictures read and nowhere else, with
    /// words of its own.
    func testTheRowStandsWithThePicturesSettings() {
        XCTAssertEqual(Set(SoundEvent.allCases).subtracting(SoundEvent.listedInSoundEffects), [.pictureDescription])
        XCTAssertEqual(SoundEffectsSettingsWording.soundLabel(.pictureDescription), "Picture Description sound")
        XCTAssertEqual(SoundEffectsSettingsWording.eventHint(.pictureDescription), "Plays when a picture's description starts")
    }

    /// A spoken export prepares a chapter as the reader does, marks and all,
    /// from the same settings.
    func testAnExportsSettingsCarryTheSound() throws {
        let store = makeSandboxedPreferences("picture-note-export")
        let chapter = try harbour()
        let content = DocumentContent(title: "Book", author: "Author", chapters: [chapter])
        let service = TextSubstitutionService(rules: [])
        var settings = SpeechPreparationSettings.current(substitutions: service, defaults: store)
        XCTAssertEqual(settings.pictureNote?.name, "tm-highTone")
        XCTAssertEqual(settings.inputs(forChapterAt: 0, of: content).notedPicturePlaces.count, 2)

        SoundEffectService.enabledPreference.write(false, to: store)
        settings = SpeechPreparationSettings.current(substitutions: service, defaults: store)
        XCTAssertNil(settings.pictureNote)
        XCTAssertEqual(settings.inputs(forChapterAt: 0, of: content).notedPicturePlaces, [])
    }
}

/// A voice that writes `framesPerUnit` frames of silence for each UTF-16
/// unit, in one piece as the write starts, and records what it was handed.
///
/// `@unchecked Sendable`, in this test file only: it holds constants alone.
private final class SilentSpeechWriter: SpeechBufferWriting, @unchecked Sendable {
    /// Frames for each unit: enough for the sound to end inside a short
    /// description.
    static let framesPerUnit = 200
    /// The rate it writes at.
    private let sampleRate: Double
    /// Where the texts handed over go.
    private let written: OSAllocatedUnfairLock<[String]>

    init(sampleRate: Double, written: OSAllocatedUnfairLock<[String]>) {
        self.sampleRate = sampleRate
        self.written = written
    }

    func start(
        _ utterance: AVSpeechUtterance,
        onBuffer: @escaping (AVAudioBuffer) -> Void,
        onFinish: @escaping @Sendable () -> Void,
        onCancel: @escaping @Sendable () -> Void
    ) {
        let words = utterance.speechString
        written.withLock { $0.append(words) }
        let frames = AVAudioFrameCount(words.utf16.count * Self.framesPerUnit)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(1, frames)) else { return onCancel() }
        buffer.frameLength = frames
        buffer.floatChannelData?[0].update(repeating: 0, count: Int(frames))
        onBuffer(buffer)
        onFinish()
    }

    func stop() {}
}
