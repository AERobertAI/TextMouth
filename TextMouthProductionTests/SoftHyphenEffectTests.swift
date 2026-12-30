import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers
@testable import TextMouthSearch

/// Speech, search and braille for books that keep soft hyphens (U+00AD).
/// The measurements of November 9, 2026 (readers/kf8-followups) led the
/// MOBI 6 and KF8 readers to omit them (`ParserUtilities.removingSoftHyphens`).
/// For every other book, check the spoken words and the positions in the original.
///
/// - Search in Book: Foundation does not find the word, so a search leaves the marks out of what it looks through; a
///   regular expression meets them (this class).
/// - Braille: liblouis writes a hyphen cell for it, dots 3-6, "hy-phenation", so the app leaves it out before (B172, this
///   class, through the real liblouis: the helper on the Mac, the library in the app on the iPhone).
/// - Speech: the engine reads it as it reads a hyphen, a longer word with a break in it; that was measured offline
///   by `Scripts/agents/probes/speech-soft-hyphen-probe.swift`, which renders audio and plays nothing, and its results
///   are recorded at the end of that file (no test renders speech here, so the host is never asked to).
final class SoftHyphenEffectTests: XCTestCase {

    /// The hyphen-minus cell of Unicode braille: dots 3 and 6.
    private let hyphenCell = "\u{2824}"

    // MARK: - Speech

    /// Prepare exactly the written words, with no rendering or system voice.
    private func inputs(_ text: String, rules: SubstitutionPass = .none) -> ChapterSpeechInputs {
        ChapterSpeechInputs(
            chapterIndex: 0, text: text, repeatedSymbolRule: .init(style: .repeatEach, threshold: -1, symbols: ""),
            punctuationPauseLevel: 0, substitutions: rules
        )
    }

    /// Speech sees a whole word even across several cuts. The stored chapter
    /// keeps its spelling, including literal entity names and other invisible characters.
    func testOnlySoftHyphensAreSilent() {
        let rest = " a-b &shy; &#173; a\u{200B}b\u{2060}c 👩‍🔧 क्‍ष क्‌ष"
        let source = "\u{AD}Buch\u{AD}\u{AD}laden\u{AD}" + rest
        let spoken = inputs(source).prepare()
        XCTAssertTrue(spoken.text.utf8.elementsEqual(("Buchladen" + rest).utf8))
        XCTAssertTrue(spoken.inputs.text.utf8.elementsEqual(source.utf8))
        XCTAssertEqual(spoken.offsetMap.stages.count, 4)
        let plain = inputs(String(repeating: "a\u{A0}b\u{12D}", count: 250_000)).prepare()
        XCTAssertEqual(plain.offsetMap.stages.count, 3)
        XCTAssertFalse(plain.offsetMap.hasChanges)
        XCTAssertTrue(plain.text.utf8.elementsEqual(plain.inputs.text.utf8))
    }

    /// Count every surviving UTF-16 unit by hand, including both halves of
    /// a surrogate pair. Each cut leads to the next surviving unit or the end.
    func testEveryOffsetInRandomlyDividedWords() {
        var random = BenchmarkProse(seed: 0xB382)
        let pieces = ["a", "ß", "你", "🧵", "\u{301}", "\u{200D}", "\u{200B}", " ", "\r", "\n", "\u{AD}", "\u{AD}\u{AD}"]
        for trial in 0..<4_096 {
            var source = ""
            for _ in 0..<random.roll(65) { source += pieces.randomElement(using: &random) ?? "" }
            let plain = String(source.unicodeScalars.filter { $0.value != 0xAD })
            var toSpeech = [0], toBook: [Int] = []
            for (offset, unit) in source.utf16.enumerated() {
                if unit != 0xAD { toBook.append(offset) }
                toSpeech.append(toBook.count)
            }
            toBook.append(source.utf16.count)

            let spoken = inputs(source).prepare()
            let map = spoken.offsetMap
            guard spoken.text.utf8.elementsEqual(plain.utf8),
                  toSpeech.indices.map(map.toModified) == toSpeech,
                  toBook.indices.map(map.toOriginal) == toBook else {
                XCTFail("""
                Trial \(trial), \(source.debugDescription) became \(spoken.text.debugDescription), expected \(plain.debugDescription).
                Book to speech \(toSpeech.indices.map(map.toModified)) vs \(toSpeech), speech to book \(toBook.indices.map(map.toOriginal)) vs \(toBook)
                """)
                return
            }
        }
    }

