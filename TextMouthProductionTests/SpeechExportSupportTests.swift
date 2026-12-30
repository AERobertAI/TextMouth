import AVFoundation
import CryptoKit
import IOKit.pwr_mgt
import os
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// The parts a speech export (FMT43) stands on, each tested on its own: the
/// voice, speed, and pitch a book is read with; what is known of an
/// installed voice; the words of each refusal; the chapters kept between
/// runs of an export; the disk check; and the power assertion that keeps
/// the Mac awake.
///
/// Nothing here speaks, plays a sound, or uses a Personal Voice: voices are
/// only looked up by identifier and read for their names and traits, and the
/// one `SpeechService` made is never asked to speak. Preferences and
/// files are sandboxed, never the user's, and the one power assertion
/// taken is let go at once.
final class SpeechExportSupportTests: XCTestCase {

    // MARK: - The Voice Settings

    /// An identifier no voice has, on any Mac.
    private let missingVoice = "com.textmouth.tests.no-such-voice"

    /// A book, plain text unless `format` says otherwise, with the voice,
    /// speed, and pitch of its own given (none by default).
    private func book(
        voice: String? = nil,
        wordsPerMinute: Double? = nil,
        pitch: Double? = nil,
        format: BookFormat = .txt
    ) -> Book {
        Book(
            title: "Ferry Timetables",
            format: format,
            filePath: "/tmp/ferry-timetables.txt",
            md5Hash: "ferry-timetables",
            localVoiceID: voice,
            localWPM: wordsPerMinute,
            localPitch: pitch
        )
    }

    /// Sandboxed preferences holding the global voice, speed, and pitch
    /// given; a nil leaves its preference unset.
    private func preferences(
        voice: String? = "global.voice",
        wordsPerMinute: Double? = 300,
        pitch: Double? = 1.25
    ) -> UserDefaults {
        let defaults = makeSandboxedPreferences("speech-export-voice")
        if let voice {
            defaults.set(voice, forKey: "selectedVoiceID")
        }
        if let wordsPerMinute {
            defaults.set(wordsPerMinute, forKey: SettingsPolicy.wordsPerMinute.key)
        }
        if let pitch {
            defaults.set(pitch, forKey: SettingsPolicy.pitchMultiplier.key)
        }
        return defaults
    }

    /// The settings `book` is read with under `defaults`, every voice
    /// installed unless `isInstalled` says otherwise, and "fallback.voice"
    /// the fallback unless `fallback` says otherwise.
    private func settings(
        of book: Book,
        _ defaults: UserDefaults,
        isInstalled: (String) -> Bool = { _ in true },
        fallback: () -> String? = { "fallback.voice" }
    ) -> SpeechExportVoiceSettings {
        SpeechExportVoiceSettings.of(book, global: .global(in: defaults), isInstalled: isInstalled, fallback: fallback)
    }

    /// The global voice is kept under the key `SpeechService` and the
    /// Settings model read and write.
    func testTheGlobalVoiceKeyIsTheOneSettingsKeeps() {
        XCTAssertEqual(SpeechExportVoiceSettings.globalVoiceKey, "selectedVoiceID")
    }

    /// A book's own voice, speed, and pitch win over the global ones.
    func testABooksOwnVoiceSpeedAndPitchWin() {
        let read = settings(of: book(voice: "book.voice", wordsPerMinute: 250, pitch: 0.75), preferences())

        XCTAssertEqual(read, SpeechExportVoiceSettings(voiceIdentifier: "book.voice", wordsPerMinute: 250, pitch: 0.75))
    }

    /// A book without settings of its own is read with the global ones.
    func testABookWithoutItsOwnSettingsIsReadWithTheGlobalOnes() {
        let read = settings(of: book(), preferences())

        XCTAssertEqual(read, SpeechExportVoiceSettings(voiceIdentifier: "global.voice", wordsPerMinute: 300, pitch: 1.25))
    }

    /// What the book leaves unset comes from the places around it before the
    /// global settings (FR23), each value from the nearest that has it, and a
    /// place's voice that is not installed gives way to the next. An
    /// audiobook's places speak of its recording, never of a voice's speed.
    func testThePlacesAroundTheBookComeBeforeTheGlobalSettings() {
        let layers = [
            PlaybackLayer(place: .folder(UUID()), name: "Timetables", choices: PlaybackChoices(voiceID: "near.voice", speed: 210)),
            PlaybackLayer(place: .folder(UUID()), name: "Ferries", choices: PlaybackChoices(voiceID: "far.voice", speed: 260, pitch: 0.9)),
        ]
        func read(_ book: Book, isInstalled: (String) -> Bool = { _ in true }) -> SpeechExportVoiceSettings {
            SpeechExportVoiceSettings.of(
                book, around: layers, global: .global(in: preferences()), isInstalled: isInstalled, fallback: { "fallback.voice" }
            )
        }
        XCTAssertEqual(read(book()), SpeechExportVoiceSettings(voiceIdentifier: "near.voice", wordsPerMinute: 210, pitch: 0.9))
        XCTAssertEqual(read(book(), isInstalled: { $0 != "near.voice" }).voiceIdentifier, "far.voice")
        XCTAssertEqual(
            read(book(voice: "book.voice", pitch: 1.5)),
            SpeechExportVoiceSettings(voiceIdentifier: "book.voice", wordsPerMinute: 210, pitch: 1.5)
        )
        XCTAssertEqual(read(book(format: .audio)).wordsPerMinute, 300)
        XCTAssertEqual(read(book(format: .audio)).pitch, 1.25)
    }

    /// A book's voice that is not installed gives way to the global voice,
    /// a global voice not installed gives way to the fallback, and with no
    /// fallback either there is no voice.
    func testAVoiceNotInstalledGivesWayToTheNext() {
        let defaults = preferences()
        let ownVoice = book(voice: "book.voice")

        XCTAssertEqual(
            settings(of: ownVoice, defaults, isInstalled: { $0 == "global.voice" }).voiceIdentifier,
            "global.voice"
        )
        XCTAssertEqual(settings(of: ownVoice, defaults, isInstalled: { _ in false }).voiceIdentifier, "fallback.voice")
        XCTAssertNil(settings(of: ownVoice, defaults, isInstalled: { _ in false }, fallback: { nil }).voiceIdentifier)
        // The book's voice still wins when only it is installed.
        XCTAssertEqual(
            settings(of: ownVoice, defaults, isInstalled: { $0 == "book.voice" }).voiceIdentifier,
            "book.voice"
        )
        // With no global voice stored, a book's voice not installed gives
        // way to the fallback at once.
        XCTAssertEqual(
            settings(of: ownVoice, preferences(voice: nil), isInstalled: { _ in false }).voiceIdentifier,
            "fallback.voice"
        )
    }

    /// The fallback is asked for only when neither the book's voice nor the
    /// global one is installed.
    func testTheFallbackIsAskedForOnlyWhenNeeded() {
        var askedForFallback = 0
        let fallback: () -> String? = {
            askedForFallback += 1
            return "fallback.voice"
        }

        _ = settings(of: book(voice: "book.voice"), preferences(), fallback: fallback)
        XCTAssertEqual(askedForFallback, 0)

        _ = settings(of: book(voice: "book.voice"), preferences(), isInstalled: { _ in false }, fallback: fallback)
        XCTAssertEqual(askedForFallback, 1)
    }

    /// A book's speed and pitch are held to the ones Settings offers: 900
    /// words a minute to 650 and a pitch of 3 to 2, and at the other end 10
    /// words a minute to 50 and a pitch of 0.1 to 0.5.
    func testABooksSpeedAndPitchAreHeldToTheirRanges() {
        let fast = settings(of: book(wordsPerMinute: 900, pitch: 3), preferences())
        XCTAssertEqual(fast.wordsPerMinute, 650)
        XCTAssertEqual(fast.pitch, 2)

        let slow = settings(of: book(wordsPerMinute: 10, pitch: 0.1), preferences())
        XCTAssertEqual(slow.wordsPerMinute, 50)
        XCTAssertEqual(slow.pitch, 0.5)
    }

