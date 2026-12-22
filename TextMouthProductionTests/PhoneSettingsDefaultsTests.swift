import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The phone's own settings as the Settings screen reads and writes them,
/// through `PhoneDefaults`, the one place they're kept: the two navigation
/// units' rows, which never say a unit they don't offer, and Follow in
/// Braille's key, which Move VoiceOver to the spoken paragraph starts from.
/// Each test has a sandboxed preferences store of its own.
@MainActor
final class PhoneSettingsDefaultsTests: XCTestCase {
    /// The phone reads and saves the Mac's switch. A feed episode never
    /// keeps its source, even when other imports do.
    func testConvertedOriginalSwitchAndImportPolicy() throws {
        let item = PhoneSettingsSwitch.keepConvertedOriginals
        XCTAssertEqual(item.title, ConvertedOriginalWording.label)
        XCTAssertEqual(item.label, "Keep originals of converted audio")
        XCTAssertEqual(item.hint, ConvertedOriginalWording.hint)
        let folder = try makeSandboxDirectory("PhoneConverted")
        let config = makeConfigService(fileURL: folder.appendingPathComponent("config.json"))
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false,
            userDefaults: makeSandboxedPreferences("PhoneConverted"), configService: config
        )
        XCTAssertFalse(settings.keepsOriginalOfConvertedAudio)
        let saved = ConfigService.shared.config.keepsOriginalOfConvertedAudio
        defer { ConfigService.shared.config.keepsOriginalOfConvertedAudio = saved }
        for keep in [true, false] {
            settings.keepsOriginalOfConvertedAudio = keep
            XCTAssertEqual(config.config.keepsOriginalOfConvertedAudio, keep)
            ConfigService.shared.config.keepsOriginalOfConvertedAudio = config.config.keepsOriginalOfConvertedAudio
            XCTAssertEqual(FileImportService.keepsOriginalsOfConvertedAudio(feedLink: nil), keep)
            XCTAssertFalse(FileImportService.keepsOriginalsOfConvertedAudio(
                feedLink: FeedBookLink(feedID: UUID(), itemID: "episode")
            ))
        }
    }

    /// Count nested originals alone, even with retention off. Removing the
    /// package removes the originals too. All bytes are stand-ins.
    func testConvertedSpaceFollowsPackagesAndDeletion() async throws {
        let name = UUID().uuidString + ".tmb"
        let package = TextMouthPaths.libraryDir.appendingPathComponent(name, isDirectory: true)
        guard package.resolvingSymlinksInPath().path.hasPrefix(HostedTestSandbox.home.resolvingSymlinksInPath().path + "/")
        else { throw XCTSkip("Requires a sandboxed library") }
        let audio = package.appendingPathComponent("Track.m4a")
        let book = Book(title: "Track", format: .audio, filePath: audio.path, md5Hash: "a", tmbDirectoryName: name)
        let original = package.appendingPathComponent(".convertedOriginals/Disc/Track.wav")
        try FileManager.default.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }
        try Data(repeating: 1, count: 32768).write(to: original)
        try Data(repeating: 2, count: 16384).write(to: audio)
        let expected = try XCTUnwrap(SyncFolderIO.allocatedBytes(of: original))
        XCTAssertGreaterThan(expected, 0)
        let config = ConfigService.shared
        let saved = config.config
        defer {
            config.config.keepsOriginalOfConvertedAudio = saved.keepsOriginalOfConvertedAudio
            config.config.moveToTrashInsteadOfDeleting = saved.moveToTrashInsteadOfDeleting
        }
        config.config.keepsOriginalOfConvertedAudio = false
        config.config.moveToTrashInsteadOfDeleting = false
        // A cloud placeholder is metadata. Even two rows naming the
        // same package must count its locally allocated audio only once.
        let placeholder = original.deletingLastPathComponent().appendingPathComponent(".Away.wav.icloud")
        try Data(repeating: 3, count: 16384).write(to: placeholder)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let snapshot = PhoneConvertedOriginals(library: library, cloudRevision: 0)
        let measured = try await snapshot.bytes(in: [book, book])
        XCTAssertEqual(measured, expected)
        var replacement = book
        replacement.md5Hash = "b"
        library.library = Library(books: [replacement])
        let replaced = PhoneConvertedOriginals(library: library, cloudRevision: 0)
        XCTAssertNotEqual(snapshot, replaced)
        XCTAssertNotEqual(replaced, PhoneConvertedOriginals(library: library, cloudRevision: 1))
        try FileImportService.deleteBookPackage(book)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        let after = try await snapshot.bytes(in: [book])
        XCTAssertEqual(after, 0)
    }

    /// Library counts belong to Storage, separate from reading statistics.
    /// A subscription adds a line without changing the number of books.
    func testStorageCountsBooksAndSubscriptionsSeparately() {
        XCTAssertEqual(PhoneSettingsSection.storage.title, "Storage")
        XCTAssertEqual(StorageSettingsWording.libraryStatisticsHeader, "Library Statistics")
        let book = Book(title: "Packaged", format: .txt, filePath: "/p.txt", md5Hash: "p", tmbDirectoryName: "P.tmb")
        let library = Library(books: [book], folders: [BookFolder(name: "Shelf")])
        XCTAssertEqual(LibraryStatistics(library: library, feedCount: 2).lines.map { "\($0.label): \($0.value)" },
                       ["Books: 1", "Feeds: 2", "Folders: 1", "TMB Packages: 1 of 1"])
        XCTAssertEqual(LibraryStatistics(library: Library(), feedCount: 0).lines.map { "\($0.label): \($0.value)" },
                       ["Books: 0", "Folders: 0", "TMB Packages: 0 of 0"])
    }

    /// Exercise the editor's decisions without starting a player. Reopen
    /// the presets from disk just as Apply Filter does after Settings closes.
    func testStorageAffectsMovesAndTheNextApplyFilter() throws {
        let store = makeSandboxedPreferences("PhoneEditor")
        let settings = AudioEditingSettingsModel(store: store, locate: { nil })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let library = AudioFilterPresetLibrary(url: url)
        let draft = AudioFilterPresetDraft(id: UUID(), name: "Boost", chain: "volume=3dB", isNew: true)
        _ = try AudioFilterPresetsView.save(draft, in: library)
        let added = try XCTUnwrap(library.presets.last)
        try library.move(added.id, .up)
        let reopened = AudioFilterPresetLibrary(url: url)
        XCTAssertEqual(reopened.presets.dropLast().last, added)
        XCTAssertEqual(added.chain, "volume=3dB")
        let previous = AudioEditorFilterPreview(presetID: added.id, target: .selection)
        for enabled in [false, true] {
            settings.previewsFiltersFirst = enabled
            settings.playsAfterMoves = !enabled
            let previews = AudioEditorPreferences.previewFiltersFirst.read(from: store)
            let scrubs = AudioEditorPreferences.playAfterMoves.read(from: store)
            XCTAssertEqual(AudioEditorModel.requiresPreview(added, on: .wholeFile, previous: previous, enabled: previews), enabled)
            XCTAssertFalse(AudioEditorModel.requiresPreview(added, on: .selection, previous: previous, enabled: previews))
            XCTAssertEqual(AudioEditorModel.scrubEnd(from: 1, duration: 2, enabled: scrubs), enabled ? nil : 1.5)
            XCTAssertEqual(AudioEditorModel.scrubEnd(from: 1.9, duration: 2, enabled: scrubs), enabled ? nil : 2)
        }
        try library.remove(added.id)
        XCTAssertFalse(AudioFilterPresetLibrary(url: url).presets.contains(added))
        try library.resetToDefaults()
        XCTAssertEqual(AudioFilterPresetLibrary(url: url).presets, AudioFilterPresetLibrary.standard)
    }

    /// A swipe changes one day. Neither end can offer a value outside
    /// the original policy's range, and the spoken unit follows the value.
    func testOriginalAudioAdjustsInWholeDays() {
        let days = PhoneSettingsAdjustment.originalAudioDays(.deleteAfter(days: 1))
        XCTAssertEqual(days.label, "Days to keep an original")
        XCTAssertEqual(days.words(1), "1 day")
        XCTAssertEqual(days.words(days.value(after: 1, going: .up)), "2 days")
        XCTAssertEqual(days.value(after: 1, going: .down), 1)
        XCTAssertEqual(days.value(after: 365, going: .up), 365)
    }

    /// The setting's time runs to the second. A book keeps the setting it
    /// was last saved under, even if this device now keeps no original.
    func testStorageOriginalAudioDeadlineAndSavedPolicy() {
        let store = makeSandboxedPreferences("PhoneOriginal")
        let settings = AudioEditingSettingsModel(store: store, locate: { nil })
        let start = Date(timeIntervalSince1970: 0)
        settings.choice = .deleteAfterDays
        settings.days = 3
        let global = AudioOriginalPolicy.global(in: store)
        XCTAssertFalse(global.isDue(lastEdited: start, now: start.addingTimeInterval(259_199)))
        XCTAssertTrue(global.isDue(lastEdited: start, now: start.addingTimeInterval(259_200)))
        settings.choice = .delete
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .delete)
        XCTAssertEqual(AudioOriginalPolicy.effective(own: nil, atLastEdit: global, global: settings.policy), .deleteAfter(days: 3))
        settings.choice = .keep
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .keep)
    }

    /// The selected IDs survive paging, never a rescan that no longer
    /// lists them. A file match alone cannot satisfy a combined search.
    func testDuplicateSelectionAndRecoveryQuestion() throws {
        let first = Book(title: "Edition", format: .txt, filePath: "/first.txt", md5Hash: "same")
        let second = Book(title: "Edition", format: .txt, filePath: "/second.txt", md5Hash: "same")
        let third = Book(title: "Another", format: .txt, filePath: "/other.txt", md5Hash: "same")
        let groups = DuplicateFinderEngine.findDuplicates(
            books: [first, second, third], filters: [.md5Hash, .title], isbnCache: [:]
        )
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(try XCTUnwrap(groups.first).books.map(\.id)), [first.id, second.id])
        XCTAssertEqual(DuplicateRemoval.stillShown([second.id, third.id], in: groups), [second.id])
        XCTAssertTrue(DuplicateRemoval.stillShown([second.id], in: []).isEmpty)
        for selection in [[second], [first, second]] {
            guard case .confirm(let wording) = DuplicateRemoval.firstStep(
                removing: selection, preferences: DuplicateRemoval.phonePreferences
            ) else { return XCTFail("A phone removal must ask first") }
            XCTAssertEqual(wording.mode, .deletePermanently)
            // Each question says how long recovery lasts, then whom the removal reaches.
            for (syncIsOn, reach) in [
                (false, "Your Mac's library isn't touched."),
                (true, "Sync is on, so what you remove here is also deleted on your other devices."),
            ] {
                let warning = DuplicateRemoval.phoneWarning(wording, syncIsOn: syncIsOn)
                XCTAssertTrue(warning.contains(wording.subject), warning)
                XCTAssertTrue(warning.contains(
                    RecentlyDeletedWording.warning(.month)
                ), warning)
                XCTAssertTrue(warning.hasSuffix(reach), warning)
            }
        }
    }

    /// Until it is opened here, only its file names a synced book's ISBN.
    /// While that is in the cloud, Find Duplicate Books says that it compared
    /// no book, and not that there are no duplicates. Once the file is on the
    /// iPhone, the finder reads it.
    func testTheFinderReadsTheISBNOfASyncedBookOnceItsFileIsHere() async throws {
        let isbn = "9780000000002"
        var opened = Book(title: "Almanac", format: .epub, filePath: "/almanac.epub", md5Hash: "opened")
        opened.epubISBN = isbn
        let row = Book(title: "Tidal Almanac", format: .epub, filePath: "", md5Hash: "synced")
        let new = SyncNewBook(book: row, content: SyncTestFixtures.content(of: row, manifest: "m.manifest.json"))
        let synced = try SyncPlaceholder.makePackage(for: new, storeID: UUID())
        addTeardownBlock { try? FileManager.default.removeItem(at: synced.tmbDirectory) }
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [synced])
        let finder = DuplicateFinderModel(library: library)
        finder.setFilter(.md5Hash, isOn: false)
        finder.setFilter(.isbn, isOn: true)

        finder.performScan()
        let looked = await eventually { !finder.isLoadingISBNs }
        XCTAssertTrue(looked, "the ISBN was never looked for")
        XCTAssertEqual(
            finder.resultLine, "No books could be compared by the selected criteria. 1 book in the cloud was skipped."
        )

        let entries = PublicationFolderFixtures.epub().mapValues {
            Data($0.replacingOccurrences(of: "urn:uuid:5d1f8a4e-3b6c-4c1e-9a52-0d7e6b2f9c11", with: isbn).utf8)
        }
        let archive = try makeTemporaryZip(prefix: "Almanac", entries: entries)
        try FileManager.default.moveItem(at: archive, to: synced.bookFileURL)
        library.library = Library(books: [opened, synced])
        finder.performScan()
        let read = await eventually { !finder.isLoadingISBNs }
        XCTAssertTrue(read, "the ISBN was never read")
        XCTAssertEqual(finder.resultLine, "1 duplicate group found")
        XCTAssertEqual(Set(try XCTUnwrap(finder.scanResults.first).books.map(\.id)), [opened.id, synced.id])
    }

    /// A background pause cannot drop a completed result when the phone
    /// rebuilds Settings. A concurrent press must not start a second queue.
    func testStorageRedoReportsOnceAndKeepsTheResultOnTheLibrary() async {
        let book = Book(title: "Cloud", format: .txt, filePath: "/cloud.txt", md5Hash: "cloud",
                        tmbDirectoryName: "\(UUID().uuidString).tmb")
        let audio = Book(title: "Audio", format: .audio, filePath: "/audio.wav", md5Hash: "audio",
                         tmbDirectoryName: "\(UUID().uuidString).tmb")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book, audio])
        let cloud = MaintenanceFileAccess(isDataless: { _ in true })
        var spoken: [String] = []
        let progress = library.textExtraction
        // What the app holds while it may leave the screen, and how much has been said as the hold ends.
        var holds: [String] = []
        progress.beginHold = { name in
            holds.append(name)
            return { holds.append("ended after \(spoken.count) messages") }
        }
        progress.begin("Busy", total: 8)
        await progress.redo(in: library, access: cloud) { spoken.append($0) }
        XCTAssertTrue(spoken.isEmpty)
        XCTAssertEqual(holds, [], "a press that does nothing holds nothing")
        XCTAssertEqual(progress.total, 8)
        progress.end()
        await progress.redo(in: library, access: cloud) { spoken.append($0) }
        XCTAssertEqual(spoken, ["Done. 1 book in the cloud was skipped."])
        XCTAssertEqual(holds, ["Redo Text Extraction", "ended after 1 messages"])
        XCTAssertEqual(library.textExtraction.lastRedo?.message, spoken.first)
        XCTAssertEqual(progress.current, 1)
        XCTAssertEqual(progress.total, 1)
        XCTAssertFalse(progress.isExtracting)
        XCTAssertEqual(library.library.books, [book, audio])
        XCTAssertEqual(StorageSettingsWording.extractionProgressLabel(current: 1, total: 2), "Text extraction progress: 1 of 2")
    }

    /// The question before Redo Text Extraction says that it replaces text
    /// the listener changed with Edit Text, only when there is any: on the
    /// Mac with the package, on the iPhone with the Kept Copies list.
    /// The iPhone's ends with what
    /// pauses the work.
    func testTheRedoQuestionNamesTheTextItReplaces() {
        let start = "This re-extracts the cached text of every book, which may take a while for a large library. "
        let places = "Reading positions are kept, but character offsets may shift slightly if the text changes."
        let pause = " Locking your iPhone or switching apps may pause the work until you return. If TextMouth quits, run it again. "
            + "Completed books are saved."
        let one = "The changes you made with Edit Text in 1 book are replaced by the text of the book's file. "
        let several = "The changes you made with Edit Text in 3 books are replaced by the text of the books' files. "
        let copies = "A copy of each changed text is kept in its book's package. "

        XCTAssertEqual(StorageSettingsWording.redoMessage(editedBooks: 0, isPhone: false), start + places)
        XCTAssertEqual(StorageSettingsWording.redoMessage(editedBooks: 1, isPhone: false), start + one + copies + places)
        XCTAssertEqual(StorageSettingsWording.redoMessage(editedBooks: 3, isPhone: false), start + several + copies + places)
        XCTAssertEqual(StorageSettingsWording.redoMessage(editedBooks: 0, isPhone: true), start + places + pause)
        XCTAssertEqual(
            StorageSettingsWording.redoMessage(editedBooks: 1, isPhone: true), start + one + KeptCopyWording.keeps + " " + places + pause
        )
        XCTAssertEqual(
            StorageSettingsWording.redoMessage(editedBooks: 3, isPhone: true), start + several + KeptCopyWording.keeps + " " + places + pause
        )
    }

    /// The old rows stay compact. Each sheet reads exactly what the reader
    /// uses, and the second pair stays out of the primary summary.
    func testSkipSettingsReadBothPairsByKind() {
        let store = makeSandboxedPreferences("SkipSettings")
        XCTAssertEqual(PhoneSettingsModel.skipSteps(isAudio: true, in: store).value, "15 seconds")
        PhoneDefaults.setStep(.seconds10, isAudio: true, forward: false, secondary: false, in: store)
        PhoneDefaults.setStep(.heading, isAudio: true, forward: true, secondary: true, in: store)
        XCTAssertEqual(PhoneSettingsModel.skipSteps(isAudio: true, in: store).value, "Skip backward: 10 seconds, Skip forward: 15 seconds")
        XCTAssertEqual(PhoneSettingsModel.skipSteps(isAudio: true, secondary: true, in: store),
                       PhoneSkipPair(forward: .heading, backward: .seconds30))
        XCTAssertEqual(PhoneSettingsModel.skipSteps(isAudio: false, in: store).value, "Sentence")
        XCTAssertEqual(PhoneSettingsWording.secondSkip, "Second skip")
        XCTAssertEqual(
            PhoneSettingsWording.secondSkipHelp,
            "Applies to all books of this kind. Use the skip button’s VoiceOver actions or touch and hold the button."
        )
    }

    /// The keys are the ones the phone's frame and reader read.
    func testTheKeysAreThePhonesOwn() {
        XCTAssertEqual(PhoneDefaults.textNavigationUnitKey, "phoneTextNavigationUnit")
        XCTAssertEqual(PhoneDefaults.audioNavigationUnitKey, "phoneAudioNavigationUnit")
        XCTAssertEqual(PhoneDefaults.shakeRestartsSleepTimerKey, "phoneShakeRestartsSleepTimer")
        XCTAssertEqual(PhoneDefaults.hidesSkipsFromVoiceOverKey, "phoneHidesSkipsFromVoiceOver")
        XCTAssertEqual(PhoneDefaults.bookContentHeightKey, "phoneBookContentHeight")
    }

    /// Nothing stored, the rows say the defaults the reviews gave: Sentence
    /// for a text book, 15 seconds for an audiobook; Move VoiceOver to the
    /// spoken paragraph is off, as Follow in Braille was; Shake to restart
    /// the timer is on (FR55), and Hide skip buttons from VoiceOver is off
    /// (FR54).
    func testNothingStoredSaysTheDefaults() {
        let store = makeSandboxedPreferences("PhoneSettingsDefaults")
        XCTAssertEqual(PhoneSettingsModel.textNavigationUnit(in: store), .sentence)
        XCTAssertEqual(PhoneSettingsModel.audioNavigationUnit(in: store), .seconds15)
        XCTAssertFalse(FormattedTextFollowPolicy.movesVoiceOverPreference.read(from: store))
        XCTAssertTrue(PhoneDefaults.shakeRestartsSleepTimer(in: store))
        XCTAssertFalse(PhoneDefaults.hidesSkipsFromVoiceOver(in: store))
        XCTAssertEqual(PhoneDefaults.bookContentHeight(in: store), .medium)
    }

    /// Book content height is kept by its raw value and reads back; what
    /// names no height reads as Medium (FR54).
    func testBookContentHeightIsKeptAsItIsChosen() {
        let store = makeSandboxedPreferences("PhoneSettingsDefaults")
        for height in PhoneBookContentHeight.allCases {
            PhoneDefaults.setBookContentHeight(height, in: store)
            XCTAssertEqual(PhoneDefaults.bookContentHeight(in: store), height)
        }
        XCTAssertEqual(store.string(forKey: "phoneBookContentHeight"), "tall")
        store.set("enormous", forKey: "phoneBookContentHeight")
        XCTAssertEqual(PhoneDefaults.bookContentHeight(in: store), .medium)
    }

    /// Hide skip buttons from VoiceOver is kept as a Boolean, and reads back
    /// either way.
    func testHideSkipButtonsIsKeptAsItIsSet() {
        let store = makeSandboxedPreferences("PhoneSettingsDefaults")

        PhoneDefaults.setHidesSkipsFromVoiceOver(true, in: store)
        XCTAssertTrue(PhoneDefaults.hidesSkipsFromVoiceOver(in: store))
        XCTAssertEqual(store.object(forKey: "phoneHidesSkipsFromVoiceOver") as? Bool, true)

        PhoneDefaults.setHidesSkipsFromVoiceOver(false, in: store)
        XCTAssertFalse(PhoneDefaults.hidesSkipsFromVoiceOver(in: store))
    }

    /// Shake to restart the timer is kept as a Boolean, and reads back either
    /// way: turned off, it stays off, though nothing stored reads as on.
    func testShakeToRestartIsKeptAsItIsSet() {
        let store = makeSandboxedPreferences("PhoneSettingsDefaults")

        PhoneDefaults.setShakeRestartsSleepTimer(false, in: store)
        XCTAssertFalse(PhoneDefaults.shakeRestartsSleepTimer(in: store))
        XCTAssertEqual(store.object(forKey: "phoneShakeRestartsSleepTimer") as? Bool, false)

        PhoneDefaults.setShakeRestartsSleepTimer(true, in: store)
        XCTAssertTrue(PhoneDefaults.shakeRestartsSleepTimer(in: store))
    }

    /// A choice the rows' sheets make is kept as the unit's raw value, and the
    /// row says it after.
    func testAChoiceIsKeptAndTheRowSaysIt() {
        let store = makeSandboxedPreferences("PhoneSettingsDefaults")

        PhoneDefaults.setTextNavigationUnit(.heading, in: store)
        PhoneDefaults.setAudioNavigationUnit(.seconds60, in: store)

        XCTAssertEqual(PhoneSettingsModel.textNavigationUnit(in: store), .heading)
        XCTAssertEqual(PhoneSettingsModel.audioNavigationUnit(in: store), .seconds60)
        XCTAssertEqual(store.string(forKey: "phoneTextNavigationUnit"), "Heading")
        XCTAssertEqual(store.string(forKey: "phoneAudioNavigationUnit"), "60 seconds")
    }

    /// A unit an audiobook can't move by, kept from anywhere, has the row say
    /// the audiobook's default, so the row never says a unit its sheet doesn't
    /// offer.
    func testAnAudiobookUnitTheRowDoesntOfferSaysTheDefault() {
        let store = makeSandboxedPreferences("PhoneSettingsDefaults")
        store.set("Sentence", forKey: PhoneDefaults.audioNavigationUnitKey)
        XCTAssertEqual(PhoneSettingsModel.audioNavigationUnit(in: store), .seconds15)
        store.set("Paragraph", forKey: PhoneDefaults.audioNavigationUnitKey)
        XCTAssertEqual(PhoneSettingsModel.audioNavigationUnit(in: store), .seconds15)
    }

    /// A value that names no unit has the row say the default too.
    func testAValueNamingNoUnitSaysTheDefault() {
        let store = makeSandboxedPreferences("PhoneSettingsDefaults")
        store.set("Chapter and verse", forKey: PhoneDefaults.textNavigationUnitKey)
        store.set(12, forKey: PhoneDefaults.audioNavigationUnitKey)
        XCTAssertEqual(PhoneSettingsModel.textNavigationUnit(in: store), .sentence)
        XCTAssertEqual(PhoneSettingsModel.audioNavigationUnit(in: store), .seconds15)
    }

    /// Every unit each row offers is kept and said back as itself.
    func testEveryOfferedUnitIsSaidBack() {
        let store = makeSandboxedPreferences("PhoneSettingsDefaults")
        for unit in PhoneSettingsModel.textNavigationUnits {
            PhoneDefaults.setTextNavigationUnit(unit, in: store)
            XCTAssertEqual(PhoneSettingsModel.textNavigationUnit(in: store), unit)
        }
        for unit in PhoneSettingsModel.audioNavigationUnits {
            PhoneDefaults.setAudioNavigationUnit(unit, in: store)
            XCTAssertEqual(PhoneSettingsModel.audioNavigationUnit(in: store), unit)
        }
    }

    /// Follow in Braille became Move VoiceOver to the spoken paragraph
    /// (FR78): the switch reads what Follow in Braille was left at until
    /// the person sets it, then keeps their choice under its own key, and
    /// the old key is the one the phone always used.
    func testMoveVoiceOverCarriesFollowInBraillesChoice() {
        let store = makeSandboxedPreferences("PhoneSettingsDefaults")
        let preference = FormattedTextFollowPolicy.movesVoiceOverPreference

        // Follow in Braille's own key, as the phone wrote it.
        store.set(true, forKey: "phoneFollowInBraille")
        XCTAssertTrue(preference.read(from: store), "Follow in Braille's choice was not carried")

        preference.write(false, to: store)
        XCTAssertFalse(preference.read(from: store))
        XCTAssertEqual(store.object(forKey: "movesVoiceOverToSpokenParagraph") as? Bool, false)
        XCTAssertEqual(store.object(forKey: "phoneFollowInBraille") as? Bool, true, "the old key was written")
    }

    // MARK: - The Braille Table in config.json

    /// A table config.json refuses is written empty, the file's "keep the
    /// current choice", so that it is not repaired and logged at every launch;
    /// a Mac table's value is kept as it is.
    func testConfigKeepsOnlyABrailleTableItAccepts() {
        XCTAssertEqual(PhoneDefaults.configBrailleTable(for: "no-such-table.ctb"), "")
        XCTAssertEqual(PhoneDefaults.configBrailleTable(for: ""), "")
        XCTAssertEqual(PhoneDefaults.configBrailleTable(for: "mac:fr-bfu-g2.ctb"), "mac:fr-bfu-g2.ctb")
        // Whatever it writes, reading it back changes nothing.
        for stored in ["no-such-table.ctb", "mac:fr-bfu-g2.ctb", BrailleTableCatalog.defaultTableID] {
            let written = PhoneDefaults.configBrailleTable(for: stored)
            XCTAssertEqual(BrailleTableCatalog.storableValue(written) ?? "", written, stored)
        }
    }

    /// A braille table config.json names that this platform lacks is written back as the file has it, until the table is
    /// changed on this device: the launch's save must not hand the other platform this one's choice. This runs in the iPhone's
    /// unit bundle and the Mac's alike, so the iPhone's own path (`brailleTableForConfig`, which writes an empty value for a
    /// table its bundle lacks) is tested where it runs.
    func testAFileTableThisPlatformLacksIsWrittenBackUntilTheTableIsChanged() throws {
        let theirs = "table-only-the-other-platform-has.ctb"
        let folder = try makeSandboxDirectory("PhoneBrailleHold")
        let service = makeConfigService(fileURL: folder.appendingPathComponent("config.json"))
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false,
            userDefaults: makeSandboxedPreferences("PhoneBrailleHold"), configService: service
        )
        let own = BrailleTableCatalog.defaultTableID
        var file = ConfigService.AppConfig()
        file.brailleTable = theirs

        // Applying the file takes nothing of it, and what the launch's save writes is the file's value.
        settings.applyConfigChanges(file)
        XCTAssertEqual(settings.brailleTable, own, "a table this platform lacks was taken")
        var written = ConfigService.AppConfig()
        settings.writePreferences(into: &written)
        XCTAssertEqual(written.brailleTable, theirs, "the save handed the other platform this one's table")
        settings.writePreferences(into: &written)
        XCTAssertEqual(written.brailleTable, theirs)

        // A change on this device replaces it, and stays replaced.
        settings.brailleTable = "en-us-g1.ctb"
        settings.writePreferences(into: &written)
        XCTAssertEqual(written.brailleTable, "en-us-g1.ctb")
        settings.writePreferences(into: &written)
        XCTAssertEqual(written.brailleTable, "en-us-g1.ctb")
    }
}