    /// A picture of one letter still belongs to its word. A sound on
    /// either side of the letter would interrupt that word in direct speech.
    func testNoPictureSoundDividesAJoinedWord() {
        for (before, word, after) in [("mar\u{AD}", "k", ""), ("", "m", "\u{AD}\u{AD}ark")] {
            let letter = PictureLine(characterOffset: before.utf16.count, length: 1, source: .author)
            let spoken = ChapterSpeechInputs(
                chapterIndex: 0, text: before + word + after, pictures: [letter], notesPictures: true,
                repeatedSymbolRule: .standard, punctuationPauseLevel: 0, substitutions: .none
            ).prepare()
            XCTAssertEqual(spoken.text, "mark")
        }
    }

    /// A description made entirely of discretionary breaks must not put
    /// a picture sound before the next paragraph or keep a silent chapter.
    func testEmptyPictureAfterJoiningGetsNoSound() {
        let description = "\u{AD} \u{AD}\u{AD}"
        let picture = PictureLine(characterOffset: 0, length: description.utf16.count, source: .author)
        for rest in ["", "\nNext."] {
            let speech = ChapterSpeechInputs(
                chapterIndex: 0, text: description + rest, pictures: [picture], notesPictures: true,
                repeatedSymbolRule: .standard, punctuationPauseLevel: 0, substitutions: .none
            ).prepare()
            XCTAssertEqual(speech.text, " " + rest)
            // The export uses the reader's test for speakable text.
            // Only a section with the next paragraph should survive.
            let section = SpeechExportSection(
                title: "", headingID: nil, pieces: [.init(chapterIndex: 0, text: speech.text)]
            )
            XCTAssertEqual(section.speakable?.texts, rest.isEmpty ? nil : [" " + rest])
            XCTAssertEqual(speech.offsetMap.toOriginal(1), description.utf16.count)
        }
    }

    /// Ordinary rules see joined words. A rule naming a mark still
    /// distinguishes the marked spelling, even after another rule ran.
    @MainActor
    func testPronunciationsKeepTheirOrderAndTheirOriginalPatterns() {
        let rules = [
            SubstitutionRule(pattern: "butter", replacement: "spread", wholeWord: true),
            SubstitutionRule(pattern: "re\u{AD}ad", replacement: "redd", wholeWord: true),
            SubstitutionRule(pattern: "s\u{AD}ow", replacement: "se\u{AD}w"),
            SubstitutionRule(pattern: "(b)[\u{AD}]+(ow)", replacement: "$1end", isRegex: true),
            SubstitutionRule(pattern: "sew", replacement: "stitch"),
            SubstitutionRule(pattern: "\u{AD}", replacement: "+")
        ]
        let service = TextSubstitutionService(rules: rules)
        let text = "bu\u{AD}tter butterfly read re\u{AD}ad s\u{AD}ow b\u{AD}\u{AD}ow a\u{AD}b end"
        let expected = "spread butterfly read redd stitch bend a+b end"
        let spoken = inputs(text, rules: service.substitutionPass).prepare()
        XCTAssertEqual(spoken.text, expected)
        XCTAssertEqual(spoken.offsetMap.toOriginal(expected.utf16.count - 3), text.utf16.count - 3)
        XCTAssertEqual(spoken.offsetMap.toModified(text.utf16.count - 3), expected.utf16.count - 3)
        XCTAssertEqual(service.transform(text).modifiedText, expected, "The editor's Test button")
        XCTAssertEqual(service.rules, rules)
    }