    /// A book's speed or pitch that is not a finite number gives way to the
    /// global one.
    func testABooksSpeedOrPitchThatIsNotANumberGivesWayToTheGlobalOne() {
        let read = settings(of: book(wordsPerMinute: .nan, pitch: .infinity), preferences())

        XCTAssertEqual(read.wordsPerMinute, 300)
        XCTAssertEqual(read.pitch, 1.25)
    }

    /// An audiobook's own speed is a playback rate, never words per minute,
    /// so the global speed is used, as a reader uses it; and its own pitch
    /// is its audio's (FR81), never a voice's, so the global pitch is used
    /// likewise.
    func testAnAudiobooksOwnRateIsNotReadAsWordsPerMinute() {
        let read = settings(of: book(wordsPerMinute: 1.5, pitch: 0.75, format: .audio), preferences())

        XCTAssertEqual(read.wordsPerMinute, 300)
        XCTAssertEqual(read.pitch, 1.25)
    }

    /// Unset preferences give the policy's defaults, 200 words a minute and
    /// a pitch of 1, and so do the stored zeros that mean "not chosen yet";
    /// a global speed and pitch out of range are held as Settings holds them.
    func testThePreferencesAreReadAsTheSettingsPolicyReadsThem() {
        let unset = settings(of: book(), preferences(voice: nil, wordsPerMinute: nil, pitch: nil))
        XCTAssertEqual(unset, SpeechExportVoiceSettings(voiceIdentifier: "fallback.voice", wordsPerMinute: 200, pitch: 1))
        XCTAssertEqual(unset.wordsPerMinute, SettingsPolicy.wordsPerMinute.defaultValue)
        XCTAssertEqual(unset.pitch, SettingsPolicy.pitchMultiplier.defaultValue)

        let notChosenYet = settings(of: book(), preferences(wordsPerMinute: 0, pitch: 0))
        XCTAssertEqual(notChosenYet.wordsPerMinute, 200)
        XCTAssertEqual(notChosenYet.pitch, 1)

        let outOfRange = settings(of: book(), preferences(wordsPerMinute: 1_000, pitch: 5))
        XCTAssertEqual(outOfRange.wordsPerMinute, 650)
        XCTAssertEqual(outOfRange.pitch, 2)
    }

    /// For a book without settings of its own, the voice, speed, and pitch
    /// are the ones a `SpeechService` reads from the same preferences, the
    /// system's own voices deciding what is installed: with an installed
    /// global voice and a speed and pitch out of range, and with a voice no
    /// Mac has and nothing else stored. Making a `SpeechService` speaks
    /// nothing.
    func testABookWithoutItsOwnSettingsIsReadAsSpeechServiceReadsThem() {
        let installedVoice = VoiceCatalog.installedVoices()
            .first { !$0.voiceTraits.contains(.isPersonalVoice) }?.identifier
        let stores = [
            preferences(voice: installedVoice ?? missingVoice, wordsPerMinute: 900, pitch: 1.5),
            preferences(voice: missingVoice, wordsPerMinute: nil, pitch: nil)
        ]
        for defaults in stores {
            let speech = SpeechService(userDefaults: defaults)

            let read = SpeechExportVoiceSettings.of(book(), global: .global(in: defaults))

            XCTAssertEqual(read.voiceIdentifier, speech.currentVoice?.identifier)
            XCTAssertEqual(read.wordsPerMinute, speech.wordsPerMinute)
            XCTAssertEqual(read.pitch, speech.pitchMultiplier)
        }
    }

    // MARK: - The Voice Info

    /// An identifier no installed voice has gives no voice.
    func testAnIdentifierNoVoiceHasGivesNoVoice() {
        XCTAssertNil(SpeechExportVoiceInfo.installed(missingVoice))
        XCTAssertFalse(SpeechExportVoiceInfo.isInstalled(missingVoice))
        XCTAssertFalse(SpeechExportVoiceInfo.isInstalled(""))
    }

    /// An installed voice that is not a Personal Voice gives its identifier,
    /// name, and language, and says it is not a Personal Voice. It is only
    /// read, never heard.
    func testAnInstalledVoiceGivesItsName() throws {
        guard let voice = VoiceCatalog.installedVoices().first(where: { !$0.voiceTraits.contains(.isPersonalVoice) }) else {
            throw XCTSkip("No voice but a Personal Voice is installed on this Mac.")
        }

        XCTAssertEqual(
            SpeechExportVoiceInfo.installed(voice.identifier),
            SpeechExportVoiceInfo(identifier: voice.identifier, name: voice.name, isPersonalVoice: false, language: voice.language)
        )
        XCTAssertTrue(SpeechExportVoiceInfo.isInstalled(voice.identifier))
    }

    /// The fallback is the system's voice for US English, the one
    /// `SpeechService` falls back to.
    func testTheFallbackIsTheSystemsVoiceForUSEnglish() {
        XCTAssertEqual(SpeechExportVoiceInfo.fallbackIdentifier(), AVSpeechSynthesisVoice(language: "en-US")?.identifier)
    }

    // MARK: - The Errors

    /// Every refusal's words, exactly as the Export dialog shows them and
    /// VoiceOver speaks them.
    func testEveryErrorsWords() {
        XCTAssertEqual(
            SpeechExportError.personalVoice(name: "Ottilie").errorDescription,
            "“Ottilie” is a Personal Voice, which macOS can't record to a file. Choose another voice with the "
                + "Book Settings button in the reader, then export again."
        )
        XCTAssertEqual(
            SpeechExportError.noVoice.errorDescription,
            "No voice is installed. Add one in System Settings, Accessibility, Spoken Content, then export "
                + "again."
        )
        XCTAssertEqual(
            SpeechExportError.busy.errorDescription,
            "TextMouth exports one spoken audio file at a time. Export this once the current one has finished."
        )
        XCTAssertEqual(
            SpeechExportError.nothingToSpeak.errorDescription,
            "The part of the book chosen has no words to speak."
        )
        XCTAssertEqual(
            SpeechExportError.headingsChanged.errorDescription,
            "The book's headings changed after the dialog opened. Reopen it and choose the range again."
        )
    }

    /// On the iPhone each refusal names the iPhone's own settings and engine, never macOS or the Mac, and the rest are
    /// the Mac's words, which name neither. A test on the Mac reaches both through the `onPhone` parameter.
    func testTheIPhonesRefusalsNameNoMacSetting() {
        XCTAssertEqual(
            SpeechExportError.personalVoice(name: "Ottilie").description(onPhone: true),
            "“Ottilie” is a Personal Voice, which the iPhone can't record to a file. Choose another voice with the "
                + "Book Settings button in the reader, then export again."
        )
        XCTAssertEqual(
            SpeechExportError.noVoice.description(onPhone: true),
            "No voice is installed. Add one in Settings, Accessibility, Spoken Content, then export again."
        )
        XCTAssertEqual(
            SpeechRenderFailure.refused("Ch. 2").description(onPhone: true),
            "The iPhone's speech engine refused to speak part of “Ch. 2”, even with its brackets made silent."
        )
        // The Mac's words are as they were.
        XCTAssertEqual(SpeechExportError.noVoice.description(onPhone: false), SpeechExportError.noVoice.errorDescription)
        XCTAssertTrue(SpeechRenderFailure.refused("Ch. 2").description(onPhone: false).hasPrefix("The Mac's speech engine"))
        // No refusal of the iPhone names the Mac or macOS.
        let errors: [SpeechExportError] = [
            .personalVoice(name: "Ottilie"), .noVoice, .notEnoughSpace(needed: 2_000_000_000), .busy, .nothingToSpeak, .headingsChanged
        ]
        for error in errors {
            let words = error.description(onPhone: true)
            XCTAssertFalse(words.contains("macOS") || words.contains("Mac") || words.contains("System Settings"), words)
        }
    }