extension PhoneSettingsDefaultsTests {
    /// The choices have the Mac's names in its order. Exercise the file
    /// format and change the preference before reading each choice back.
    func testTitlesSectionFollowsTheDevicesOwnArticleChoice() throws {
        XCTAssertTrue(PhoneSettingsSection.allCases.contains(.titles))
        XCTAssertEqual(PhoneSettingsSection.titles.title, "Titles")
        let file = try makeSandboxDirectory("PhoneTitles").appendingPathComponent("config.json")
        let service = makeConfigService(fileURL: file)
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false,
            userDefaults: makeSandboxedPreferences("PhoneTitles"), configService: service
        )
        XCTAssertEqual(settings.leadingArticles, .partOfTitle)
        let choices = PhoneSettingsModel.leadingArticleChoices
        XCTAssertEqual(choices.map(\.id), [.partOfTitle, .ignoredWhenTyping, .ignoredWhenTypingAndSorting])
        XCTAssertEqual(choices.map(\.label), ["Part of the Title", "Ignored When Typing", "Ignored When Typing and Sorting"])

        for choice in choices {
            settings.leadingArticles = choice.id
            var config = ConfigService.AppConfig()
            settings.writePreferences(into: &config)
            try ConfigService.fileData(for: config).write(to: file)
            let stored = try ConfigService.decode(Data(contentsOf: file))
            XCTAssertEqual(stored.leadingArticles, choice.id.rawValue)
            settings.leadingArticles = choice.id == .partOfTitle ? .ignoredWhenTyping : .partOfTitle
            settings.applyConfigChanges(stored)
            XCTAssertEqual(settings.leadingArticles, choice.id)
        }
    }

    /// Each spoken value must open the corresponding choice, in the same
    /// order as on the Mac, including the two different ways to omit pictures.
    func testPictureAndStorageChoiceNamesMatchTheirValues() {
        let pictures = PictureSettingsRows.pictureReadingChoices
        XCTAssertEqual(pictures.map(\.id), [.all, .authorOnly, .none])
        XCTAssertEqual(pictures.map(\.label), ["Descriptions, including the computer's", "Author's descriptions only", "Not at all"])
        let books = SyncSpaceControls.booksOnDeviceChoices
        XCTAssertEqual(books.map(\.id), [.allBooks, .openedOrKept])
        XCTAssertEqual(books.map(\.label), ["All books", "Books you open or keep"])
    }

    /// Every list entry names its own format, even for the two encodings
    /// with an M4A extension. AudioEditorUITests checks the exported file.
    func testExportChoicesWriteTheFormatOfferedByTheSession() {
        let formats = AudioExportFormat.available(ffmpeg: nil, builtInMP3: false)
        var stored = AudioExportFormat.m4a
        let picker = ChoicePicker(
            AudioEditorWording.formatLabel, selection: Binding(get: { stored }, set: { stored = $0 }),
            values: formats, named: \.title
        )
        XCTAssertEqual(picker.choices.map(\.label), ["M4A (AAC)", "M4B Audiobook (AAC)", "Apple Lossless (M4A)", "WAV", "AIFF", "CAF"])
        XCTAssertEqual(picker.choices.map(\.id), formats)
        #if os(iOS)
        // Exercise the same action as a tap, including its write timing.
        for choice in picker.choices {
            picker.phoneRow.list.onChoose(choice.id)
            XCTAssertEqual(stored, choice.id)
            XCTAssertEqual(stored.title, choice.label)
        }
        #endif
        XCTAssertEqual(AudioExportFormat.available(ffmpeg: nil, builtInMP3: true), formats + [.mp3])
    }

    /// Following Keep and explicitly choosing Keep have different stored
    /// values. Reopening Audio Info must distinguish the two.
    func testOriginalAudioChoicesRoundTripTheBooksOverride() {
        let choices = AudioEditorPolicyChoice.allCases
        XCTAssertEqual(choices.map { AudioEditorWording.choiceTitle($0, global: .keep) },
                       ["Use the global setting (Keep)", "Keep", "Don't keep", "Keep for a number of days"])
        let stored = choices.map { $0.policyOverride(days: 9) }
        XCTAssertEqual(stored, [nil, .keep, .delete, .deleteAfter(days: 9)])
        XCTAssertEqual(stored.map(AudioEditorPolicyChoice.showing), choices)
    }

    /// A renamed preset can share another's title without selecting its chain.
    func testFilterChoicesKeepPresetIdentityAndOrder() {
        let first = PremadeFilterPreset.clearerVoice.preset
        var second = PremadeFilterPreset.removeRumble.preset
        second.name = first.name
        let choices = AudioEditorFilterSheet.presetChoices([first, second])
        XCTAssertEqual(choices.map(\.id), [first.id, second.id])
        XCTAssertEqual(choices.map(\.label), ["Clearer Voice", "Clearer Voice"])
        XCTAssertTrue(AudioEditorFilterSheet.presetChoices([]).isEmpty)
    }
}

extension PhoneSettingsDefaultsTests {
    /// A heading reachable with the Headings rotor, next to the title setting.
    func testViewsAreUnderLibraryBesideTitles() throws {
        let sections = PhoneSettingsSection.allCases
        let titles = try XCTUnwrap(sections.firstIndex(of: .titles))
        XCTAssertEqual(sections.prefix(titles).last, .library)
        XCTAssertEqual(PhoneSettingsSection.library.title, "Library")
        XCTAssertEqual(LibraryViewsSettingsWording.sectionHeader, "Views")
    }
}