    /// The rule sees a mark after other stages moved it. A mark in a
    /// replacement stays silent, even when the chapter held none.
    @MainActor
    func testExplicitRulesFollowChangedOffsetsAndNeverReturnASoftHyphen() {
        let pass = TextSubstitutionService(rules: [
            SubstitutionRule(pattern: "re\u{AD}ad", replacement: "red\u{AD}d"),
            SubstitutionRule(pattern: "page", replacement: "pa\u{AD}per")
        ]).substitutionPass
        let input = "Wait. ==\u{AD}== re\u{AD}ad read page"
        let spoken = ChapterSpeechInputs(
            chapterIndex: 0, text: input, repeatedSymbolRule: .init(style: .leaveOut, threshold: 4, symbols: "="),
            punctuationPauseLevel: 1, substitutions: pass
        ).prepare()
        XCTAssertTrue(spoken.text.hasPrefix("Wait.. "))
        XCTAssertTrue(spoken.text.hasSuffix("redd read paper"), spoken.text)
        XCTAssertFalse(spoken.text.contains("="))
        XCTAssertEqual(spoken.offsetMap.toOriginal(spoken.text.utf16.count), input.utf16.count)
        XCTAssertEqual(inputs("page", rules: pass).prepare().text, "paper")
    }

    /// Twelve asterisks and their spoken count occupy the same number
    /// of units. Restoring a spelling for a rule must keep the new words.
    @MainActor
    func testAnExplicitRuleKeepsASymbolCountOfTheSameLength() {
        let symbols = String(repeating: "*", count: 12)
        let count = "12 asterisks"
        XCTAssertEqual(symbols.utf16.count, count.utf16.count)
        let service = TextSubstitutionService(rules: [SubstitutionRule(pattern: "re\u{AD}ad", replacement: "redd")])
        let speech = ChapterSpeechInputs(
            chapterIndex: 0, text: symbols + " re\u{AD}ad", repeatedSymbolRule: .standard,
            punctuationPauseLevel: 0, substitutions: service.substitutionPass
        ).prepare()
        XCTAssertEqual(speech.text, count + " redd")
    }

    /// A listener can give the mark itself a pronunciation. Starting at
    /// that mark must read it, and the neighbouring letter has its own place.
    @MainActor
    func testExplicitMarkKeepsItsPlaceEvenAtTheEdgeOfAChapter() {
        let service = TextSubstitutionService(rules: [SubstitutionRule(pattern: "\u{AD}", replacement: "+")])
        for text in ["\u{AD}", "\u{AD}b\u{AD}", "🧵\u{AD}\u{AD}\u{AD}b"] {
            let spoken = inputs(text, rules: service.substitutionPass).prepare()
            let preview = service.transform(text)
            let expected = text.replacingOccurrences(of: "\u{AD}", with: "+", options: .literal)
            XCTAssertEqual(spoken.text, expected)
            XCTAssertEqual(preview.modifiedText, expected)
            for map in [spoken.offsetMap, preview.offsetMap] {
                for offset in 0...text.utf16.count {
                    XCTAssertEqual(map.toModified(offset), offset, "\(expected) at \(offset)")
                    XCTAssertEqual(map.toOriginal(offset), offset, "\(expected) at \(offset)")
                }
            }
        }
        // The system's search takes a mark before an accent for one character with it, so the rule doesn't find that one. It is
        // silent then, as without a rule, and the accent stays with its letter.
        let accented = service.transform("\u{AD}e\u{AD}\u{301}")
        XCTAssertEqual(accented.modifiedText, "+é")
        XCTAssertEqual((0...4).map { accented.offsetMap.toModified($0) }, [0, 1, 2, 2, 3])
        XCTAssertEqual((0...3).map { accented.offsetMap.toOriginal($0) }, [0, 1, 3, 4])
    }

    /// A word report inside a long pronunciation still belongs to the
    /// mark. Starting inside a shortened spelling must not jump past it.
    @MainActor
    func testAChangedPronunciationStaysInsideItsMarkedSpelling() {
        let many = "a" + String(repeating: "\u{AD}", count: 15) + "b"
        let service = TextSubstitutionService(rules: [
            SubstitutionRule(pattern: "ab", replacement: "x", wholeWord: true),
            SubstitutionRule(pattern: "\u{AD}", replacement: "soft break")
        ])
        for (written, said) in [("\u{AD}", "soft break"), (many, "x")] {
            let text = written + " go"
            let speech = inputs(text, rules: service.substitutionPass).prepare()
            XCTAssertEqual(speech.text, said + " go")
            for map in [speech.offsetMap, service.transform(text).offsetMap] {
                for offset in 0..<written.utf16.count {
                    XCTAssertEqual(map.toModified(offset), 0)
                }
                for offset in 0..<said.utf16.count {
                    XCTAssertEqual(map.toOriginal(offset), 0)
                }
                XCTAssertEqual(map.toModified(written.utf16.count + 1), said.utf16.count + 1)
                XCTAssertEqual(map.toOriginal(said.utf16.count + 1), written.utf16.count + 1)
            }
        }
    }

