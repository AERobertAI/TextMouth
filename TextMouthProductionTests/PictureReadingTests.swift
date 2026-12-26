import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The Pictures read setting (`PictureReading`) and what speech makes of
/// it: whose words are spoken under each of its three values, that the
/// reading text never changes with it, and how the setting and the user's
/// description instructions are kept.
final class PictureReadingTests: XCTestCase {
    /// A chapter with the author's words for one picture, the computer's
    /// for another, and the user's own for a third, as the reader's walk
    /// gives them.
    private func chapter() throws -> Chapter {
        let digest = PictureFixtures.digest("3fa9c1d2e4b60718")
        let machineLine = "Image, described by the computer: A chart."
        let machine = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: machineLine))
        let edited = try XCTUnwrap(MarkdownPictureMarker(source: .edited, digest: digest, text: "Sales by quarter."))
        let markdown = [
            "The harbour ![a small boat](<boat.png>) at dawn.",
            "![" + MarkdownLiteral.escaped(machineLine) + "](<fig.png>)" + machine.markdown,
            "![Sales by quarter\\.](<fig2.png>)" + edited.markdown,
            "The end.",
        ].joined(separator: "\n\n")
        return try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
    }

    /// What speech says of `chapter` under `reading`, with nothing else
    /// changed: runs of a symbol read as written, no pauses, no rules.
    private func spoken(_ chapter: Chapter, under reading: PictureReading) -> ReaderViewModel.ChapterSpeech {
        ChapterSpeechInputs(
            chapterIndex: 0,
            text: chapter.text,
            chapterHeadings: [],
            bookSkippedHeadingIDs: [],
            pictures: chapter.pictures,
            pictureReading: reading,
            repeatedSymbolRule: RepeatedSymbolRule(
                style: .repeatEach,
                threshold: SettingsPolicy.repeatedSymbolThreshold.defaultValue,
                symbols: SettingsPolicy.repeatedSymbolSet.defaultValue
            ),
            punctuationPauseLevel: 0,
            substitutions: .none
        ).prepare()
    }

    // MARK: - The Three Values

    /// The setting has exactly three values, kept as these words, and the
    /// first is the one TextMouth starts with.
    func testTheSettingHasThreeValues() {
        XCTAssertEqual(PictureReading.allCases.map(\.rawValue), ["all", "authorOnly", "none"])
        XCTAssertEqual(SettingsPolicy.pictureReading.defaultValue, .all)
        XCTAssertEqual(SettingsPolicy.pictureReading.key, "pictureReading")
    }

    /// Whose words each value speaks: all of them; all but the computer's,
    /// the user's own counting as vouched for; and none. TextMouth's note that
    /// a picture has no description is no author's (FR62).
    func testWhoseWordsEachValueSpeaks() {
        let expected: [(PictureReading, author: Bool, machine: Bool, edited: Bool, undescribed: Bool)] = [
            (.all, true, true, true, true),
            (.authorOnly, true, false, true, false),
            (.none, false, false, false, false),
        ]
        for (reading, author, machine, edited, undescribed) in expected {
            XCTAssertEqual(reading.speaks(.author), author, reading.rawValue)
            XCTAssertEqual(reading.speaks(.machine), machine, reading.rawValue)
            XCTAssertEqual(reading.speaks(.edited), edited, reading.rawValue)
            XCTAssertEqual(reading.speaks(.undescribed), undescribed, reading.rawValue)
        }
    }

    /// Under "all" speech is the chapter's text, untouched; under the
    /// author's-only choice the computer's description is left out and the
    /// author's and the user's stay; under "none" every picture's words go.
    func testSpeechLeavesOutTheWordsTheSettingSilences() throws {
        let chapter = try chapter()
        XCTAssertEqual(chapter.pictures.map(\.source), [.author, .machine, .edited])

        let all = spoken(chapter, under: .all)
        let authorOnly = spoken(chapter, under: .authorOnly)
        let none = spoken(chapter, under: .none)

        XCTAssertEqual(all.text, chapter.text)
        XCTAssertFalse(all.offsetMap.hasChanges)
        XCTAssertEqual(authorOnly.text, "The harbour a small boat at dawn.\n\n\n\nSales by quarter.\n\nThe end.")
        XCTAssertEqual(none.text, "The harbour  at dawn.\n\n\n\n\n\nThe end.")
        XCTAssertFalse(authorOnly.text.contains("computer"))
    }

    /// The reading text is the same under every value, so no saved place
    /// moves, and offsets map between the text and what is spoken: a place
    /// after a silenced description is found after it in the speech too.
    func testThePlacesInTheTextDoNotMove() throws {
        let chapter = try chapter()
        let end = (chapter.text as NSString).range(of: "The end.").location
        XCTAssertNotEqual(end, NSNotFound)

        for reading in PictureReading.allCases {
            let speech = spoken(chapter, under: reading)
            let spokenEnd = (speech.text as NSString).range(of: "The end.").location

            XCTAssertEqual(speech.inputs.text, chapter.text, reading.rawValue)
            XCTAssertEqual(speech.offsetMap.toModified(end), spokenEnd, reading.rawValue)
            XCTAssertEqual(speech.offsetMap.toOriginal(spokenEnd), end, reading.rawValue)
        }
    }

    /// The words left out are the pictures' own ranges, in order; a picture
    /// of no length, or before the text, is never one.
    func testTheSilentRangesAreThePicturesOwn() {
        let pictures = [
            PictureLine(characterOffset: 40, length: 10, source: .machine, digest: "aa"),
            PictureLine(characterOffset: 5, length: 4, source: .author, digest: nil),
            PictureLine(characterOffset: 20, length: 0, source: .machine, digest: "bb"),
            PictureLine(characterOffset: -3, length: 2, source: .machine, digest: "cc"),
            PictureLine(characterOffset: 60, length: 6, source: .edited, digest: "dd"),
        ]

        XCTAssertEqual(PictureLineFilter.silentRanges(of: pictures, under: .all), [])
        XCTAssertEqual(PictureLineFilter.silentRanges(of: pictures, under: .authorOnly), [40..<50])
        XCTAssertEqual(PictureLineFilter.silentRanges(of: pictures, under: .none), [5..<9, 40..<50, 60..<66])
    }

    /// A picture inside a skipped section is removed once, with its
    /// section, and ranges past the text's end remove nothing.
    func testOverlappingAndOutOfRangeRemovalsAreSafe() {
        let text = "0123456789abcdefghij"

        let removed = SkippedSectionFilter.removing([2..<8, 4..<6, 7..<10, 18..<40, 50..<60], from: text)

        XCTAssertEqual(removed.text, "01abcdefgh")
        XCTAssertEqual(removed.offsetMap.toSource(2), 10)
        XCTAssertEqual(SkippedSectionFilter.removing([], from: text).text, text)
        XCTAssertEqual(SkippedSectionFilter.removing([], from: text).offsetMap, .identity)
    }

    /// Two sets of inputs that silence different pictures are not the same
    /// speech, so a change of the setting prepares the chapter again.
    func testADifferentSettingIsDifferentSpeech() throws {
        let chapter = try chapter()

        XCTAssertNotEqual(spoken(chapter, under: .all).inputs, spoken(chapter, under: .authorOnly).inputs)
        XCTAssertEqual(spoken(chapter, under: .none).inputs, spoken(chapter, under: .none).inputs)
    }

    /// A spoken export says of a picture what the reader would: its
    /// settings carry the Pictures setting, read from the same store.
    func testASpokenExportFollowsTheSetting() throws {
        let chapter = try chapter()
        let content = DocumentContent(title: "Book", author: "Author", chapters: [chapter])
        var settings = SpeechPreparationSettings(
            repeatedSymbolRule: RepeatedSymbolRule(
                style: .repeatEach,
                threshold: SettingsPolicy.repeatedSymbolThreshold.defaultValue,
                symbols: SettingsPolicy.repeatedSymbolSet.defaultValue
            ),
            punctuationPauseLevel: 0,
            substitutions: .none
        )
        XCTAssertEqual(settings.pictureReading, .all)

        settings.pictureReading = .authorOnly
        let inputs = settings.inputs(forChapterAt: 0, of: content, headings: [], skippedHeadingIDs: [])

        XCTAssertEqual(inputs.silentPictureRanges.count, 1)
        XCTAssertFalse(inputs.prepare().text.contains("computer"))
    }

    // MARK: - Kept in the Store

    /// The setting is kept under its key as its word, read back, and a
    /// missing or unknown word reads as the default.
    func testTheSettingIsKeptAsItsWord() {
        let store = makeSandboxedPreferences("picture-reading")
        XCTAssertEqual(PicturePreferences.reading.read(from: store), .all)

        PicturePreferences.reading.write(.authorOnly, to: store)

        XCTAssertEqual(store.string(forKey: "pictureReading"), "authorOnly")
        XCTAssertEqual(PicturePreferences.reading.read(from: store), .authorOnly)
        store.set("sometimes", forKey: "pictureReading")
        XCTAssertEqual(PicturePreferences.reading.read(from: store), .all)
        XCTAssertEqual(PicturePreferences.keys, ["pictureReading", "pictureDescriptionInstructions"])
    }

    /// The settings model shows and changes both, and keeps the
    /// instructions in their validated form.
    @MainActor
    func testTheSettingsModelKeepsBoth() {
        let store = makeSandboxedPreferences("picture-settings-model")
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: store)
        XCTAssertEqual(settings.pictureReading, .all)
        XCTAssertEqual(settings.pictureDescriptionInstructions, "")

        settings.pictureReading = .none
        settings.pictureDescriptionInstructions = "  Keep it\nshort.  "

        XCTAssertEqual(PicturePreferences.reading.read(from: store), .none)
        XCTAssertEqual(PicturePreferences.instructions.read(from: store), "Keep it short.")
        XCTAssertEqual(settings.pictureDescriptionInstructions, "Keep it short.")
        XCTAssertTrue(SettingsViewModel.servicePreferenceKeys.contains("pictureReading"))
        XCTAssertTrue(SettingsViewModel.servicePreferenceKeys.contains("pictureDescriptionInstructions"))
    }

    /// config.json takes a Pictures choice and instructions, leaves both
    /// alone when it names neither, and empties the instructions when it
    /// holds them empty.
    @MainActor
    func testConfigChangesBothAndAFileWithoutThemChangesNeither() throws {
        let store = makeSandboxedPreferences("picture-config")
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: store)
        /// The configuration `json` decodes to.
        func config(_ json: String) throws -> ConfigService.AppConfig {
            try JSONDecoder().decode(ConfigService.AppConfig.self, from: Data(json.utf8))
        }

        settings.applyConfigChanges(try config(#"{"pictureReading": "authorOnly", "pictureDescriptionInstructions": "Say it plainly."}"#))
        XCTAssertEqual(settings.pictureReading, .authorOnly)
        XCTAssertEqual(settings.pictureDescriptionInstructions, "Say it plainly.")

        for json in ["{}", #"{"pictureReading": "sometimes", "pictureDescriptionInstructions": 7}"#] {
            settings.applyConfigChanges(try config(json))
            XCTAssertEqual(settings.pictureReading, .authorOnly, json)
            XCTAssertEqual(settings.pictureDescriptionInstructions, "Say it plainly.", json)
        }

        settings.applyConfigChanges(try config(#"{"pictureDescriptionInstructions": ""}"#))
        XCTAssertEqual(settings.pictureDescriptionInstructions, "")
    }

    // MARK: - The Instructions' Rule

    /// The instructions are kept on one line, trimmed, and cut to the
    /// limit; control characters go, and the zero-width non-joiner Persian
    /// and Urdu spell words with stays.
    func testTheInstructionsAreKeptOnOneLineWithinTheLimit() {
        XCTAssertEqual(PictureInstructions.maximumLength, 500)
        XCTAssertEqual(PictureInstructions.validated("  Be brief.\n\tUse plain words. \u{0007}"), "Be brief. Use plain words.")
        XCTAssertEqual(PictureInstructions.validated(" \n "), "")
        XCTAssertEqual(PictureInstructions.validated("می\u{200C}خواهم"), "می\u{200C}خواهم")

        let long = String(repeating: "word ", count: 200)
        let kept = PictureInstructions.validated(long)
        XCTAssertLessThanOrEqual(kept.count, 500)
        XCTAssertTrue(kept.hasSuffix("word"), "cut text is trimmed again")
        XCTAssertEqual(PictureInstructions.validated(kept), kept, "a kept text is kept as it is")
    }

    /// The field takes no more than the limit, and says when the limit
    /// stopped a key or a paste, in the words of its count.
    func testTypingPastTheLimitIsCutAndSaid() {
        let limit = PictureInstructions.maximumLength
        let full = String(repeating: "a", count: limit)

        XCTAssertEqual(limit, 500)
        XCTAssertEqual(PictureInstructions.fitted("Say it plainly.").text, "Say it plainly.")
        XCTAssertFalse(PictureInstructions.fitted("Say it plainly.").wasCut)
        XCTAssertFalse(PictureInstructions.fitted(full).wasCut, "exactly the limit is no cut")
        let typed = PictureInstructions.fitted(full + "b")
        XCTAssertEqual(typed.text, full)
        XCTAssertTrue(typed.wasCut)
        let pasted = PictureInstructions.fitted(String(repeating: "é\u{301}", count: limit + 40))
        XCTAssertEqual(pasted.text.count, limit, "counted in characters, as the count shows them")
        XCTAssertTrue(pasted.wasCut)
        XCTAssertEqual(PictureWording.instructionsFull, "Characters: 500 of 500")
    }

    // MARK: - The Words

    /// The words of the settings and of a described picture, as VoiceOver
    /// says them.
    func testTheSettingsAndMarksSayTheseWords() {
        XCTAssertEqual(PictureWording.settingsTitle, "Pictures")
        XCTAssertEqual(PictureWording.readingLabel, "Pictures read")
        XCTAssertEqual(
            PictureReading.allCases.map(PictureWording.title(of:)),
            ["Descriptions, including the computer's", "Author's descriptions only", "Not at all"]
        )
        XCTAssertEqual(PictureWording.instructionsLabel, "Description instructions")
        XCTAssertEqual(PictureWording.instructionsCount(used: 120, limit: 500), "Characters: 120 of 500")
        XCTAssertEqual(PictureWording.resetInstructions, "Reset to Default")
        XCTAssertEqual(PictureWording.machineMark, "Image, described by the computer:")
        XCTAssertEqual(PictureWording.noDescription, "Image, no description.")
        XCTAssertEqual(PictureWording.describeCommand, "Describe Pictures…")
        XCTAssertEqual(PictureWording.described(count: 12), "Pictures described: 12.")
        for hint in [PictureWording.readingHint, PictureWording.instructionsHint, PictureWording.resetInstructionsHint] {
            XCTAssertFalse(hint.isEmpty)
        }
    }
}
