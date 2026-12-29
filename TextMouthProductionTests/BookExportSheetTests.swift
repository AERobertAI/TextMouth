import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthBase

/// The Export dialog and its command (FR05) as the user meets them: a
/// checkbox for each kind of item, labelled with its size, the first one
/// checked and taking VoiceOver's focus; a kind only in the cloud shown
/// unavailable, with the reason; the export into the folder chosen, ending
/// with one announcement; and the setting that puts an Export button in
/// the reader's toolbar, mirrored in config.json.
///
/// The tests check the words where they are made and use the accessibility
/// server to read and press the controls that SwiftUI draws itself.
/// Every export goes to a sandbox folder, never the user's Documents.
@MainActor
final class BookExportSheetTests: XCTestCase {

    // MARK: - The Dialog's Model

    /// The folder's accessible command uses its tree, never an unrelated
    /// selection. A stale menu must not open another folder under its name.
    func testFolderActionCountsDescendantsAndRefusesAReplacement() throws {
        let folder = BookFolder(name: "Reports")
        let part = BookFolder(name: "April", parentPath: folder.fullPath)
        let first = PhoneLibraryFixture.book("Receipts", in: folder.fullPath)
        let second = PhoneLibraryFixture.book("Invoices", in: part.fullPath)
        let library = PhoneLibraryFixture.model(books: [], folders: [folder, part])
        var shown: BookExportModel?
        /// Open the same action the menu and VoiceOver use.
        func offered() -> VoiceOverAction? {
            LibraryExportSupport.folderAction(for: folder, in: library, from: nil) { shown = $0 }
        }
        XCTAssertNil(offered())
        library.library.books = [second]
        XCTAssertEqual(offered()?.name, "Export…")
        library.library.books = [first, PhoneLibraryFixture.book("Elsewhere"), second]
        let action = try XCTUnwrap(offered())
        XCTAssertEqual(action.name, "Export 2 Books…")
        action.perform()
        XCTAssertEqual(shown?.books.map(\.id), [first.id, second.id])
        XCTAssertEqual(shown?.offersSharing, true)

        shown = nil
        let heard = AnnouncementCapture()
        defer { heard.stop() }
        library.library.folders = [BookFolder(name: folder.name), part]
        action.perform()
        XCTAssertNil(shown)
        XCTAssertEqual(heard.messages, [RemovalText.libraryChanged])
    }