    /// The voice line and the licence line on the iPhone say the iPhone's voices, and its refusal in the iPhone's words.
    func testTheVoiceAndLicenceLinesOnTheIPhone() {
        XCTAssertEqual(
            SpeechExportWording.licence(onPhone: true),
            "Speech from the iPhone's voices is for personal, non-commercial use, under Apple's licence."
        )
        XCTAssertEqual(
            SpeechExportWording.licence(onPhone: false),
            "Speech from the Mac's voices is for personal, non-commercial use, under Apple's licence."
        )
        XCTAssertEqual(SpeechExportWording.voiceLine(nil, onPhone: true), SpeechExportError.noVoice.description(onPhone: true))
        XCTAssertEqual(SpeechExportWording.voiceLine(nil, onPhone: false), SpeechExportError.noVoice.description(onPhone: false))
    }

    /// The words for too little room give the room needed and the room
    /// TextMouth keeps free (1 GB), each as the Finder gives a size.
    func testTheWordsForTooLittleRoomGiveBothSizes() {
        XCTAssertEqual(ArchiveLimits.standard.freeSpaceReserve, 1_000_000_000)
        let needed = ByteCountFormatter.string(fromByteCount: 2_500_000_000, countStyle: .file)
        let reserve = ByteCountFormatter.string(fromByteCount: 1_000_000_000, countStyle: .file)

        XCTAssertEqual(
            SpeechExportError.notEnoughSpace(needed: 2_500_000_000).errorDescription,
            "The disk lacks room: this needs about \(needed), and TextMouth keeps \(reserve) free. Free some "
                + "space, then export again."
        )
    }

    /// An error's localized description is its words, which is what an
    /// alert made from the error shows.
    func testAnErrorsLocalizedDescriptionIsItsWords() {
        let error: Error = SpeechExportError.nothingToSpeak

        XCTAssertEqual(error.localizedDescription, "The part of the book chosen has no words to speak.")
    }

    // MARK: - The Kept Chapters

    /// A store under the key `key`, whose root is a folder not yet made in
    /// a new sandbox folder.
    private func makeStore(key: String = "export-key") throws -> SpeechExportStore {
        let sandbox = try makeSandboxDirectory("speech-export-store")
        return SpeechExportStore(root: sandbox.appendingPathComponent("Speech Export", isDirectory: true), key: key)
    }

    /// Writes a whole chapter at `url`: a tenth of a second of 16-bit mono
    /// silence in a CAF file.
    private func writeChapter(at url: URL) throws {
        try AudioTestFixtures.writeSilence(to: url, duration: 0.1)
    }