    /// Changing only the discretionary breaks must leave the spoken
    /// letters in exactly the places they had with no rule at all.
    @MainActor
    func testRulesThatOnlyMoveBreaksPreserveEveryLetter() {
        for (written, replacement) in [
            ("ab", "ab\u{AD}"), ("a\u{AD}b", "ab"), ("\u{AD}ab", "a\u{AD}b"),
            ("a\u{AD}b\u{AD}", "\u{AD}\u{AD}ab\u{AD}"), ("🧵\u{AD}ab", "🧵ab\u{AD}")
        ] {
            let rule = SubstitutionRule(pattern: written, replacement: replacement, caseSensitive: true)
            let service = TextSubstitutionService(rules: [rule])
            let text = written + " go"
            let plain = inputs(text).prepare()
            let speech = inputs(text, rules: service.substitutionPass).prepare()
            XCTAssertEqual(speech.text, plain.text)
            for map in [speech.offsetMap, service.transform(text).offsetMap] {
                for offset in 0...text.utf16.count {
                    XCTAssertEqual(map.toModified(offset), plain.offsetMap.toModified(offset))
                }
                for offset in 0...plain.text.utf16.count {
                    XCTAssertEqual(map.toOriginal(offset), plain.offsetMap.toOriginal(offset))
                }
            }
        }
    }

    /// A marked pattern elsewhere in the chapter must not change how
    /// the reader resumes inside an ordinary pronunciation.
    @MainActor
    func testAnUnrelatedMarkDoesNotMoveAnotherRule() {
        let pass = TextSubstitutionService(rules: [
            SubstitutionRule(pattern: "Dr", replacement: "Doctor"),
            SubstitutionRule(pattern: "re\u{AD}ad", replacement: "redd")
        ]).substitutionPass
        let plain = inputs("Dr read", rules: pass).prepare()
        let marked = inputs("Dr re\u{AD}ad", rules: pass).prepare()
        XCTAssertEqual(marked.text, "Doctor redd")
        XCTAssertEqual(marked.offsetMap.toModified(1), plain.offsetMap.toModified(1))
        XCTAssertEqual(marked.offsetMap.toOriginal(1), plain.offsetMap.toOriginal(1))
    }

    /// Restoring an explicit spelling must account for the pauses that
    /// precede it, without skipping the rule at either end of the word.
    @MainActor
    func testMarksKeepTheirOwnPlacesAroundPausesAndSymbolRuns() {
        let source = "\u{AD}Wait. \u{AD}\u{AD}go\u{AD} ==== \u{AD}stop\u{AD}"
        let rules = TextSubstitutionService(rules: [SubstitutionRule(pattern: "\u{AD}", replacement: "+")])
        let speech = ChapterSpeechInputs(
            chapterIndex: 0, text: source, repeatedSymbolRule: .init(style: .leaveOut, threshold: 4, symbols: "="),
            punctuationPauseLevel: 1, substitutions: rules.substitutionPass
        ).prepare()
        let expected = "+Wait.. ++go+ .. +stop+"
        XCTAssertEqual(speech.text, expected)
        let original = source.utf16.enumerated().filter { $0.element == 0xAD }.map(\.offset)
        let spoken = expected.utf16.enumerated().filter { $0.element == 0x2B }.map(\.offset)
        XCTAssertEqual(original.map(speech.offsetMap.toModified), spoken)
        XCTAssertEqual(spoken.map(speech.offsetMap.toOriginal), original)
        XCTAssertEqual(speech.offsetMap.toModified(source.utf16.count), expected.utf16.count)
    }

    // MARK: - The reader