    /// A sync during the dialog cannot substitute a different folder at
    /// the same path. The actual export stops before writing a single file.
    func testFolderExportStopsBeforeWritingIfTheFolderChanged() async throws {
        let world = try makeIntegrationWorld("Folder Export")
        let book = try world.importBook(from: writeSource(named: "Minutes.md"))
        let folder = BookFolder(name: book.folderPath)
        world.library.library.folders = [folder]
        var shown: BookExportModel?
        let action = try XCTUnwrap(LibraryExportSupport.folderAction(for: folder, in: world.library, from: nil) { shown = $0 })
        action.perform()
        let model = try XCTUnwrap(shown)
        let destination = try makeSandboxDirectory("Folder Export Destination")
        model.chooseDestination(destination)
        await model.load()
        XCTAssertTrue(model.canExport)
        world.library.library.folders = [BookFolder(name: folder.name)]
        // A destination alone doesn't switch off Share. Exercise both
        // choices and restore the test host's own preference, even if unset.
        let defaults = BookExportSharing.live.preferences
        let key = BookExportPreferences.mode.key
        let previous = defaults.object(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        for mode in [BookExportMode.share, .saveToFolder] {
            model.setMode(mode)
            XCTAssertEqual(model.mode, mode)
            let heard = AnnouncementCapture()
            defer { heard.stop() }
            let outcome = await model.export()
            XCTAssertNil(outcome)
            XCTAssertNil(model.filesToShare)
            XCTAssertEqual(model.summary, RemovalText.libraryChanged)
            XCTAssertEqual(heard.messages, [RemovalText.libraryChanged])
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    }

    /// Listing a text book gives a checkbox for each kind it holds, each
    /// labelled with its size, the reading text's as an estimate, with the
    /// first checked and Export available.
    func testListingGivesACheckboxForEachKindWithItsSize() async throws {
        let world = try makeIntegrationWorld("Export Dialog List")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md"))
        let model = BookExportModel(books: [book], destination: try makeSandboxDirectory("Export Dialog List Folder"))

        await model.load()

        let cache = MarkdownCacheService.cacheURL(for: book)
        let source = size(of: book.bookFileURL)
        let markdown = size(of: cache)
        XCTAssertEqual(model.title, "Export \(book.title)")
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.choices.map(\.label), [
            "Original file, \(source)",
            "Text as Markdown, \(markdown)",
            "Text as plain text, about \(markdown)",
            "Text as spoken audio",
        ])
        XCTAssertEqual(model.checked, [.originalFile])
        XCTAssertTrue(model.canExport)
        XCTAssertNil(model.cloudNotice)
    }

    /// Export writes the checked kinds into the folder chosen, off the main
    /// thread, announces how many items went where, and leaves the dialog
    /// nothing to say, so it closes.
    func testExportWritesTheCheckedKindsAndAnnouncesThem() async throws {
        let world = try makeIntegrationWorld("Export Dialog Export")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md"))
        let folder = try makeSandboxDirectory("Export Dialog Export Folder")
        let model = BookExportModel(books: [book], library: world.library, destination: folder)
        await model.load()
        model.setChecked(true, for: .markdown)
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        let exported = await model.export()
        let outcome = try XCTUnwrap(exported)

        XCTAssertEqual(outcome.exported.count, 2)
        XCTAssertTrue(BookExportModel.didEverything(outcome))
        XCTAssertNil(model.summary)
        XCTAssertEqual(model.phase, .finished(outcome))
        XCTAssertEqual(announcements.messages, ["Exported 2 items to \(BookExportWording.folderName(of: folder))."])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    /// A kind only in the cloud is unavailable, saying so in its label and
    /// in the line below the checkboxes; an export of the rest keeps its
    /// words in the dialog, the refusal included.
    func testAKindInTheCloudIsUnavailableAndNamed() async throws {
        let world = try makeIntegrationWorld("Export Dialog Cloud")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md"))
        let cache = MarkdownCacheService.cacheURL(for: book).standardizedFileURL.path
        let cloud = MaintenanceFileAccess(
            isDataless: { $0.standardizedFileURL.path == cache },
            refusesRead: { $0.standardizedFileURL.path == cache }
        )
        let folder = try makeSandboxDirectory("Export Dialog Cloud Folder")
        let model = BookExportModel(books: [book], destination: folder, access: cloud)
        await model.load()
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        XCTAssertEqual(model.choices.map(\.isAvailable), [true, false, false, false])
        XCTAssertEqual(
            model.choices.dropFirst().map(\.label),
            ["Text as Markdown, in the cloud", "Text as plain text, in the cloud", "Text as spoken audio, in the cloud"]
        )
        let refusal = LibraryCloudWording.notDownloaded(titles: [book.title])
        XCTAssertEqual(model.cloudNotice, refusal)

        model.setChecked(true, for: .markdown)
        let exported = await model.export()
        let outcome = try XCTUnwrap(exported)

        XCTAssertEqual(outcome.exported.count, 1)
        XCTAssertFalse(BookExportModel.didEverything(outcome))
        let words = "Exported 1 item to \(BookExportWording.folderName(of: folder)). \(refusal)"
        XCTAssertEqual(model.summary, words)
        XCTAssertEqual(announcements.messages, [words])
    }

    /// Where a text book's own file is gone, the dialog offers its text and
    /// says why there is no Original file; with several books, the checkbox's
    /// count of them says it (FR115). An audiobook's audio is its file (B187).
    func testABookWhoseFileIsGoneSaysSo() async throws {
        let world = try makeIntegrationWorld("Export Dialog Gone")
        let gone = try world.importBook(from: writeSource(named: "Harbour Pilots.md"))
        let whole = try world.importBook(from: writeSource(named: "Lock Keeper.md"))
        try FileManager.default.removeItem(at: gone.bookFileURL)
        let folder = try makeSandboxDirectory("Export Dialog Gone Folder")

        let alone = BookExportModel(books: [gone], destination: folder)
        await alone.load()
        XCTAssertEqual(alone.choices.map(\.kind), [.markdown, .plainText, .spokenAudio])
        XCTAssertEqual(alone.cloudNotice, SavedTextWording.fileIsNotHere())

        let both = BookExportModel(books: [gone, whole], destination: folder)
        await both.load()
        XCTAssertNil(both.cloudNotice)

        let audiobook = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1])
        try FileManager.default.removeItem(at: audiobook.bookFileURL)
        let silent = BookExportModel(books: [audiobook], destination: folder)
        await silent.load()
        XCTAssertEqual(silent.choices, [])
        XCTAssertEqual(silent.cloudNotice, SavedTextWording.fileIsNotHere())
    }