    /// The names of the items in `folder`, hidden ones too, sorted.
    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// Whether anything is at `url`.
    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// The key as the brief describes it, made here byte by byte apart
    /// from the store's own code: SHA-256 over the version, the book ID, the
    /// voice, the speed, the pitch, and the sections, each string as its
    /// UTF-8 length and then its bytes, each length and count in 8 bytes,
    /// least significant first; the first 16 bytes, in lowercase hex.
    private func keyMadeByHand(
        bookID: UUID,
        voice: String?,
        wordsPerMinute: Double,
        pitch: Double,
        sections: [[String]]
    ) -> String {
        var bytes: [UInt8] = []
        func number(_ value: Int) {
            bytes += (0..<8).map { UInt8(truncatingIfNeeded: UInt64(value) >> (8 * UInt64($0))) }
        }
        func string(_ text: String) {
            number(text.utf8.count)
            bytes += Array(text.utf8)
        }
        string("TextMouth speech export 1")
        string(bookID.uuidString)
        string(voice ?? "")
        string(String(wordsPerMinute))
        string(String(pitch))
        number(sections.count)
        for section in sections {
            number(section.count)
            section.forEach(string)
        }
        return SHA256.hash(data: bytes).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The key is 32 lowercase hexadecimal digits: the first 16 bytes of the
    /// digest the brief describes, the same for the same inputs.
    func testTheKeyIsTheDigestOfItsInputs() {
        let bookID = UUID()
        let sections = [["Departures", "The ferry leaves at six."], ["Crossing", "Gulls.", "Rain on the deck."]]

        let key = SpeechExportStore.key(
            bookID: bookID, voiceIdentifier: "voice.a", wordsPerMinute: 215, pitch: 1.1, sections: sections
        )

        XCTAssertEqual(key.count, 32)
        XCTAssertTrue(key.allSatisfy { "0123456789abcdef".contains($0) }, key)
        XCTAssertEqual(
            key,
            SpeechExportStore.key(bookID: bookID, voiceIdentifier: "voice.a", wordsPerMinute: 215, pitch: 1.1, sections: sections)
        )
        XCTAssertEqual(
            key,
            keyMadeByHand(bookID: bookID, voice: "voice.a", wordsPerMinute: 215, pitch: 1.1, sections: sections)
        )
        XCTAssertEqual(
            SpeechExportStore.key(bookID: bookID, voiceIdentifier: nil, wordsPerMinute: 200, pitch: 1, sections: []),
            keyMadeByHand(bookID: bookID, voice: nil, wordsPerMinute: 200, pitch: 1, sections: [])
        )
    }

    /// Changing any one input changes the key, so chapters are only used
    /// again for the same book, voice, speed, pitch, and words; and inputs
    /// never run together: ["a", "bc"] is not ["ab", "c"], and a section
    /// split in two is not the section whole.
    func testTheKeyChangesWithEachInput() {
        let bookID = UUID()
        let sections = [["Departures", "a", "bc"]]
        let key = { (bookID: UUID, voice: String?, wordsPerMinute: Double, pitch: Double, sections: [[String]]) in
            SpeechExportStore.key(
                bookID: bookID, voiceIdentifier: voice, wordsPerMinute: wordsPerMinute, pitch: pitch, sections: sections
            )
        }
        let original = key(bookID, "voice.a", 200, 1, sections)

        let changed = [
            "another book": key(UUID(), "voice.a", 200, 1, sections),
            "another voice": key(bookID, "voice.b", 200, 1, sections),
            "no voice": key(bookID, nil, 200, 1, sections),
            "another speed": key(bookID, "voice.a", 201, 1, sections),
            "another pitch": key(bookID, "voice.a", 200, 1.05, sections),
            "another title": key(bookID, "voice.a", 200, 1, [["Arrivals", "a", "bc"]]),
            "another text": key(bookID, "voice.a", 200, 1, [["Departures", "a", "bd"]]),
            "a text more": key(bookID, "voice.a", 200, 1, [["Departures", "a", "bc", ""]]),
            "the texts run together": key(bookID, "voice.a", 200, 1, [["Departures", "ab", "c"]]),
            "the section split in two": key(bookID, "voice.a", 200, 1, [["Departures", "a"], ["bc"]]),
            "no sections": key(bookID, "voice.a", 200, 1, []),
            "an empty section": key(bookID, "voice.a", 200, 1, [[]])
        ]

        for (change, changedKey) in changed {
            XCTAssertNotEqual(changedKey, original, change)
        }
        XCTAssertEqual(Set(changed.values).count, changed.count, "Two different changes made one key")
        XCTAssertNotEqual(key(bookID, nil, 200, 1, [["a", "bc"]]), key(bookID, nil, 200, 1, [["ab", "c"]]))
    }

    /// The chapter files' names: four digits at least, counted from 1, the
    /// part file keeping the `caf` extension, all in the key's folder.
    func testTheChapterFilesNames() {
        let root = URL(fileURLWithPath: "/Volumes/Spoken/Speech Export", isDirectory: true)
        let store = SpeechExportStore(root: root, key: "0123abcd")

        XCTAssertEqual(store.folder.path, "/Volumes/Spoken/Speech Export/0123abcd")
        XCTAssertEqual(store.chapterName(0), "0001.caf")
        XCTAssertEqual(store.chapterName(41), "0042.caf")
        XCTAssertEqual(store.chapterName(9_999), "10000.caf")
        XCTAssertEqual(store.chapterURL(0).path, "/Volumes/Spoken/Speech Export/0123abcd/0001.caf")
        XCTAssertEqual(store.partURL(0).path, "/Volumes/Spoken/Speech Export/0123abcd/0001.partial.caf")
        XCTAssertEqual(store.partURL(0).pathExtension, "caf")
        XCTAssertEqual(store.partURL(41).lastPathComponent, "0042.partial.caf")
    }

    /// The app keeps exports' chapters in "Speech Export" in this Mac's
    /// Caches folder, which is in the sandbox under hosted tests.
    func testTheLiveRootIsInThisMacsCachesFolder() {
        XCTAssertEqual(
            SpeechExportStore.liveRoot,
            MachineLocalPaths.caches.appendingPathComponent("Speech Export", isDirectory: true)
        )
        XCTAssertTrue(SpeechExportStore.liveRoot.path.hasPrefix(HostedTestSandbox.home.path))
    }

    /// A store opened for the first time makes its root and its folder,
    /// and keeps no chapters.
    func testAStoreOpenedForTheFirstTimeKeepsNoChapters() throws {
        let store = try makeStore()
        XCTAssertFalse(exists(store.root))

        XCTAssertEqual(try store.open(), 0)

        var isFolder: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.folder.path, isDirectory: &isFolder))
        XCTAssertTrue(isFolder.boolValue)
        XCTAssertEqual(try names(in: store.root), [store.key])
    }

    /// A link in place of the store or this export's folder must never
    /// send cleanup into somebody else's folder, even after a space check.
    func testOpeningRefusesLinkedFoldersBeforeItClearsAnything() throws {
        let files = FileManager.default
        for replaceRoot in [true, false] {
            let store = try makeStore()
            let outside = try makeSandboxDirectory("Unrelated files")
            let earlier = SpeechExportStore(root: store.root, key: "earlier")
            if !replaceRoot { try writeChapter(at: earlier.chapterURL(0)) }
            let other = outside.appendingPathComponent("0001.partial.caf")
            let bytes = Data("Another recording".utf8)
            try bytes.write(to: other)
            try files.createSymbolicLink(at: replaceRoot ? store.root : store.folder, withDestinationURL: outside)

            XCTAssertThrowsError(try store.open())
            XCTAssertEqual(try names(in: outside), [other.lastPathComponent])
            XCTAssertEqual(try Data(contentsOf: other), bytes)
            if !replaceRoot { XCTAssertTrue(exists(earlier.chapterURL(0))) }
        }
    }

    /// The check can take time. Even a folder replaced while it runs
    /// must leave both the earlier export and the replacement untouched.
    func testALinkArrivingDuringTheSpaceCheckCannotRedirectCleanup() throws {
        let store = try makeStore()
        let earlier = SpeechExportStore(root: store.root, key: "earlier")
        try writeChapter(at: earlier.chapterURL(0))
        let outside = try makeSandboxDirectory("Other recording")
        let other = outside.appendingPathComponent("0001.partial.caf")
        try Data("Other".utf8).write(to: other)
        XCTAssertThrowsError(try store.open { _ in
            try FileManager.default.createSymbolicLink(at: store.folder, withDestinationURL: outside)
        }) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteFileExists)
        }
        XCTAssertTrue(exists(earlier.chapterURL(0)))
        XCTAssertTrue(exists(other))
    }

    /// A new directory may take the cache's name while the job asks for
    /// space. It is a directory too, but its contents are not ours.
    func testAReplacementCacheDuringTheSpaceCheckIsLeftAlone() throws {
        let store = try makeStore()
        try writeChapter(at: store.chapterURL(0))
        let moved = store.root.deletingLastPathComponent().appendingPathComponent("Earlier")
        let other = store.root.appendingPathComponent("Other")
        let bytes = Data("Another save".utf8)
        XCTAssertThrowsError(try store.open { _ in
            try FileManager.default.moveItem(at: store.root, to: moved)
            try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: false)
            try bytes.write(to: other)
        })
        XCTAssertEqual(try Data(contentsOf: other), bytes)
        XCTAssertEqual(try names(in: store.root), ["Other"])
        XCTAssertEqual(try names(in: moved), [store.key])
    }

    /// The root and chapter directory can both stay put while the files
    /// inside change. Neither use a substitute nor clean up another save.
    func testFilesArrivingDuringTheSpaceCheckAreLeftAlone() throws {
        for target in ["new", "replaced", "partial", "measured"] {
            let store = try makeStore()
            try writeChapter(at: store.chapterURL(0))
            let url: URL
            switch target {
            case "partial": url = store.partURL(1)
            case "measured": url = store.chapterURL(0)
            default: url = store.root.appendingPathComponent("Notes.txt")
            }
            if target == "replaced" { try Data("Earlier".utf8).write(to: url) }
            let bytes = Data("Another save".utf8)
            XCTAssertThrowsError(try store.open { _ in
                try bytes.write(to: url, options: .atomic)
            }, target)
            XCTAssertEqual(try Data(contentsOf: url), bytes, target)
        }
    }

    /// A readable link is not a finished chapter. Treat it like a missing
    /// one, without touching the recording at the other end of the link.
    func testALinkCannotSupplyKeptSpeech() throws {
        let store = try makeStore()
        let outside = store.root.deletingLastPathComponent().appendingPathComponent("Other.caf")
        try writeChapter(at: outside)
        XCTAssertEqual(try store.open(), 0)
        store.write(Self.makeNote())
        try FileManager.default.createSymbolicLink(at: store.chapterURL(0), withDestinationURL: outside)
        XCTAssertNil(SpeechExportStore.kept(in: store.root))
        XCTAssertEqual(try store.open(), 0)
        XCTAssertTrue(exists(outside))
        XCTAssertFalse(exists(store.chapterURL(0)))
    }

    /// Stop while the disk is checked leaves the earlier export untouched.
    func testStopDuringTheSpaceCheckKeepsTheOtherExport() throws {
        let store = try makeStore()
        let other = SpeechExportStore(root: store.root, key: "earlier")
        try writeChapter(at: other.chapterURL(0))
        let cancellation = BookExportCancellation()
        XCTAssertThrowsError(try store.open(cancellation: cancellation) { _ in cancellation.cancel() }) { error in
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(try names(in: store.root), [other.key])
        XCTAssertTrue(exists(other.chapterURL(0)))
    }

    /// Opening removes every other export's folder and anything else in the
    /// root, hidden files too, and every part file, even a readable one;
    /// the whole chapters are counted and kept.
    func testOpeningRemovesOtherExportsAndPartFiles() throws {
        let store = try makeStore()
        let other = SpeechExportStore(root: store.root, key: "another-export")
        try writeChapter(at: other.chapterURL(0))
        try writeChapter(at: store.chapterURL(0))
        try writeChapter(at: store.chapterURL(1))
        try writeChapter(at: store.partURL(2))
        try AudioTestFixtures.writeNonAudioBytes(to: store.partURL(3))
        try Data("left by the Finder".utf8).write(to: store.root.appendingPathComponent(".DS_Store"))
        try Data("a stray note".utf8).write(to: store.root.appendingPathComponent("stray.txt"))

        XCTAssertEqual(try store.open(), 2)

        XCTAssertEqual(try names(in: store.root), [store.key])
        XCTAssertEqual(try names(in: store.folder), ["0001.caf", "0002.caf"])
    }

    /// The count stops at the first chapter missing, and every chapter
    /// after it is removed, to be spoken again in order.
    func testTheCountStopsAtAMissingChapter() throws {
        let store = try makeStore()
        try writeChapter(at: store.chapterURL(0))
        try writeChapter(at: store.chapterURL(1))
        try writeChapter(at: store.chapterURL(3))
        try writeChapter(at: store.chapterURL(4))

        XCTAssertEqual(try store.open(), 2)

        XCTAssertEqual(try names(in: store.folder), ["0001.caf", "0002.caf"])
    }

    /// The count stops at the first chapter that is not audio, which is
    /// removed with every chapter after it.
    func testTheCountStopsAtAnUnreadableChapter() throws {
        let store = try makeStore()
        try writeChapter(at: store.chapterURL(0))
        try AudioTestFixtures.writeNonAudioBytes(to: store.chapterURL(1))
        try writeChapter(at: store.chapterURL(2))

        XCTAssertEqual(try store.open(), 1)

        XCTAssertEqual(try names(in: store.folder), ["0001.caf"])
    }

    /// A chapter file holding no audio frames is not a whole chapter.
    func testAChapterWithoutFramesIsNotKept() throws {
        let store = try makeStore()
        try writeChapter(at: store.chapterURL(0))
        try AudioTestFixtures.writeSilence(to: store.chapterURL(1), duration: 0)

        XCTAssertEqual(try store.open(), 1)

        XCTAssertEqual(try names(in: store.folder), ["0001.caf"])
    }

    /// A chapter file whose bytes are Ogg is refused by its first four bytes
    /// before Apple's decoder could see it, and is spoken again.
    func testAChapterWhoseBytesAreOggIsNeverOpened() throws {
        let store = try makeStore()
        try writeChapter(at: store.chapterURL(0))
        try Data(Array("OggS".utf8) + [UInt8](repeating: 0, count: 60)).write(to: store.chapterURL(1))

        XCTAssertEqual(try store.open(), 1)

        XCTAssertEqual(try names(in: store.folder), ["0001.caf"])
    }

    /// Files in the folder that are neither a chapter nor a part, and
    /// chapter-like names that are not a chapter's own, are left alone.
    func testOpeningLeavesFilesThatAreNotChapters() throws {
        let store = try makeStore()
        try writeChapter(at: store.chapterURL(0))
        try writeChapter(at: store.folder.appendingPathComponent("00002.caf"))
        try Data("a note".utf8).write(to: store.folder.appendingPathComponent("notes.txt"))

        XCTAssertEqual(try store.open(), 1)

        XCTAssertEqual(try names(in: store.folder), ["00002.caf", "0001.caf", "notes.txt"])
    }

    /// Finishing a chapter gives its part file the chapter's name, replacing
    /// a file already there, and the next opening keeps it.
    func testFinishingAChapterMovesItsPartIntoPlace() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.open(), 0)
        let opened = try store.checkFolders()

        try writeChapter(at: store.partURL(0))
        try store.finishChapter(0, in: opened)
        XCTAssertTrue(exists(store.chapterURL(0)))
        XCTAssertFalse(exists(store.partURL(0)))

        try AudioTestFixtures.writeNonAudioBytes(to: store.chapterURL(1))
        let previous = try XCTUnwrap(BookExportService.ItemIdentity(ofItemAt: store.chapterURL(1)))
        try writeChapter(at: store.partURL(1))
        try store.finishChapter(1, in: opened, replacing: previous)
        XCTAssertFalse(exists(store.partURL(1)))
        XCTAssertGreaterThan(try AVAudioFile(forReading: store.chapterURL(1)).length, 0)

        XCTAssertEqual(try store.open(), 2)
    }

    /// A chapter can take hours. Finishing it must leave any file, edit or
    /// folder that took its name while the voice was speaking in place.
    func testFinishingAChapterLeavesAnArrivalAtItsNameAlone() throws {
        for arrival in ["new", "edited", "folder"] {
            let store = try makeStore()
            XCTAssertEqual(try store.open(), 0)
            let opened = try store.checkFolders()
            let chapter = store.chapterURL(0)
            if arrival == "edited" { try Data("Earlier".utf8).write(to: chapter) }
            let previous = BookExportService.ItemIdentity(ofItemAt: chapter)
            try Data("Chapter".utf8).write(to: store.partURL(0))
            var file = chapter
            if arrival == "folder" {
                try FileManager.default.createDirectory(at: chapter, withIntermediateDirectories: false)
                file = chapter.appendingPathComponent("Notes.txt")
            }
            let other = Data("Someone else's file".utf8)
            try other.write(to: file)

            XCTAssertThrowsError(try store.finishChapter(0, in: opened, replacing: previous))
            XCTAssertEqual(try Data(contentsOf: file), other)
            XCTAssertTrue(exists(store.partURL(0)))
        }
    }

    /// Finishing a chapter that was never spoken throws, and leaves nothing.
    func testFinishingAChapterNeverSpokenThrows() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.open(), 0)

        let opened = try store.checkFolders()
        XCTAssertThrowsError(try store.finishChapter(0, in: opened))

        XCTAssertEqual(try names(in: store.folder), [])
    }

    /// If the folder changed while the voice spoke, the new part and the
    /// new whole chapter belong to the replacement.
    func testFinishingAChapterInAReplacementFolderLeavesBothFilesAlone() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.open(), 0)
        let opened = try store.checkFolders()
        try FileManager.default.moveItem(at: store.folder, to: store.root.appendingPathComponent("Earlier"))
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: false)
        let part = Data("Another part".utf8)
        let whole = Data("Another chapter".utf8)
        try part.write(to: store.partURL(0))
        try whole.write(to: store.chapterURL(0))
        XCTAssertThrowsError(try store.finishChapter(0, in: opened))
        XCTAssertEqual(try Data(contentsOf: store.partURL(0)), part)
        XCTAssertEqual(try Data(contentsOf: store.chapterURL(0)), whole)
    }

    /// Removing this export leaves an empty root, which goes too.
    /// Doing it again, with nothing there, is harmless.
    func testRemovingAllRemovesTheRoot() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.open(), 0)
        try writeChapter(at: store.chapterURL(0))

        let opened = try store.checkFolders()
        store.removeAll(ifStill: opened)
        XCTAssertFalse(exists(store.root))

        store.removeAll(ifStill: opened)
        XCTAssertFalse(exists(store.root))
    }

    /// Finishing one job removes only its own chapter folder. If another
    /// file has arrived alongside, the parent must stay too.
    func testRemovingChaptersPreservesANewSibling() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.open(), 0)
        let opened = try store.checkFolders()
        try writeChapter(at: store.chapterURL(0))
        let other = store.root.appendingPathComponent("Other")
        let bytes = Data("Another save".utf8)
        try bytes.write(to: other)
        store.removeAll(ifStill: opened)
        XCTAssertFalse(exists(store.folder))
        XCTAssertEqual(try Data(contentsOf: other), bytes)
    }

    /// The chapters kept are found with their note as it was written, to the last digit of the speed and the pitch, which
    /// the key holds as numbers; how many are whole; and their size. Looking changes nothing. An export that finished no
    /// chapter leaves nothing to tell of (FR29).
    func testTheKeptChaptersAreFoundWithTheirNote() throws {
        let store = try makeStore()
        XCTAssertNil(SpeechExportStore.kept(in: store.root), "chapters were found where nothing is kept")
        XCTAssertEqual(try store.open(), 0)
        let note = Self.makeNote()
        store.write(note)
        XCTAssertNil(SpeechExportStore.kept(in: store.root), "an export without a whole chapter was told of")
        try writeChapter(at: store.chapterURL(0))
        try writeChapter(at: store.chapterURL(1))
        try writeChapter(at: store.partURL(2))
        let size = try [0, 1].reduce(0) { try $0 + Data(contentsOf: store.chapterURL($1)).count }

        let recording = SpeechExportRecording(chapters: 2, frames: 1_600, sampleRate: 8_000)
        XCTAssertEqual(SpeechExportStore.kept(in: store.root), SpeechExportKept(
            key: store.key, note: note, recording: recording, byteCount: Int64(size)
        ))
        XCTAssertEqual(try names(in: store.folder), ["0001.caf", "0002.caf", "0003.partial.caf", "Export.json"])
    }

    /// Chapters whose note is missing, cut short, of another shape, or counts no chapters are not told of, and the next
    /// export still goes on from them (FR29).
    func testChaptersWithoutAGoodNoteAreKeptUntold() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.open(), 0)
        try writeChapter(at: store.chapterURL(0))
        XCTAssertNil(SpeechExportStore.kept(in: store.root), "chapters without a note were told of")

        store.write(Self.makeNote(chapterCount: 0))
        XCTAssertNil(SpeechExportStore.kept(in: store.root), "a note of no chapters was believed")
        let whole = try JSONEncoder().encode(Self.makeNote())
        for damaged in [Data(), whole.dropLast(5), Data("[1, 2]".utf8), Data([0xFF, 0x00])] {
            try damaged.write(to: store.folder.appendingPathComponent("Export.json"))
            XCTAssertNil(SpeechExportStore.kept(in: store.root), "a damaged note was believed: \(damaged.count) bytes")
        }
        XCTAssertEqual(try store.open(), 1, "a damaged note cost the chapters")
    }

    /// Discarding deletes what is kept under the root, and finds nothing wrong where macOS has cleared it away. An export that
    /// holds the store keeps its chapters, and its claim (FR29).
    func testDiscardingDeletesTheChaptersUnlessAnExportHoldsTheStore() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.open(), 0)
        try writeChapter(at: store.chapterURL(0))

        guard SpeechExportStore.claim() else { return XCTFail("The store was already claimed") }
        XCTAssertThrowsError(try SpeechExportStore.discard(in: store.root)) { XCTAssertEqual($0 as? SpeechExportError, .busy) }
        let stillClaimed = !SpeechExportStore.claim()
        SpeechExportStore.release()
        XCTAssertTrue(exists(store.chapterURL(0)), "the chapters of an export under way were deleted")
        XCTAssertTrue(stillClaimed, "discarding let go of a claim it did not make")

        for _ in 0..<2 {
            try SpeechExportStore.discard(in: store.root)
            XCTAssertFalse(exists(store.root))
        }
        XCTAssertTrue(SpeechExportStore.claim(), "discarding kept the store claimed")
        SpeechExportStore.release()
    }

    /// The note of an export of three chapters, at a speed and a pitch that take every digit to write.
    private static func makeNote(chapterCount: Int = 3) -> SpeechExportNote {
        SpeechExportNote(
            bookID: UUID(), bookTitle: "The Quayside Almanac", range: SpeechExportRange(fromHeadingID: "1-Tides", throughHeadingID: nil),
            wordsPerMinute: 500.0 / 3, pitch: 0.1 + 0.2, format: .mp3, chapterCount: chapterCount
        )
    }

    /// One export at a time: a claim is refused until the export that holds
    /// the store releases it.
    func testAClaimIsExclusiveUntilReleased() {
        guard SpeechExportStore.claim() else {
            return XCTFail("The store was already claimed")
        }
        defer { SpeechExportStore.release() }

        XCTAssertFalse(SpeechExportStore.claim())
        XCTAssertFalse(SpeechExportStore.claim())
        SpeechExportStore.release()
        XCTAssertTrue(SpeechExportStore.claim())
    }

    /// The launch sweep removes the chapters a week has passed over, but not
    /// while an export holds the store, and never lets go of a claim it did
    /// not make.
    func testTheSweepRemovesOldChaptersUnlessAnExportHoldsTheStore() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.open(), 0)
        try writeChapter(at: store.chapterURL(0))
        let later = Date(timeIntervalSinceNow: SpeechExportStore.launchKeepDuration + 86_400)

        guard SpeechExportStore.claim() else {
            return XCTFail("The store was already claimed")
        }
        SpeechExportStore.sweep(root: store.root, now: later)
        let stillClaimed = !SpeechExportStore.claim()
        SpeechExportStore.release()
        XCTAssertTrue(exists(store.chapterURL(0)), "The sweep removed the chapters of an export that holds the store")
        XCTAssertTrue(stillClaimed, "The sweep let go of a claim it did not make")

        SpeechExportStore.sweep(root: store.root, now: later)
        let claimedAfterSweep = SpeechExportStore.claim()
        if claimedAfterSweep {
            SpeechExportStore.release()
        }
        XCTAssertFalse(exists(store.folder))
        XCTAssertTrue(claimedAfterSweep, "The sweep kept the store claimed")
    }

    /// The launch sweep keeps an export's folder that changed within the last week, on the Mac and the iPhone, for the
    /// export that may go on from it, and removes one older, and a stray file as old. The note says no more to it: these
    /// chapters are of a book that no library holds (FR29).
    func testTheSweepKeepsAWeeksChapters() throws {
        XCTAssertEqual(SpeechExportStore.launchKeepDuration, 7 * 24 * 60 * 60)
        let store = try makeStore()
        XCTAssertEqual(try store.open(), 0)
        store.write(Self.makeNote())
        try writeChapter(at: store.chapterURL(0))
        let stray = store.root.appendingPathComponent("stray.txt")
        try Data("x".utf8).write(to: stray)
        let now = Date()
        // The folder last changed three days ago.
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3 * 86_400)], ofItemAtPath: store.folder.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-9 * 86_400)], ofItemAtPath: stray.path)

        SpeechExportStore.sweep(root: store.root, now: now)

        XCTAssertEqual(SpeechExportStore.kept(in: store.root)?.spoken, 1, "A chapter of three days ago was swept")
        XCTAssertFalse(exists(stray), "A stray file older than the week was kept")

        // Eight days on, the folder is a day too old.
        SpeechExportStore.sweep(root: store.root, now: now.addingTimeInterval(5 * 86_400))
        XCTAssertFalse(exists(store.folder), "A chapter older than a week was kept")
    }

    /// At launch the sweep does nothing under a hosted test, and otherwise
    /// removes old chapters from the live root (in the sandbox here) off the
    /// main thread.
    func testTheBackgroundSweepRunsOnlyOutsideHostedTests() throws {
        let live = SpeechExportStore(root: SpeechExportStore.liveRoot, key: "launch-sweep")
        guard live.root.path.hasPrefix(HostedTestSandbox.home.path) else {
            return XCTFail("The live root is not in the sandbox: \(live.root.path)")
        }
        XCTAssertEqual(try live.open(), 0)
        try writeChapter(at: live.chapterURL(0))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -SpeechExportStore.launchKeepDuration - 86_400)], ofItemAtPath: live.folder.path
        )
        let opened = try live.checkFolders()
        addTeardownBlock { live.removeAll(ifStill: opened) }

        let hosted = expectation(description: "a hosted sweep ran")
        hosted.isInverted = true
        hosted.assertForOverFulfill = false
        SpeechExportStore.sweepInBackground(isHostedTest: true) { hosted.fulfill() }
        wait(for: [hosted], timeout: 0.3)
        XCTAssertTrue(exists(live.chapterURL(0)))

        let ran = expectation(description: "the sweep ran")
        ran.assertForOverFulfill = false
        SpeechExportStore.sweepInBackground(isHostedTest: false) { ran.fulfill() }
        wait(for: [ran], timeout: 10)
        XCTAssertFalse(exists(live.folder))
    }

    // MARK: - The Disk Check

    /// Where kept speech goes in the disk check's tests, which never look
    /// at a real disk.
    private static let speechFolder = URL(fileURLWithPath: "/Volumes/Spoken/Speech Export", isDirectory: true)
    /// Where the exported file goes in those tests.
    private static let fileFolder = URL(fileURLWithPath: "/Volumes/Shelf/Exports", isDirectory: true)
    /// The bytes those tests keep free on every volume: few, so the sums
    /// stay readable.
    private static let reserve: Int64 = 1_000
    /// Ten seconds of kept speech, in bytes.
    private static let speechNeed: Int64 = 441_000
    /// Ten seconds of the exported file, in bytes.
    private static let fileNeed: Int64 = 80_000

    /// Checks ten seconds of speech and ten of the file (unless told
    /// otherwise) against the free space `free` gives each folder, the two
    /// folders on one volume or on two.
    private func checkSpace(
        sameVolume: Bool,
        speechSeconds: TimeInterval = 10,
        fileSeconds: TimeInterval = 10,
        free: (URL) -> Int64?
    ) throws {
        try SpeechExportSpace.check(
            speechSeconds: speechSeconds,
            fileSeconds: fileSeconds,
            speechFolder: Self.speechFolder,
            fileFolder: Self.fileFolder,
            format: .mp3,
            freeSpace: free,
            sameVolume: { _, _ in sameVolume },
            reserve: Self.reserve
        )
    }

    /// What `check` throws, or nil when it passes.
    private func refusal(_ check: () throws -> Void) -> Error? {
        do {
            try check()
            return nil
        } catch {
            return error
        }
    }

    /// A second of kept speech takes 44,100 bytes (16-bit mono at
    /// 22,050 Hz), and a second of the file 8,000 (64 kbit/s).
    func testWhatASecondTakes() {
        XCTAssertEqual(SpeechExportSpace.fileBytesPerSecond(.caf), 44_100)
        XCTAssertEqual(SpeechExportSpace.fileBytesPerSecond(.m4b), 8_000)
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: 10, at: SpeechExportSpace.fileBytesPerSecond(.caf)), Self.speechNeed)
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: 10, at: SpeechExportSpace.fileBytesPerSecond(.mp3)), Self.fileNeed)
    }

    /// Each format uses the editor's estimate. Two gaps count towards both
    /// the duration shown and the space a three-chapter export needs.
    func testFormatRatesAndChapterGaps() {
        XCTAssertEqual(SpeechExportSpace.seconds(wordCount: 400, wordsPerMinute: 200, chapters: 3), 121)
        for format in [AudioExportFormat.wav, .caf, .aiff] {
            XCTAssertEqual(SpeechExportSpace.fileBytesPerSecond(format), 44_100)
        }
        for format in [AudioExportFormat.appleLossless, .flac] {
            XCTAssertEqual(SpeechExportSpace.fileBytesPerSecond(format), 30_870)
        }
    }

    /// Count the first file the phone writes and its delivered copy. With
    /// an external scratch disk, the target still shares the speech disk.
    func testSpeechChecksBothTheScratchAndDeliverySpace() {
        let target = Self.speechFolder.appendingPathComponent("Export")
        /// Give the destination a byte too little and the external disk plenty.
        func check(together: Bool) throws {
            try SpeechExportSpace.check(
                speechSeconds: 10, fileSeconds: 10, speechFolder: Self.speechFolder, fileFolder: Self.fileFolder,
                format: .caf, targetFolder: target, copies: true,
                freeSpace: { folder in
                    if folder == Self.fileFolder { return .max }
                    return Self.reserve + Self.speechNeed * (together ? 3 : 2) - 1
                },
                sameVolume: { a, b in together || (a != Self.fileFolder && b != Self.fileFolder) },
                reserve: Self.reserve
            )
        }
        for together in [true, false] {
            XCTAssertEqual(
                refusal { try check(together: together) } as? SpeechExportError,
                .notEnoughSpace(needed: Self.speechNeed * (together ? 3 : 2))
            )
        }
    }

    /// No large files are made. The limits apply even with plenty of disk
    /// space, and need no space for speech if all chapters are already kept.
    func testWaveAndAIFFAreRefusedWhenTooLongForTheirContainers() {
        for format in [AudioExportFormat.wav, .aiff, .caf] {
            let problem = refusal {
                try SpeechExportSpace.check(
                    speechSeconds: 0, fileSeconds: 100_000, speechFolder: Self.speechFolder, fileFolder: Self.fileFolder,
                    format: format, freeSpace: { _ in .max }, sameVolume: { _, _ in true }
                )
            }
            if format == .caf { XCTAssertNil(problem) }
            else { XCTAssertEqual(problem as? AudioExportError, .tooLarge(format: format, needed: 4_410_000_000)) }
        }
    }

    /// The 22,050 Hz estimate would fit this recording into a WAV. The
    /// actual 48 kHz speech needs 7.2 GB. No large file is made.
    func testTheKeptSampleRateCanPutWAVOverItsLimit() {
        let kept = SpeechExportRecording(chapters: 1, frames: 3_600_000_000, sampleRate: 48_000)
        let problem = refusal {
            try SpeechExportSpace.check(
                speechSeconds: 0, fileSeconds: kept.seconds, speechFolder: Self.speechFolder, fileFolder: Self.fileFolder,
                format: .wav, recording: kept, freeSpace: { _ in .max }, sameVolume: { _, _ in true }
            )
        }
        XCTAssertEqual(problem as? AudioExportError, .tooLarge(format: .wav, needed: 7_200_000_000))
    }

    /// On one volume the speech's need and the file's add up: free space
    /// exactly the reserve above their sum passes, and a byte less throws
    /// with the sum.
    func testOnOneVolumeTheTwoNeedsAddUp() {
        let need = Self.speechNeed + Self.fileNeed

        XCTAssertNil(refusal { try checkSpace(sameVolume: true) { _ in Self.reserve + need } })
        XCTAssertEqual(
            refusal { try checkSpace(sameVolume: true) { _ in Self.reserve + need - 1 } } as? SpeechExportError,
            .notEnoughSpace(needed: need)
        )
    }

    /// On two volumes each is checked apart, for its own need: each with
    /// exactly the reserve above its need passes, though the two needs
    /// together would not fit on either; either a byte short throws with
    /// its own need.
    func testOnTwoVolumesEachIsCheckedApart() {
        /// Free space `speechSpare` bytes beyond the reserve and the
        /// speech's need on the speech's volume, and `fileSpare` beyond the
        /// reserve and the file's need on the file's.
        func free(speechSpare: Int64, fileSpare: Int64) -> (URL) -> Int64? {
            return { folder in
                folder == Self.speechFolder
                    ? Self.reserve + Self.speechNeed + speechSpare
                    : Self.reserve + Self.fileNeed + fileSpare
            }
        }

        XCTAssertNil(refusal { try checkSpace(sameVolume: false, free: free(speechSpare: 0, fileSpare: 0)) })
        XCTAssertEqual(
            refusal { try checkSpace(sameVolume: false, free: free(speechSpare: -1, fileSpare: 0)) } as? SpeechExportError,
            .notEnoughSpace(needed: Self.speechNeed)
        )
        XCTAssertEqual(
            refusal { try checkSpace(sameVolume: false, free: free(speechSpare: 0, fileSpare: -1)) } as? SpeechExportError,
            .notEnoughSpace(needed: Self.fileNeed)
        )
        XCTAssertEqual(
            refusal { try checkSpace(sameVolume: true, free: free(speechSpare: 0, fileSpare: 0)) } as? SpeechExportError,
            .notEnoughSpace(needed: Self.speechNeed + Self.fileNeed)
        )
    }

    /// A volume whose free space is unknown is not checked, however much is
    /// needed; the other volume still is.
    func testUnknownFreeSpaceIsNotChecked() {
        XCTAssertNil(refusal { try checkSpace(sameVolume: true, speechSeconds: 1e9, fileSeconds: 1e9) { _ in nil } })
        XCTAssertNil(refusal {
            try checkSpace(sameVolume: false) { $0 == Self.speechFolder ? nil : Self.reserve + Self.fileNeed }
        })
        XCTAssertEqual(
            refusal { try checkSpace(sameVolume: false) { $0 == Self.speechFolder ? nil : Self.reserve } } as? SpeechExportError,
            .notEnoughSpace(needed: Self.fileNeed)
        )
    }

    /// Every second begun is counted whole; a time not above 0, or not a
    /// number, needs nothing; and a time beyond any count of bytes needs
    /// the most there can be, which no disk has, rather than stopping the
    /// app.
    func testEverySecondBegunIsCountedWhole() {
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: 1.2, at: 44_100), 88_200)
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: 2, at: 44_100), 88_200)
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: 0.01, at: 8_000), 8_000)
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: 0, at: 44_100), 0)
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: -3, at: 44_100), 0)
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: .nan, at: 44_100), 0)
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: .infinity, at: 44_100), .max)
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: 1e300, at: 44_100), .max)
        XCTAssertEqual(SpeechExportSpace.bytes(forSeconds: 1e15, at: 44_100), .max)

        // Half a second of speech, and no file, still needs a whole second.
        XCTAssertEqual(
            refusal {
                try checkSpace(sameVolume: true, speechSeconds: 0.5, fileSeconds: 0) { _ in Self.reserve + 44_099 }
            } as? SpeechExportError,
            .notEnoughSpace(needed: 44_100)
        )
        // Two needs as large as can be, on one volume, add up to the most
        // there can be.
        XCTAssertEqual(
            refusal {
                try checkSpace(sameVolume: true, speechSeconds: .infinity, fileSeconds: .infinity) { _ in .max }
            } as? SpeechExportError,
            .notEnoughSpace(needed: .max)
        )
    }

    /// How long words take to speak: words over words a minute, in seconds;
    /// 0 for a speed not above 0, or not a finite number.
    func testHowLongWordsTakeToSpeak() {
        XCTAssertEqual(SpeechExportSpace.seconds(wordCount: 400, wordsPerMinute: 200), 120)
        XCTAssertEqual(SpeechExportSpace.seconds(wordCount: 450, wordsPerMinute: 180), 150)
        XCTAssertEqual(SpeechExportSpace.seconds(wordCount: 0, wordsPerMinute: 200), 0)
        XCTAssertEqual(SpeechExportSpace.seconds(wordCount: 400, wordsPerMinute: 0), 0)
        XCTAssertEqual(SpeechExportSpace.seconds(wordCount: 400, wordsPerMinute: -200), 0)
        XCTAssertEqual(SpeechExportSpace.seconds(wordCount: 400, wordsPerMinute: .nan), 0)
        XCTAssertEqual(SpeechExportSpace.seconds(wordCount: 400, wordsPerMinute: .infinity), 0)
    }

    // MARK: - The Power Assertion

    /// A power assertion that records each hold and release in `log`, and
    /// gives the ID `id`, or none when `id` is nil, as when the system will
    /// not take the assertion.
    private func recordingPower(
        _ log: OSAllocatedUnfairLock<[String]>,
        id: IOPMAssertionID? = 7
    ) -> SpeechExportPower {
        SpeechExportPower(
            hold: { reason in
                log.withLock { $0.append("hold \(reason)") }
                return id
            },
            release: { released in
                log.withLock { $0.append("release \(released)") }
            }
        )
    }

    /// `whileHeld` holds once, runs its body, and releases once when the
    /// body returns, giving what the body gives.
    func testWhileHeldHoldsAndReleasesOnceAroundItsBody() {
        let log = OSAllocatedUnfairLock<[String]>(initialState: [])

        let value = recordingPower(log).whileHeld(reason: "Exporting") { () -> Int in
            log.withLock { $0.append("body") }
            return 42
        }

        XCTAssertEqual(value, 42)
        XCTAssertEqual(log.withLock { $0 }, ["hold Exporting", "body", "release 7"])
    }

    /// When its body throws, `whileHeld` still releases once, and the error
    /// passes through.
    func testWhileHeldReleasesWhenItsBodyThrows() {
        let log = OSAllocatedUnfairLock<[String]>(initialState: [])

        XCTAssertThrowsError(
            try recordingPower(log).whileHeld(reason: "Exporting") { () throws -> Int in
                log.withLock { $0.append("body") }
                throw SpeechExportError.busy
            }
        ) { error in
            XCTAssertEqual(error as? SpeechExportError, .busy)
        }
        XCTAssertEqual(log.withLock { $0 }, ["hold Exporting", "body", "release 7"])
    }

    /// When the system will not take the assertion, the body still runs,
    /// and nothing is released.
    func testWhileHeldRunsItsBodyWhenNoAssertionIsHeld() {
        let log = OSAllocatedUnfairLock<[String]>(initialState: [])

        let value = recordingPower(log, id: nil).whileHeld(reason: "Exporting") { "spoken" }

        XCTAssertEqual(value, "spoken")
        XCTAssertEqual(log.withLock { $0 }, ["hold Exporting"])
    }

    /// The Mac stays awake while its library imports, moves, or has its
    /// pictures described, and for each hold the library's other long work
    /// takes. It may sleep while an import waits for an answer, which nobody
    /// may be there to give.
    @MainActor
    func testTheMacStaysAwakeForTheLibrarysLongWork() async {
        let log = OSAllocatedUnfairLock<[String]>(initialState: [])
        /// What was held and let go since this was last asked.
        func taken() -> [String] {
            log.withLock { lines in
                defer { lines = [] }
                return lines
            }
        }
        let library = LibraryViewModel(), pictures = PictureDescriptionJobs()
        library.textRereads = TextRereads()
        let keeper = LibraryWorkPower(power: recordingPower(log))
        keeper.attach(to: library, pictures: pictures)
        // A second Library window attaches the same library.
        keeper.attach(to: library, pictures: pictures)
        XCTAssertEqual(taken(), [], "An idle library kept the Mac awake")

        library.isImporting = true
        XCTAssertEqual(taken(), ["hold Importing books"])
        library.collectionQuestion = CollectionQuestion(
            id: UUID(), name: "Harbor Dramas", kind: .folder(books: 2, files: 3, CollectionAnswer())
        )
        XCTAssertEqual(taken(), ["release 7"], "A question nobody answered kept the Mac awake")
        library.collectionQuestion = nil
        XCTAssertEqual(taken(), ["hold Importing books"])
        library.isImporting = false
        XCTAssertEqual(taken(), ["release 7"])

        library.dataDirectoryMove = DataDirectoryMoveProgress(destination: URL(fileURLWithPath: "/Volumes/Ferry"))
        XCTAssertEqual(taken(), ["hold Moving the library"])
        library.dataDirectoryMove = nil
        XCTAssertEqual(taken(), ["release 7"])

        _ = await pictures.run(UUID()) {
            XCTAssertEqual(taken(), ["hold Describing pictures"])
            return "Described"
        }
        XCTAssertEqual(taken(), ["release 7"])

        for begin in [library.beginHold, library.textExtraction.beginHold, library.textRereads.beginHold] {
            let end = begin("Reading again")
            XCTAssertEqual(taken(), ["hold Reading again"])
            end()
            XCTAssertEqual(taken(), ["release 7"])
        }
    }

    /// The live assertion: holding gives an ID the system knows, named as
    /// asked and keeping the system from idle sleep, and releasing lets it
    /// go. It keeps the Mac awake for a moment and makes no sound.
    func testTheLiveAssertionIsHeldAndLetGo() throws {
        let reason = "TextMouth's tests hold this for a moment"

        let id = try XCTUnwrap(SpeechExportPower.live.hold(reason))
        let held = IOPMAssertionCopyProperties(id)?.takeRetainedValue() as? [String: Any]
        SpeechExportPower.live.release(id)
        let afterRelease = IOPMAssertionCopyProperties(id)?.takeRetainedValue()

        XCTAssertEqual(held?[kIOPMAssertionNameKey] as? String, reason)
        XCTAssertEqual(held?[kIOPMAssertionTypeKey] as? String, kIOPMAssertPreventUserIdleSystemSleep)
        XCTAssertNil(afterRelease, "The assertion was not let go")
    }
}