    /// The chapter is supplied in memory. No load of the fixture's nonexistent file can replace it.
    private static let heldLoads = DispatchQueue(label: "SoftHyphenEffectTests.heldLoads", attributes: .initiallyInactive)
    private let prefix = "Lo\u{AD}ok here. "
    private let word = "\u{AD}Time\u{AD}\u{AD}table\u{AD}"
    private var source: String { prefix + word + " due. End." }

    /// Both hosts use a stopped reader and supply word reports by hand.
    @MainActor
    private func makeReader() -> ReaderViewModel {
        let book = PhoneLibraryFixture.book("Time\u{AD}table")
        let settings = SettingsViewModel(initializeServices: false, userDefaults: makeSandboxedPreferences("soft-hyphens"))
        let reader = ReaderViewModel(
            book: book, libraryViewModel: PhoneLibraryFixture.model(books: [book]), settingsViewModel: settings,
            substitutionService: TextSubstitutionService(rules: []), autoplayRequests: ReaderAutoplayRequests(),
            notificationCenter: NotificationCenter(), nowPlaying: NowPlayingService(installsSystemIntegrations: false),
            loadQueue: Self.heldLoads
        )
        reader.silenceSpeechForTesting()
        reader.content = DocumentContent(title: book.title, author: book.author, chapters: [Chapter(text: source)])
        reader.isLoading = false
        return reader
    }

    /// Speak Info and the iPhone's paused moves quote the book without
    /// going through the chapter's speech preparation.
    @MainActor
    func testAnnouncementsJoinTheWordsTheyQuote() {
        let text = "The time\u{AD}\u{AD}table\u{AD}."
        let expected = "The timetable."
        XCTAssertEqual(PhoneReaderWording.sentence(in: text + " Later.", from: 0), expected)
        XCTAssertNil(PhoneReaderWording.sentence(in: "\u{AD}", from: 0))
        let capture = AnnouncementCapture()
        defer { capture.stop() }
        let reader = makeReader()
        defer { reader.close() }
        reader.announceToVoiceOver(text)
        XCTAssertEqual(reader.lastAnnouncement, expected)
        XCTAssertEqual(capture.messages.last, expected)
        let now = Date()
        let summary = LibraryInfoSpeaker.text(for: reader.infoSubject(.brief, now: now), detail: .brief, now: now)
        XCTAssertTrue(summary.hasPrefix("Timetable."), summary)
        XCTAssertEqual(reader.book.title, "Time\u{AD}table")
    }

