import XCTest
@testable import TextMouth
@testable import TextMouthParsers
@testable import TextMouthSearch

/// What a soft hyphen (U+00AD) left inside a word does to the things that read a book's words, measured on
/// November 9, 2026 (readers/kf8-followups). These tests pin the measurements that decided to leave soft hyphens out
/// of MOBI 6 books as well as KF8 books (`ParserUtilities.removingSoftHyphens`); if one fails, the platform
/// changed how it treats the character and the decision should be looked at again.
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
    private func speech(_ text: String, rules: SubstitutionPass = .none) -> ReaderViewModel.ChapterSpeech {
        ChapterSpeechInputs(
            chapterIndex: 0, text: text, repeatedSymbolRule: .init(style: .repeatEach, threshold: -1, symbols: ""),
            punctuationPauseLevel: 0, substitutions: rules
        ).prepare()
    }

    /// Speech sees a whole word even across several cuts. The stored chapter
    /// keeps its spelling, including literal entity names and other invisible characters.
    func testOnlySoftHyphensAreSilent() {
        let rest = " a-b &shy; &#173; a\u{200B}b\u{2060}c 👩‍🔧 क्‍ष क्‌ष"
        let source = "\u{AD}Buch\u{AD}\u{AD}laden\u{AD}" + rest
        let spoken = speech(source)
        XCTAssertTrue(spoken.text.utf8.elementsEqual(("Buchladen" + rest).utf8))
        XCTAssertTrue(spoken.inputs.text.utf8.elementsEqual(source.utf8))
        XCTAssertEqual(spoken.offsetMap.stages.count, 4)
        let plain = speech(String(repeating: "a\u{A0}b\u{12D}", count: 250_000))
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

            let spoken = speech(source)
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
        let spoken = speech(text, rules: service.substitutionPass)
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
        XCTAssertEqual(speech("page", rules: pass).text, "paper")
    }

    // MARK: - The reader

    /// The chapter is supplied in memory. No load of the fixture's nonexistent file can replace it.
    private static let heldLoads = DispatchQueue(label: "SoftHyphenEffectTests.heldLoads", attributes: .initiallyInactive)

    /// A reader shared by both test hosts, with silent speech and no system media controls.
    @MainActor
    private func makeReader(_ text: String) -> ReaderViewModel {
        let book = PhoneLibraryFixture.book("Time\u{AD}table")
        let settings = SettingsViewModel(initializeServices: false, userDefaults: makeSandboxedPreferences("soft-hyphens"))
        let reader = ReaderViewModel(
            book: book, libraryViewModel: PhoneLibraryFixture.model(books: [book]), settingsViewModel: settings,
            substitutionService: TextSubstitutionService(rules: []), autoplayRequests: ReaderAutoplayRequests(),
            notificationCenter: NotificationCenter(), nowPlaying: NowPlayingService(installsSystemIntegrations: false),
            loadQueue: Self.heldLoads
        )
        reader.silenceSpeechForTesting()
        reader.content = DocumentContent(title: book.title, author: book.author, chapters: [Chapter(text: text)])
        reader.isLoading = false
        return reader
    }

    /// Where Am I, Speak Info and the iPhone's paused moves quote the
    /// book without going through the chapter's speech preparation.
    @MainActor
    func testAnnouncementsJoinTheWordsTheyQuote() {
        let text = "The time\u{AD}\u{AD}table\u{AD}."
        let expected = "The timetable."
        XCTAssertEqual(ReaderViewModel.whereAmIQuote(of: text), expected)
        XCTAssertEqual(PhoneReaderWording.sentence(in: text + " Later.", from: 0), expected)
        XCTAssertNil(PhoneReaderWording.sentence(in: "\u{AD}", from: 0))
        let capture = AnnouncementCapture()
        defer { capture.stop() }
        let reader = makeReader(text)
        defer { reader.close() }
        var spoken: String?
        reader._whereAmIUtteranceRecorderForTesting = { spoken = $0.speechString }
        reader.speakWhereAmI(text)
        XCTAssertEqual(spoken, expected)
        reader.announceToVoiceOver(text)
        XCTAssertEqual(reader.lastAnnouncement, expected)
        XCTAssertEqual(capture.messages.last, expected)
        XCTAssertTrue(reader.speakInfo(.brief).hasPrefix("Timetable."))
        XCTAssertEqual(reader.book.title, "Time\u{AD}table")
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