    /// With several books, each checkbox counts the books holding its kind,
    /// and the dialog counts the books in its title.
    func testSeveralBooksAreCountedPerKind() async throws {
        let world = try makeIntegrationWorld("Export Dialog Several")
        let audiobook = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1])
        let textBook = try world.importBook(from: writeSource(named: "Lock Keeper.md"))
        let model = BookExportModel(
            books: [audiobook, textBook],
            destination: try makeSandboxDirectory("Export Dialog Several Folder")
        )

        await model.load()

        XCTAssertEqual(model.title, "Export 2 Books")
        XCTAssertEqual(model.choices.map(\.kind), [.audio, .headings, .originalFile, .markdown, .plainText])
        // Each copied kind says its size after its count; the headings (FMT24),
        // written in the format chosen, say none.
        let copied = model.choices.filter { $0.kind != .headings }
        XCTAssertTrue(copied.allSatisfy { $0.label.contains(", 1 book, ") }, "\(copied.map(\.label))")
        let headings = try XCTUnwrap(model.choices.first { $0.kind == .headings })
        XCTAssertEqual(model.label(for: headings), "Headings as CUE sheet, 1 book")
        XCTAssertEqual(model.checked, [.audio])
    }

    /// A folder inside TextMouth's data directory is refused, saying why,
    /// and nothing is written there.
    func testAFolderInsideTheLibraryIsRefused() async throws {
        let world = try makeIntegrationWorld("Export Dialog Inside Library")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md"))
        let inside = TextMouthPaths.root.appendingPathComponent("Exports \(UUID().uuidString)", isDirectory: true)
        let model = BookExportModel(books: [book], destination: inside)
        await model.load()
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        let outcome = await model.export()

        XCTAssertNil(outcome)
        XCTAssertEqual(model.summary, BookExportWording.destinationInLibrary)
        XCTAssertEqual(announcements.messages, [BookExportWording.destinationInLibrary])
        XCTAssertFalse(FileManager.default.fileExists(atPath: inside.path), "the export wrote into the library")
        XCTAssertTrue(BookExportModel.isInsideDataDirectory(TextMouthPaths.root))
        XCTAssertFalse(BookExportModel.isInsideDataDirectory(try makeSandboxDirectory("Export Dialog Outside")))
    }

    /// An export holds the books it reads in use from the moment it starts
    /// until it ends (REV11 F1), so the feed engine's rules leave an episode
    /// or article being exported for their next pass
    /// (`LibraryViewModel.feedBooksInUse`). Two exports of one book count
    /// apart: the book stays in use until both have ended.
    func testAnExportHoldsItsBooksInUseUntilItEnds() async throws {
        let world = try makeIntegrationWorld("Export Dialog In Use")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md"))
        let gate = WorkGate()
        addTeardownBlock { gate.release() }
        let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { _ in
            gate.pass()
            return false
        })
        let folder = try makeSandboxDirectory("Export Dialog In Use Folder")
        let model = BookExportModel(books: [book], library: world.library, destination: folder, access: access)
        await model.load()
        XCTAssertFalse(BookExportModel.booksBeingExported.contains(book.id), "listing the books held them")

        gate.arm()
        let export = Task { await model.export() }
        await waitFor("the export reads its first file") { gate.wasReached }
        XCTAssertTrue(BookExportModel.booksBeingExported.contains(book.id))
        XCTAssertTrue(world.library.feedBooksInUse.contains(book.id))
        gate.release()
        let outcome = await export.value
        XCTAssertEqual(outcome?.exported.count, 1)
        XCTAssertFalse(BookExportModel.booksBeingExported.contains(book.id), "an export that ended still holds its book")
        XCTAssertFalse(world.library.feedBooksInUse.contains(book.id))

        let other = UUID()
        BookExportModel.noteExportStarted([book.id])
        BookExportModel.noteExportStarted([book.id, other])
        BookExportModel.noteExportEnded([book.id])
        XCTAssertEqual(BookExportModel.booksBeingExported.intersection([book.id, other]), [book.id, other])
        BookExportModel.noteExportEnded([book.id, other])
        XCTAssertEqual(BookExportModel.booksBeingExported.intersection([book.id, other]), [])
    }

    /// With nothing checked, Export is unavailable and exports nothing.
    func testNothingIsExportedWithNothingChecked() async throws {
        let world = try makeIntegrationWorld("Export Dialog Unchecked")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md"))
        let model = BookExportModel(books: [book], destination: try makeSandboxDirectory("Export Dialog Unchecked Folder"))
        await model.load()

        model.setChecked(false, for: .originalFile)

        XCTAssertFalse(model.canExport)
        let outcome = await model.export()
        XCTAssertNil(outcome, "Export ran with nothing checked")
    }

    // MARK: - The Dialog as Drawn

    /// The dialog draws a checkbox for each kind, the first checked and the
    /// one VoiceOver's focus moves to, and a kind only in the cloud
    /// unavailable.
    func testTheDialogDrawsACheckboxPerKindTheFirstTakingFocus() throws {
        let world = try makeIntegrationWorld("Export Dialog Drawn")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md"))
        let cache = MarkdownCacheService.cacheURL(for: book).standardizedFileURL.path
        let cloud = MaintenanceFileAccess(isDataless: { $0.standardizedFileURL.path == cache })
        let model = BookExportModel(
            books: [book],
            destination: try makeSandboxDirectory("Export Dialog Drawn Folder"),
            access: cloud
        )

        withHostedView(BookExportSheet(model: model, close: {}), until: { self.checkboxes(in: $0).count == 4 }) { hostingView in
            let boxes = checkboxes(in: hostingView)
            XCTAssertEqual(boxes.count, 4, "one checkbox per kind")
            XCTAssertEqual(boxes.map { $0.state == .on }, [true, false, false, false])
            XCTAssertEqual(boxes.map(\.isEnabled), [true, false, false, false], "the kinds in the cloud are unavailable")
            XCTAssertEqual(
                descendants(of: hostingView, as: VoiceOverFocusTriggerView.self).count,
                1,
                "VoiceOver's focus is asked for once, for the first checkbox"
            )
        }
    }

    /// Choose a format and press the option through the same controls
    /// VoiceOver finds. The changed file count must reach both the checkbox
    /// and the export request, and Cancel must leave the folder empty.
    func testTheAudioMenuAndJoinCheckboxChangeTheExport() throws {
        try skipUnlessMenusMayOpen()
        let world = try makeIntegrationWorld("Export audio controls")
        let book = try world.makeSilentAudioBook(title: "Interviews", trackDurations: [1, 2])
        let folder = try makeSandboxDirectory("Export audio controls destination")
        let model = BookExportModel(books: [book], destination: folder)
        var closed = false
        let sheet = BookExportSheet(model: model, close: { closed = true })
        let menu = "Convert audio to"
        let join = "Join the tracks into one file"
        try withHostedView(sheet, until: { self.clientPopUps(in: $0).contains { $0.label == menu } }) { view in
            let picker = try XCTUnwrap(clientPopUps(in: view).first { $0.label == menu })
            XCTAssertEqual(picker.titleOfSelectedItem, "Unchanged")
            XCTAssertFalse(checkboxes(in: view).contains { $0.label == join })
            let choice = try XCTUnwrap(picker.itemTitles.firstIndex(of: "FLAC"))
            picker.menu?.performActionForItem(at: choice)

            XCTAssertTrue(waitUntil(timeout: 5) {
                view.layoutSubtreeIfNeeded()
                return self.checkboxes(in: view).contains { $0.label == join && $0.state == .on }
            })
            XCTAssertEqual(clientPopUps(in: view).first { $0.label == menu }?.titleOfSelectedItem, "FLAC")
            let box = try XCTUnwrap(checkboxes(in: view).first { $0.label == join })
            box.performClick(nil)
            XCTAssertTrue(waitUntil(timeout: 5) {
                view.layoutSubtreeIfNeeded()
                let boxes = self.checkboxes(in: view)
                return boxes.contains { $0.label == join && $0.state == .off }
                    && boxes.contains { $0.label == "Audio as FLAC, 2 files" && $0.state == .on }
            })
            XCTAssertEqual(model.conversions[.audio], .audio(AudioExportConversion(format: .flac, joinsTracks: false)))
            try pressButton(named: "Cancel", in: view)
            XCTAssertTrue(waitUntil(timeout: 5) { closed })
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// Every word the dialog shows and speaks.
    func testTheDialogsWords() {
        XCTAssertEqual(BookExportWording.title(bookTitles: ["Emma"]), "Export Emma")
        XCTAssertEqual(BookExportWording.title(bookTitles: ["Emma", "Persuasion"]), "Export 2 Books")
        XCTAssertEqual(BookExportWording.commandTitle, "Export…")
        XCTAssertEqual(BookExportWording.commandTitle(count: 1), "Export…")
        XCTAssertEqual(BookExportWording.commandTitle(count: 3), "Export 3 Books…")
        XCTAssertEqual(
            BookExportKind.allCases.map(BookExportWording.name(of:)),
            [
                "Audio", "Headings", "Bookmarks", "Original file", "Text as Markdown", "Text as plain text", "Text as spoken audio",
                "Original recording", "Original audio (before edits)", "Transcript",
            ]
        )
        XCTAssertEqual(Set(BookExportKind.allCases.map(BookExportWording.hint(for:))).count, BookExportKind.allCases.count)
        XCTAssertEqual(BookExportWording.destination(folderName: "Documents"), "Export to: Documents")
        XCTAssertEqual(BookExportWording.progress(done: 3, total: 40), "Exporting 3 of 40 items…")
        XCTAssertEqual(BookExportWording.progress(done: 0, total: 0), "Exporting…")
        let megabyte = ByteCountFormatter.string(fromByteCount: 1_200_000, countStyle: .file)
        XCTAssertEqual(
            BookExportWording.choiceLabel(kind: .audio, bookCount: 1, availableItemCount: 1, fileCount: 12, byteCount: 1_200_000, inCloudCount: 0),
            "Audio, 12 files, \(megabyte)"
        )
        XCTAssertEqual(
            BookExportWording.choiceLabel(kind: .audio, bookCount: 3, availableItemCount: 2, fileCount: 30, byteCount: 1_200_000, inCloudCount: 1),
            "Audio, 2 books, \(megabyte), 1 book in the cloud"
        )
        XCTAssertEqual(
            BookExportWording.choiceLabel(kind: .markdown, bookCount: 1, availableItemCount: 0, fileCount: 0, byteCount: 0, inCloudCount: 1),
            "Text as Markdown, in the cloud"
        )
    }

    // MARK: - The Reader Toolbar's Setting

    /// The reader toolbar's Export button is off until it is turned on.
    /// Turning it on in Playback settings announces the change, so open
    /// readers show the button, and saves it to config.json; an edit of
    /// config.json turning it off reaches the setting and is announced too.
    func testTheToolbarSettingFollowsSettingsAndConfigJSON() throws {
        let defaults = try isolatedDefaults()
        let url = try makeConfigFileURL()
        let service = makeConfigService(fileURL: url)
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: false,
            userDefaults: defaults,
            configService: service
        )
        var announced = 0
        let subscription = settings.objectWillChange.sink { announced += 1 }
        defer { subscription.cancel() }

        XCTAssertFalse(settings.showExportInReaderToolbar, "the button is off until it is turned on")
        settings.showExportInReaderToolbar = true
        service.flushScheduledSave()

        XCTAssertGreaterThan(announced, 0, "turning it on announced nothing")
        XCTAssertEqual(defaults.object(forKey: BookExportPreferences.showInReaderToolbar.key) as? Bool, true)
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertEqual(saved?["showExportInReaderToolbar"] as? Bool, true)

        let before = announced
        var edit = service.config
        edit.showExportInReaderToolbar = false
        settings.applyConfigChanges(edit)

        XCTAssertFalse(settings.showExportInReaderToolbar)
        XCTAssertGreaterThan(announced, before, "the edit of config.json announced nothing")
    }

    /// With the setting on, a reader window's toolbar holds one more item,
    /// the Export button; with it off, it holds none. The toolbar is drawn
    /// as SwiftUI draws a window's, in AppKit's toolbar, beside an item of
    /// the reader's own that is always there.
    func testTheReaderToolbarShowsExportOnlyWhileTheSettingIsOn() throws {
        let world = try makeIntegrationWorld("Export Toolbar")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md"))
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        let content = Text("Reader")
            .toolbar { ToolbarItem { Button("Where Am I?") {} } }
            .modifier(ReaderBookCommandsSupport(viewModel: reader, exportModel: .constant(nil), transcription: TranscriptionPresenter()))

        let host = ToolbarHost(content)
        defer { host.close() }
        guard host.waitForToolbar(self) else {
            throw XCTSkip("This macOS draws no toolbar for a hosted SwiftUI view")
        }
        let withoutExport = host.itemCount

        world.settings.showExportInReaderToolbar = true
        XCTAssertTrue(waitUntil { host.itemCount == withoutExport + 1 }, "the button did not show")

        world.settings.showExportInReaderToolbar = false
        XCTAssertTrue(waitUntil { host.itemCount == withoutExport }, "the button did not go")
        XCTAssertEqual(BookExportWording.toolbarLabel, "Export this book")
        XCTAssertEqual(BookExportWording.settingTitle, "Show Export in the reader toolbar")
    }

    // MARK: - File > Export… Without a Window to Take It

    /// File > Export… goes to the Library window or the book's window in
    /// front, or the window a sheet in front belongs to; with another window
    /// in front, such as Settings, or none, it says why instead: that no
    /// Library window or book is open, or, when one is open behind, to
    /// switch to it.
    func testExportSaysWhyWhenNoLibraryOrBookWindowIsInFront() {
        let settings = makeWindow()
        let library = makeWindow()
        let reader = makeWindow()
        defer { [settings, library, reader].forEach { $0.close() } }

        XCTAssertEqual(
            ExportCommandRouting.refusal(keyWindow: settings, libraryWindows: [], readerWindows: []),
            BookExportWording.noWindowOpen
        )
        XCTAssertEqual(
            ExportCommandRouting.refusal(keyWindow: nil, libraryWindows: [], readerWindows: []),
            BookExportWording.noWindowOpen
        )
        XCTAssertEqual(
            ExportCommandRouting.refusal(keyWindow: settings, libraryWindows: [library], readerWindows: []),
            BookExportWording.noWindowInFront
        )
        XCTAssertEqual(
            ExportCommandRouting.refusal(keyWindow: nil, libraryWindows: [], readerWindows: [reader]),
            BookExportWording.noWindowInFront
        )
        XCTAssertNil(ExportCommandRouting.refusal(keyWindow: library, libraryWindows: [library], readerWindows: [reader]))
        XCTAssertNil(ExportCommandRouting.refusal(keyWindow: reader, libraryWindows: [library], readerWindows: [reader]))
        XCTAssertEqual(BookExportWording.noWindowOpen, "No Library window or book is open, so there is nothing to export.")
    }

    /// The command announces why it cannot export and posts nothing; taken
    /// by a window in front, it posts the export command and announces
    /// nothing. A window closed but kept, as SwiftUI keeps closed windows,
    /// counts as none.
    func testExportFromTheMenuPostsOrSaysWhy() {
        let settings = makeWindow()
        let library = makeWindow()
        defer { [settings, library].forEach { $0.close() } }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        var posted = 0

        ExportCommandRouting.perform(keyWindow: settings, libraryWindows: [], readerWindows: [], post: { posted += 1 })
        XCTAssertEqual(announcements.messages, [BookExportWording.noWindowOpen])
        XCTAssertEqual(posted, 0, "the command was posted with no window to take it")

        ExportCommandRouting.perform(keyWindow: library, libraryWindows: [library], readerWindows: [], post: { posted += 1 })
        XCTAssertEqual(posted, 1, "the command was not posted")
        XCTAssertEqual(announcements.messages.count, 1, "an export taken was announced as refused")

        XCTAssertEqual(ExportCommandRouting.openWindows([library]), [], "a window never shown counted as open")
    }

    // MARK: - Fixtures

    /// Two chapters, as a Markdown book with chapter markers holds them.
    private static let twoChapters = """
    <!-- chapter: First -->
    # First

    One two three.

    <!-- chapter: Second -->
    # Second

    Four five.
    """

    /// Writes the two-chapter book as a file named `name` in a sandbox
    /// folder of its own, for an import to read.
    private func writeSource(named name: String) throws -> URL {
        let file = try makeSandboxDirectory("Export Dialog Source").appendingPathComponent(name)
        try Data(Self.twoChapters.utf8).write(to: file)
        return file
    }

    /// A window never shown, standing for one of the app's windows: kept
    /// alive after it closes, so a test's closing it releases nothing early.
    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        return window
    }

    /// The size of the file at `url` as the dialog words it.
    private func size(of url: URL) -> String {
        ByteCountFormatter.string(fromByteCount: FileStamp(of: url)?.byteCount ?? -1, countStyle: .file)
    }

    /// SwiftUI's checkboxes inside `view`, in order, as VoiceOver finds
    /// them (`feedCheckboxes(in:)`).
    private func checkboxes(in view: NSView) -> [ClientButton] {
        feedCheckboxes(in: view)
    }
}

// MARK: - Test Support

/// A SwiftUI view hosted in an offscreen window whose toolbar SwiftUI
/// draws, as it draws a window's toolbar in the app.
@MainActor
private final class ToolbarHost {
    /// The window, never shown.
    let window: NSWindow

    init<Content: View>(_ content: Content) {
        let hostingView = NSHostingView(rootView: content)
        hostingView.sceneBridgingOptions = [.toolbars]
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = "Hosted toolbar"
        window.contentView = hostingView
    }

    /// Whether SwiftUI gave the window a toolbar within a few seconds.
    func waitForToolbar(_ test: XCTestCase) -> Bool {
        test.waitUntil(timeout: 5) {
            window.contentView?.layoutSubtreeIfNeeded()
            return window.toolbar != nil
        }
    }

    /// How many items the toolbar holds now.
    var itemCount: Int {
        window.contentView?.layoutSubtreeIfNeeded()
        return window.toolbar?.items.count ?? 0
    }

    /// Closes the window.
    func close() {
        window.close()
    }
}