    /// A pressed word, the sentence commands, Search in Book and a bookmark
    /// all ask for places in the displayed chapter, including its marks.
    @MainActor
    func testReaderMovesAndTheHighlightStayInTheBook() throws {
        let first = prefix.utf16.count, spoken = "Look here. ".utf16.count
        let middle = first + "\u{AD}Time\u{AD}\u{AD}".utf16.count
        let capture = AnnouncementCapture()
        defer { capture.stop() }
        let reader = makeReader()
        defer { reader.close() }

        reader.nextSentence()
        XCTAssertEqual(reader.currentCharacterOffset, first)
        let start = try XCTUnwrap(reader.speechStartFromCursor())
        XCTAssertEqual(start.speech.text, "Look here. Timetable due. End.")
        XCTAssertEqual(start.offset, spoken)
        let map = start.speech.offsetMap
        XCTAssertEqual(map.toOriginal(start.offset), first + 1)
        let wordPlace = start.speech.text.snappedWordStart(at: map.toModified(middle + 2))
        XCTAssertEqual(wordPlace, spoken)
        let highlight = FormattedTextFollowPolicy.ranges(in: source, at: map.toOriginal(wordPlace), cached: nil)
        XCTAssertEqual(highlight.word, first..<(first + word.utf16.count))
        XCTAssertEqual(highlight.sentence, first..<(prefix + word + " due. ").utf16.count)
        reader.nextSentence()
        XCTAssertEqual(reader.currentCharacterOffset, (prefix + word + " due. ").utf16.count)
        reader.previousSentence()
        XCTAssertEqual(reader.currentCharacterOffset, first)

        // Listen from Here uses the displayed word's start. Search lands
        // on its first actual letter. Both begin on the same spoken word.
        let pressed = source.snappedWordStart(at: middle + 2)
        XCTAssertEqual(pressed, first)
        reader.navigatePreservingReturnPosition(chapterIndex: 0, characterOffset: pressed)
        XCTAssertEqual(reader.speechStartFromCursor()?.offset, spoken)
        let match = try XCTUnwrap(BookTextSearch.ranges(in: source, query: "Timetable", useRegex: false).first)
        XCTAssertEqual(match, NSRange(location: first + 1, length: word.utf16.count - 2))
        reader.goToSearchResult(chapterIndex: 0, characterOffset: match.location, inTranscript: false)
        XCTAssertEqual(reader.currentCharacterOffset, first + 1)
        XCTAssertEqual(reader.speechStartFromCursor()?.offset, spoken)
        reader.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: middle)]
        reader.goToNextBookmark()
        XCTAssertEqual(reader.currentCharacterOffset, middle)
        XCTAssertEqual(reader.bookmarkAtCursor?.characterOffset, middle)
        XCTAssertEqual(reader.speechStartFromCursor()?.offset, spoken + 4)
        reader.returnToSavedPosition()
        XCTAssertEqual(reader.currentCharacterOffset, match.location)
        XCTAssertEqual(reader.content?.chapters.first?.text, source)
    }

    /// Time skips in both directions land inside the second half of
    /// "Timetable". The reader snaps to the whole word before mapping it.
    @MainActor
    func testTimeSkipsSnapToTheSameWordOnBothSidesOfTheMap() throws {
        let reader = makeReader()
        defer { reader.close() }
        let content = try XCTUnwrap(reader.content)
        let duration = content.estimatedReadingTime(wpm: reader.speechService.wordsPerMinute)
        let secondsPerUnit = duration / Double(source.utf16.count)
        let target = (prefix + "\u{AD}Time\u{AD}\u{AD}ta").utf16.count
        for start in [0, (prefix + word + " ").utf16.count] {
            reader.currentCharacterOffset = start
            reader.skipByTime(seconds: Double(target - start) * secondsPerUnit)
            XCTAssertEqual(reader.currentCharacterOffset, prefix.utf16.count)
            XCTAssertEqual(reader.libraryViewModel.bookByID(reader.book.id)?.readingPosition?.characterOffset, prefix.utf16.count)
            let play = try XCTUnwrap(reader.speechStartFromCursor())
            XCTAssertEqual(play.offset, "Look here. ".utf16.count)
            XCTAssertEqual(play.speech.offsetMap.toOriginal(play.offset), prefix.utf16.count + 1)
        }
    }

    /// The same report a voice would give for a word fragment, supplied
    /// without starting speech. Save and ask where the next utterance starts.
    @MainActor
    func testASavedWordReportReturnsToTheSameFragment() throws {
        let reader = makeReader()
        defer { reader.close() }
        let start = try XCTUnwrap(reader.speechStartFromCursor())
        reader.currentOffsetMap = start.speech.offsetMap
        let report = NSRange(location: "Look here. Time".utf16.count, length: 5)
        reader.speechService.onWordSpoken?(report, "table")
        let middle = (prefix + "\u{AD}Time\u{AD}\u{AD}").utf16.count
        XCTAssertEqual(reader.currentCharacterOffset, middle)
        reader.savePosition()
        XCTAssertEqual(reader.libraryViewModel.bookByID(reader.book.id)?.readingPosition?.characterOffset, middle)
        let resume = try XCTUnwrap(reader.speechStartFromCursor())
        XCTAssertEqual(resume.offset, report.location)
        let chunk = DirectSpeechChunk.starting(at: resume.offset, in: resume.speech.text, maximumLength: 100)
        XCTAssertEqual(chunk.words(of: resume.speech.text), "table due. End.")
    }

    /// Both export paths use the playback spelling. Cuts at headings
    /// must still use the book's offsets even when a rule changes length.
    @MainActor
    func testSpokenExportCutsTheJoinedTextAtTheOriginalHeading() throws {
        let lead = "The time\u{AD}table.\n\n", rest = "\u{AD}Change\u{AD}s\n\nTime\u{AD}table\u{AD} here."
        let heading = Heading(level: 1, text: "Changes", characterOffset: lead.utf16.count)
        let chapter = Chapter(text: lead + rest, headings: [heading])
        let content = DocumentContent(title: "Trains", author: "", chapters: [chapter])
        let rule = SubstitutionRule(pattern: "timetable", replacement: "schedule", wholeWord: true)
        let settings = SpeechPreparationSettings(
            repeatedSymbolRule: .standard, punctuationPauseLevel: 0,
            substitutions: TextSubstitutionService(rules: [rule]).substitutionPass
        )
        let sections = try SpeechExportText.allSections(
            of: content, range: .wholeBook, skippedHeadings: [], settings: settings, bookTitle: content.title
        )
        let selection = SpeechExportText.selectedSection(rest, bookTitle: content.title, settings: settings)
        XCTAssertEqual(sections.flatMap(\.texts), ["The schedule.\n\n", "Changes\n\nschedule here."])
        XCTAssertEqual(selection?.texts, sections.last?.texts)
        XCTAssertNil(SpeechExportText.selectedSection("\u{AD}\u{AD}", bookTitle: content.title, settings: settings))
    }

    // MARK: - Search in Book

    /// An EPUB keeps its soft hyphens, and Foundation's literal search and a regular expression both stop at one. The word
    /// is found all the same, as it is typed or with the mark, wherever one of the two has it; a regular expression finds
    /// what it says and no more.
    func testAWordIsFoundThroughItsSoftHyphenButNotByARegularExpression() throws {
        let withShy = "A word, hy\u{AD}phenation, is split."
        let plain = "A word, hyphenation, is split."
        XCTAssertEqual((withShy as NSString).range(of: "hyphenation", options: .caseInsensitive).location, NSNotFound)
        for query in ["hyphenation", "hy\u{AD}phenation"] {
            for (text, length) in [(withShy, 12), (plain, 11)] {
                XCTAssertEqual(
                    try BookTextSearch.ranges(in: text, query: query, useRegex: false), [NSRange(location: 8, length: length)],
                    "\(query.debugDescription) in \(text.debugDescription)"
                )
                XCTAssertEqual(
                    try BookTextSearch.ranges(in: text, query: query, useRegex: true).count, text.contains(query) ? 1 : 0,
                    "the expression \(query.debugDescription) in \(text.debugDescription)"
                )
            }
        }
    }

    // MARK: - Braille

    /// The braille of `texts` through the real liblouis (the Mac's helper, or the iPhone's library in the app), with
    /// a scratch folder as the working folder, checked empty afterwards.
    private func braille(_ texts: [String], table: String) throws -> [String] {
        let work = try makeSandboxDirectory("SoftHyphenBraille")
        let result = try BrailleTranslator.translate(texts, table: table, direction: .printToBraille, workingIn: work)
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? ["<unreadable>"], [])
        return result
    }

    /// In uncontracted and in contracted English braille, a word with a soft hyphen in it is written as the word
    /// without one, which is what print shows: "hyphenation", and no longer "hy-phenation" (B172).
    func testASoftHyphenInAWordIsNotWrittenInBraille() throws {
        // Each word with the place a publisher would put the soft hyphen (between syllables, where no contraction spans it).
        let halves = [("hy", "phenation"), ("extra", "ordinary"), ("pro", "duct")]
        let words = halves.map { $0.0 + $0.1 }
        for table in ["en-ueb-g1.ctb", "en-ueb-g2.ctb"] {
            let plain = try braille(words, table: table)
            let split = try braille(halves.map { $0.0 + "\u{AD}" + $0.1 }, table: table)
            XCTAssertEqual(plain.count, words.count, table)
            XCTAssertEqual(split.count, words.count, table)
            for (index, word) in words.enumerated() where plain.indices.contains(index) && split.indices.contains(index) {
                XCTAssertFalse(plain[index].contains(hyphenCell), "\(table) \(word): plain braille \(plain[index]) has a hyphen cell")
                XCTAssertEqual(split[index], plain[index], "\(table) \(word): braille with the soft hyphen, and without")
            }
        }
    }
}
