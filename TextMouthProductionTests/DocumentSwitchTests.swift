import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// "Read headers and footers", "Read slide numbers" (DR16) and "Read comments" (DR15), the switches
/// under Documents in Settings: how they are kept and mirrored in
/// config.json, how a document added after them is read, how the library's
/// follow them, and what becomes of the places in those. At their defaults
/// no document is read again or reads otherwise than it did.
///
/// The pass that reads the library's books again is the Spreadsheets
/// switch's too, whose tests (`SpreadsheetSwitchTests`) try what stops it:
/// damaged files, an edit begun meanwhile, a switch turned back.
@MainActor
final class DocumentSwitchTests: CloudMaintenanceTestCase {

    // MARK: - The Document

    /// A rich text document of two sections, each with a header of its own
    /// and the same sentence, and with a comment on its last words.
    private static let report = Data(#"""
    {\rtf1\ansi\sectd{\header\pard\plain Harbour Report\par}
    \pard\plain\outlinelevel0 Quays\par
    \pard\plain Barges wait here until the lock opens.\par
    \sect\sectd{\header\pard\plain Tide Report\par}
    \pard\plain\outlinelevel0 Tides\par
    \pard\plain Barges wait here until the lock opens.\par
    \pard\plain Nobody waits twice for one tide{\cs15{\*\atnid OB}{\*\atnauthor Oda Brandt}\chatn
    {\*\annotation\pard\plain Check the table.}}.\par}
    """#.utf8)

    /// What it reads as, each way, written out by hand.
    private static func text(_ reading: MarginReading) -> String {
        var lines = ["Quays", "Barges wait here until the lock opens."]
        if reading.readsHeadersAndFooters { lines = ["Header: Harbour Report"] + lines + ["Header: Tide Report"] }
        lines += ["Tides", "Barges wait here until the lock opens.", "Nobody waits twice for one tide."]
        if reading.readsComments { lines.append("Comment by Oda Brandt: Check the table.") }
        return lines.joined(separator: "\n\n")
    }

    /// The same text with its headings, for places to be saved in.
    private func content(_ reading: MarginReading) throws -> DocumentContent {
        let text = Self.text(reading)
        let headings = try ["Quays", "Tides"].map { name in
            Heading(level: 1, text: name, chapterIndex: 0, characterOffset: try Phrase.offset(of: name, in: text))
        }
        return DocumentContent(title: "Report", author: "", chapters: [Chapter(title: "Report", text: text, headings: headings)])
    }

    /// The document as a book of the library, recorded as read in `reading`,
    /// nil as every document was before the switches.
    private func makeReport(_ name: String, reading: MarginReading? = nil) throws -> Book {
        var book = try makePackagedFile(name, format: .rtf, fileExtension: "rtf") { try Self.report.write(to: $0) }
        book.marginReading = reading
        return try commitCache(of: book)
    }

    /// The slides sample as a book of the library.
    private func makeDeck() throws -> Book {
        let sample = try copyOfFormatSample("pptx/harbour.pptx")
        return try commitCache(of: makePackagedFile("Deck", format: .slides, fileExtension: "pptx") {
            try FileManager.default.copyItem(at: sample, to: $0)
        })
    }

    // MARK: - Following the Switches

    /// Asserts that `book` reads as `reading` says, in its content.md, and
    /// that its row in `model` records it.
    private func assertReads(
        _ book: Book, in model: LibraryViewModel, _ reading: MarginReading, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let row = try XCTUnwrap(model.bookByID(book.id), file: file, line: line)
        XCTAssertEqual(row.marginReading ?? .neither, reading, row.title, file: file, line: line)
        let texts = try MarkdownCacheService.loadFromCache(for: row).chapters.map(\.text)
        XCTAssertEqual(texts, [Self.text(reading)], row.title, file: file, line: line)
    }

    /// Turns the switches in `store` to `reading`.
    private func turn(_ store: UserDefaults, to reading: MarginReading) {
        DocumentPreferences.readsHeadersAndFooters.write(reading.readsHeadersAndFooters, to: store)
        DocumentPreferences.readsComments.write(reading.readsComments, to: store)
        DocumentPreferences.readsSlideNumbers.write(!reading.skipsSlideNumbers, to: store)
    }

    /// Has the library of `model` follow the switches in `store`, first
    /// turned to `reading` unless that is nil, and returns what VoiceOver was
    /// told by the time it had.
    private func follow(
        _ store: UserDefaults, turnedTo reading: MarginReading? = nil, in model: LibraryViewModel, atLaunch: Bool = false,
        access: MaintenanceFileAccess = .live
    ) async -> [String] {
        if let reading { turn(store, to: reading) }
        let heard = await recordingAnnouncementsWhileAwaiting {
            model.followDocumentSwitches(in: store, atLaunch: atLaunch, access: access)
            await model.documentSwitchesPass?.value
        }
        return heard.announcements.map(\.message)
    }

    /// How often the debug log says that `book` was read again for its margins.
    private func timesReadAgain(_ book: Book) -> Int {
        logLineCount("\(LibraryViewModel.marginReadingChangedLogTag): \(book.title)")
    }

    /// The process's own preferences, where the switches, and how far the
    /// library followed them, are put back when the test ends.
    private func preservedPreferences() -> UserDefaults {
        preservePreferences(MarginReading.switches.map(\.key) + [DocumentPreferences.progress.key])
        return TextMouthRuntime.current.preferences
    }

    // MARK: - The Settings

    /// Only slide numbers start on. Turning a switch in
    /// Settings publishes the change and saves it to config.json; an edit of
    /// config.json that turns it off reaches the setting, and one that
    /// doesn't name it changes nothing.
    func testTheSwitchesAreOffUntilTurnedOnAndFollowConfigJSON() throws {
        let store = makeSandboxedPreferences("document-switches")
        let url = try makeConfigFileURL()
        let service = makeConfigService(fileURL: url)
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: store, configService: service
        )
        var published = 0
        let subscription = settings.objectWillChange.sink { published += 1 }
        defer { subscription.cancel() }

        XCTAssertEqual(MarginReading.chosen(in: store), .neither, "a switch is on before anyone turned it on")
        XCTAssertFalse(settings.readsHeadersAndFooters)
        XCTAssertFalse(settings.readsDocumentComments)
        XCTAssertTrue(settings.readsSlideNumbers)

        settings.readsHeadersAndFooters = true
        XCTAssertEqual(MarginReading.chosen(in: store), .headersAndFooters)
        XCTAssertGreaterThan(published, 0, "turning it on published nothing")
        settings.readsDocumentComments = true
        XCTAssertEqual(MarginReading.chosen(in: store), .both)
        settings.readsSlideNumbers = false
        XCTAssertEqual(MarginReading.chosen(in: store), .bothWithoutNumbers)
        service.flushScheduledSave()
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertEqual(saved?["readsHeadersAndFooters"] as? Bool, true)
        XCTAssertEqual(saved?["readsDocumentComments"] as? Bool, true)
        XCTAssertEqual(saved?["readsSlideNumbers"] as? Bool, false)

        settings.applyConfigChanges(try JSONDecoder().decode(ConfigService.AppConfig.self, from: Data("{}".utf8)))
        XCTAssertEqual(MarginReading.chosen(in: store), .bothWithoutNumbers, "a config.json without them changed the reading")
        var edit = service.config
        edit.readsHeadersAndFooters = false
        edit.readsSlideNumbers = true
        settings.applyConfigChanges(edit)
        XCTAssertFalse(settings.readsHeadersAndFooters)
        XCTAssertTrue(settings.readsDocumentComments)
        XCTAssertTrue(settings.readsSlideNumbers)
    }

    /// The Playback settings hold a checkbox for each switch, with its
    /// value and what it does as its hint, headers before comments, and a
    /// press turns on that switch alone. Hosted in a frame of its own fixed
    /// size, tall enough for every section.
    func testThePlaybackSettingsHaveACheckboxForEachSwitch() throws {
        let store = makeSandboxedPreferences("document-checkboxes")
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: store
        )
        let size = NSSize(width: 600, height: 3600)
        let labels = [DocumentWording.readsHeadersAndFooters, DocumentWording.readsComments, DocumentWording.readsSlideNumbers]
        /// The Documents controls, in accessibility order.
        func checkboxes(in view: NSView) -> [AccessibleControl] {
            accessibleControls(in: view).filter { $0.role == .checkBox && labels.contains($0.label) }
        }
        /// The states reported by the controls themselves.
        func areOn(in view: NSView) -> [Bool?] {
            checkboxes(in: view).map { ($0.element.accessibilityValue() as? NSNumber)?.boolValue }
        }
        try withHostedView(
            PlaybackSettingsView().environmentObject(settings)
                .environmentObject(SoundEffectService(preferences: makeSandboxedPreferences("document-tab-sounds"), player: SilentSoundEffectPlayer()))
                .frame(width: size.width, height: size.height),
            size: size,
            until: { checkboxes(in: $0).count == labels.count }
        ) { hostingView in
            let found = checkboxes(in: hostingView)
            XCTAssertEqual(found.map(\.label), ["Read headers and footers", "Read comments", "Read slide numbers"])
            XCTAssertEqual(found.map(\.hint), [
                DocumentWording.readsHeadersAndFootersHint, DocumentWording.readsCommentsHint, DocumentWording.readsSlideNumbersHint
            ])
            XCTAssertEqual(areOn(in: hostingView), [false, false, true])

            /// Look up the control afresh after each redraw.
            @MainActor
            func press(_ label: String, expecting reading: MarginReading) throws {
                let control = try XCTUnwrap(checkboxes(in: hostingView).first { $0.label == label })
                XCTAssertTrue(control.element.accessibilityPerformPress(), label)
                XCTAssertTrue(waitUntil { MarginReading.chosen(in: store) == reading }, label)
                let expected: [Bool?] = [reading.readsHeadersAndFooters, reading.readsComments, !reading.skipsSlideNumbers]
                XCTAssertTrue(waitUntil { areOn(in: hostingView) == expected }, label)
            }
            try press(DocumentWording.readsComments, expecting: .comments)
            try press(DocumentWording.readsHeadersAndFooters, expecting: .both)
            try press(DocumentWording.readsSlideNumbers, expecting: .bothWithoutNumbers)
        }
    }

    /// How far the library has followed the switches is kept, read back, and
    /// taken for the start when it can't be read. It is this device's state,
    /// so config.json never carries it.
    func testHowFarTheLibraryFollowedIsKeptOnThisDeviceOnly() {
        let store = makeSandboxedPreferences("document-progress")
        let start = ReadingProgress<MarginReading>(reading: .neither)
        XCTAssertEqual(DocumentPreferences.progress.read(from: store), start)
        let progress = ReadingProgress<MarginReading>(reading: .comments, waiting: [UUID(), UUID()])
        DocumentPreferences.progress.write(progress, to: store)
        XCTAssertEqual(DocumentPreferences.progress.read(from: store), progress)
        store.set(["reading": "aLaterReading"], forKey: DocumentPreferences.progress.key)
        XCTAssertEqual(DocumentPreferences.progress.read(from: store), start)
        XCTAssertTrue(ConfigService.AppConfig.Portability.localStoreKeys.contains(DocumentPreferences.progress.key))
    }

    /// The outcome names only what happened, and says nothing of nothing.
    func testTheOutcomeSaysOnlyWhatHappened() {
        inEnglish {
            XCTAssertNil(DocumentWording.outcome(changed: 0, kept: 0, waiting: 0))
            XCTAssertEqual(
                DocumentWording.outcome(changed: 1, kept: 0, waiting: 2),
                "TextMouth has read 1 document again. "
                    + "2 documents couldn't be read now. The next time TextMouth opens, it will try again."
            )
            XCTAssertEqual(
                DocumentWording.outcome(changed: 0, kept: 1, waiting: 0),
                "1 document stays as it was, because you edited its text or it has a password."
            )
        }
    }

    // MARK: - A Document Added Now

    /// A document added now is read as the switches say, and records it; a
    /// book of a format without margins records nothing. With both off,
    /// nothing is recorded and the text is what it always was.
    func testADocumentIsAddedAsTheSwitchesSay() throws {
        let store = preservedPreferences()
        for reading in MarginReading.allCases where !reading.skipsSlideNumbers {
            turn(store, to: reading)
            let report = try importedForTest(makeSheetFile(named: "Report.rtf", Self.report)).book
            let notes = try importedForTest(makeSheetFile(named: "Report Notes.md", Data("Barges wait here.\n".utf8))).book

            XCTAssertEqual(try openedContent(of: report).chapters.map(\.text), [Self.text(reading)])
            XCTAssertEqual(report.marginReading, reading == .neither ? nil : reading)
            XCTAssertEqual(try BookInfo.load(from: report.tmbDirectory).metadata.marginReading, report.marginReading)
            XCTAssertNil(notes.marginReading, "a book without margins records how they were read")
        }
    }

    /// Each book records only the choices its format supports. The switch
    /// for slide numbers does not change a Word document.
    func testEachFormatFollowsTheSwitchesForWhatItHas() {
        let store = makeSandboxedPreferences("document-formats")
        turn(store, to: .both)
        for format in [BookFormat.docx, .doc, .odt, .wordml, .rtf, .rtfd, .iworkPages] {
            XCTAssertEqual(DocumentPreferences.marginReading(ofNew: format, in: store), .both, format.rawValue)
        }
        XCTAssertEqual(DocumentPreferences.marginReading(ofNew: .slides, in: store), .headersAndFooters)
        XCTAssertEqual(DocumentPreferences.marginReading(ofNew: .spreadsheet, in: store), .headersAndFooters)
        for format in [BookFormat.pdf, .epub, .html, .markdown, .txt, .csv, .iworkKeynote, .iworkNumbers, .picture, .braille] {
            XCTAssertNil(DocumentPreferences.marginReading(ofNew: format, in: store), format.rawValue)
        }
        turn(store, to: .comments)
        XCTAssertNil(DocumentPreferences.marginReading(ofNew: .slides, in: store))
        XCTAssertNil(DocumentPreferences.marginReading(ofNew: .spreadsheet, in: store))
        turn(store, to: .bothWithoutNumbers)
        XCTAssertEqual(DocumentPreferences.marginReading(ofNew: .slides, in: store), .headersWithoutNumbers)
        XCTAssertEqual(DocumentPreferences.marginReading(ofNew: .iworkKeynote, in: store), .skipSlideNumbers)
        XCTAssertEqual(DocumentPreferences.marginReading(ofNew: .docx, in: store), .both)
    }

    // MARK: - The Documents of the Library

    /// A change to numbering alone rewrites only presentations. Restoring
    /// the original setting restores every byte, page markers included.
    func testOnlyTheDeckFollowsSlideNumberChanges() async throws {
        let store = makeSandboxedPreferences("slide-numbers")
        let report = try makeReport("Quays"), deck = try makeDeck()
        let model = makeModel(with: [report, deck])
        let file = MarkdownCacheService.cacheURL(for: deck)
        let numbered = try Data(contentsOf: file)
        _ = await follow(store, turnedTo: .skipSlideNumbers, in: model)
        XCTAssertNotEqual(try Data(contentsOf: file), numbered)
        XCTAssertEqual(model.bookByID(deck.id)?.marginReading, .skipSlideNumbers)
        XCTAssertEqual(try BookInfo.load(from: deck.tmbDirectory).metadata.marginReading, .skipSlideNumbers)
        _ = await follow(store, turnedTo: .neither, in: model)
        XCTAssertEqual(try Data(contentsOf: file), numbered)
        XCTAssertEqual(timesReadAgain(report), 0)
        XCTAssertEqual(timesReadAgain(deck), 2)
    }

    /// Turning a switch on reads the library's documents again with what it
    /// is for, and VoiceOver says so once, when all are done. A switch for
    /// what a book doesn't have leaves it alone. Turned off again, both leave
    /// every content.md as it was, byte for byte.
    func testTheLibrarysDocumentsFollowTheSwitches() async throws {
        let store = makeSandboxedPreferences("document-library")
        let reports = [try makeReport("Harbour"), try makeReport("Locks")]
        let deck = try makeDeck()
        let notes = try commitCache(of: makePackagedBook())
        let texts = (reports + [deck]).map { MarkdownCacheService.cacheURL(for: $0) }
        let before = texts.map { contents(of: $0) }
        let model = makeModel(with: reports + [deck, notes])

        let headersOn = await follow(store, turnedTo: .headersAndFooters, in: model)
        XCTAssertEqual(headersOn, ["TextMouth has read 3 documents again."])
        for report in reports { try assertReads(report, in: model, .headersAndFooters) }
        XCTAssertEqual(model.bookByID(deck.id)?.marginReading, .headersAndFooters)

        let again = await follow(store, in: model)
        XCTAssertEqual(again, [], "switches that didn't change were followed again")

        let commentsOn = await follow(store, turnedTo: .both, in: model)
        XCTAssertEqual(commentsOn, ["TextMouth has read 2 documents again."])
        for report in reports { try assertReads(report, in: model, .both) }
        XCTAssertEqual(timesReadAgain(deck), 1, "the slides were read again for comments they don't have")

        let bothOff = await follow(store, turnedTo: .neither, in: model)
        XCTAssertEqual(bothOff, ["TextMouth has read 3 documents again."])
        for report in reports { try assertReads(report, in: model, .neither) }
        XCTAssertEqual(texts.map { contents(of: $0) }, before, "a text is not what it was before the switches were turned on")
        XCTAssertEqual(try XCTUnwrap(model.bookByID(notes.id)), notes)
        XCTAssertEqual(DocumentPreferences.progress.read(from: store), ReadingProgress(reading: .neither))
    }

    /// A Word document whose footnotes can't be read has that gap whichever
    /// way it is read, so a switch still gives it its headers.
    func testADocumentWithAGapStillFollowsASwitch() async throws {
        let store = makeSandboxedPreferences("document-with-a-gap")
        let story = docxParagraph(docxRun("Oil the hinge") + #"<w:r><w:footnoteReference w:id="1"/></w:r>"#)
            + #"<w:sectPr><w:headerReference w:type="default" r:id="head"/></w:sectPr>"#
        let file = try makeDOCXPackage(document: docxDocumentXML(story), footnotes: "<w:footnotes>", otherParts: [
            DOCXParser.Part.documentRelationships: pptxRelationshipsXML([("head", "header", "header1.xml")]),
            "word/header1.xml": docxNotesXML(root: "hdr", docxParagraph(docxRun("Workshop Log")))
        ])
        let book = try commitCache(of: makePackagedFile("Hinges", format: .docx, fileExtension: "docx") {
            try FileManager.default.copyItem(at: file, to: $0)
        })
        let model = makeModel(with: [book])
        _ = await follow(store, turnedTo: .headersAndFooters, in: model)
        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(row.marginReading, .headersAndFooters)
        let text = try MarkdownCacheService.loadFromCache(for: row).chapters.map(\.text).joined(separator: "\n\n")
        XCTAssertTrue(text.contains("Workshop Log") && text.contains("Oil the hinge"), text)
    }

    /// While both switches are off, as they are for everyone after the
    /// update, a launch reads no document again and records nothing, not
    /// even for one another device reads with its headers.
    func testALaunchWithBothSwitchesOffReadsNothingAgain() async throws {
        let store = preservedPreferences()
        turn(store, to: .neither)
        DocumentPreferences.progress.write(ReadingProgress(reading: .neither), to: store)
        let report = try makeReport("Harbour"), headed = try makeReport("Locks", reading: .headersAndFooters)
        let deck = try makeDeck()
        let books = [report, headed, deck]
        let before = books.map { contents(of: MarkdownCacheService.cacheURL(for: $0)) }
        let model = makeModel(with: books)

        let heard = await recordingAnnouncementsWhileAwaiting {
            model.startupMaintenanceDidEnd()
            await model.documentSwitchesPass?.value
        }

        XCTAssertEqual(heard.announcements.map(\.message), [])
        XCTAssertEqual(books.map { contents(of: MarkdownCacheService.cacheURL(for: $0)) }, before)
        XCTAssertEqual(books.map { timesReadAgain($0) }, [0, 0, 0])
        XCTAssertEqual(books.compactMap { model.bookByID($0.id) }, books)
    }

    /// Text the listener edited is never read over, and a document with a
    /// password never changes. One only in the cloud waits: the next launch
    /// reads it again, without a word, once its file is here.
    func testWhatStaysAndWhatWaitsIsSaid() async throws {
        let store = makeSandboxedPreferences("document-left")
        let here = try makeReport("Harbour"), edited = try makeReport("Locks"), away = try makeReport("Quays")
        let locked = try makeLockedReport()
        let editedText = MarkdownCacheService.cacheURL(for: edited)
        let own = try Data(contentsOf: editedText) + Data("\nCounted on Tuesday.\n".utf8)
        try own.write(to: editedText)
        cloud.markDataless(away.bookFileURL)
        let model = makeModel(with: [here, edited, away, locked])

        let said = await follow(store, turnedTo: .both, in: model, access: cloud.access)

        XCTAssertEqual(said, [
            "TextMouth has read 1 document again. "
                + "2 documents stay as they were, because you edited their text or they have a password. "
                + "1 document couldn't be read now. The next time TextMouth opens, it will try again.",
        ])
        try assertReads(here, in: model, .both)
        try assertReads(away, in: model, .neither)
        XCTAssertEqual(contents(of: editedText), own, "the listener's own text was changed")
        XCTAssertNil(model.bookByID(locked.id)?.marginReading)

        let atLaunch = await follow(store, in: model, atLaunch: true)
        XCTAssertEqual(atLaunch, [], "a launch says nothing of what nobody just asked for")
        try assertReads(away, in: model, .both)
        XCTAssertEqual(contents(of: editedText), own, "the listener's own text was changed at the launch")
        XCTAssertEqual(DocumentPreferences.progress.read(from: store), ReadingProgress(reading: .both))
    }

    /// The package has arrived but no device here has read it yet.
    private func unopenedReport() throws -> Book {
        var arrived = try makePackagedFile("Harbour", format: .rtf, fileExtension: "rtf") { try Self.report.write(to: $0) }
        arrived.cacheFormatVersion = nil
        try arrived.saveBookInfoThrowing()
        return arrived
    }

    /// A document that came by sync and was never opened here takes the
    /// reading for its first opening, with nothing read now.
    func testADocumentNeverReadHereIsReadSoWhenItIsOpened() async throws {
        let store = makeSandboxedPreferences("document-unread")
        let arrived = try unopenedReport()
        let model = makeModel(with: [arrived])

        _ = await follow(store, turnedTo: .headersAndFooters, in: model)

        XCTAssertNil(contents(of: MarkdownCacheService.cacheURL(for: arrived)), "the document was read now")
        let row = try XCTUnwrap(model.bookByID(arrived.id))
        XCTAssertEqual(row.marginReading, .headersAndFooters)
        XCTAssertEqual(try openedContent(of: row).chapters.map(\.text), [Self.text(.headersAndFooters)])
    }

    /// An unopened document may have a password that we cannot detect
    /// until its file is here. Do not change its record while it is away.
    func testAnUnopenedDocumentWaitsForItsFileBeforeTakingTheSwitch() async throws {
        let store = makeSandboxedPreferences("document-unread-away")
        let book = try unopenedReport()
        let model = makeModel(with: [book])
        cloud.markDataless(book.bookFileURL)
        _ = await follow(store, turnedTo: .both, in: model, access: cloud.access)
        XCTAssertNil(model.bookByID(book.id)?.marginReading)
        XCTAssertEqual(DocumentPreferences.progress.read(from: store).waiting, [book.id])
        _ = await follow(store, in: model, atLaunch: true)
        let ready = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(ready.marginReading, .both)
        XCTAssertNil(contents(of: MarkdownCacheService.cacheURL(for: ready)))
        XCTAssertEqual(try openedContent(of: ready).chapters.map(\.text), [Self.text(.both)])
    }

    /// A started library follows either switch wherever it is turned, at once.
    func testAStartedLibraryHearsEitherSwitchTurned() async throws {
        let store = makeSandboxedPreferences("document-observer")
        let report = try makeReport("Harbour")
        let model = makeModel(with: [report])
        model.observeReadingSwitches(in: store)
        defer {
            model.columnNamesObserver = nil
            model.documentSwitchesObserver = nil
        }

        for reading in [MarginReading.headersAndFooters, .both] {
            turn(store, to: reading)
            XCTAssertNotNil(model.documentSwitchesPass, "nothing followed the switch")
            await model.documentSwitchesPass?.value
            try assertReads(report, in: model, reading)
        }
    }

    // MARK: - Every Later Reading

    /// A document reads as its book records, whatever the switches say by
    /// then: when a lost content.md is written again, from the row or from
    /// the record of a row that lost its reading, and when a locked one,
    /// which keeps no text, is opened.
    func testADocumentReadsAsItsBookRecords() throws {
        let store = preservedPreferences()
        turn(store, to: .neither)
        let report = try makeReport("Harbour", reading: .both)
        var bare = report
        bare.marginReading = nil
        for row in [report, bare] {
            try FileManager.default.removeItem(at: MarkdownCacheService.cacheURL(for: report))
            XCTAssertEqual(try openedContent(of: row).chapters.map(\.text), [Self.text(.both)])
        }

        turn(store, to: .both)
        var locked = try makeLockedReport()
        try UnlockedSources.unlock(fileAt: locked.bookFileURL, format: .docx, password: Secret("secret"))
        defer { UnlockedSources.release(locked.bookFileURL) }
        for (reading, words) in [(MarginReading?.none, "Barges wait here."), (.comments, "Barges wait here.\n\nComment by Oda Brandt: Check them.")] {
            locked.marginReading = reading
            XCTAssertEqual(try openedContent(of: locked).chapters.map(\.text), [words])
        }
    }

    /// A Word document of one sentence with a comment on it, locked with the
    /// password "secret".
    private func makeLockedReport() throws -> Book {
        let reference = "<w:r><w:commentReference w:id=\"0\"/></w:r>"
        let comment = "<w:comment w:id=\"0\" w:author=\"Oda Brandt\">\(docxParagraph(docxRun("Check them.")))</w:comment>"
        let plain = try makeDOCXPackage(
            document: docxDocumentXML(docxParagraph(docxRun("Barges wait here.") + reference)),
            otherParts: [DOCXParser.Part.comments: docxNotesXML(root: "comments", comment)]
        )
        // A protected import writes neither a cache nor its version. The
        // packaged-file helper normally stands for a book already read.
        var locked = try makeLockedBook(of: plain, format: .docx)
        locked.cacheFormatVersion = nil
        XCTAssertTrue(locked.recordsNoReadingHere)
        return locked
    }

    /// A password-protected book has no cache, just like a book that arrived
    /// by sync. Changing its reading in place would move unanchored places.
    func testAnotherDeviceCannotChangeALockedDocumentsReading() async throws {
        let locked = try makeLockedReport()
        let model = makeModel(with: [locked])
        let outcome = await model.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: locked.id, name: "marginReading", value: .string("both"))
        )
        XCTAssertEqual(outcome, .left)
        XCTAssertEqual(model.bookByID(locked.id), locked)
        XCTAssertNil(contents(of: MarkdownCacheService.cacheURL(for: locked)))
    }

    // MARK: - The Places in a Document

    /// The words at which places are saved, where they stand again and again,
    /// by which of them (from 0), and how far into them: the reading position
    /// first, then the bookmarks, in the order of the text.
    private static let places: [(words: String, occurrence: Int, units: Int)] = [
        ("Barges wait here", 1, 7), ("Quays", 0, 0), ("Barges wait here", 0, 0), ("Tides", 0, 2), ("Nobody waits twice", 0, 7),
    ]

    /// Where those are in the text read as `reading` says.
    private func offsets(in reading: MarginReading) throws -> [Int] {
        try Self.places.map { try Phrase.offset(of: $0.words, in: Self.text(reading), occurrence: $0.occurrence) + $0.units }
    }

    /// `book` with its places at `offsets` of the text read as `reading`
    /// says, the first of them the reading position, each with the words
    /// around it, and its second section skipped, in its record too.
    private func saving(_ offsets: [Int], in reading: MarginReading, on book: Book) throws -> Book {
        let text = try content(reading)
        let measure = TextAnchor.measure(ofTextCachedBy: MarkdownCacheService.currentCacheVersion)
        /// The words around `offset`.
        func anchor(at offset: Int) -> TextAnchor? { text.anchor(at: TextPlace(chapter: 0, offset: offset), measuredIn: measure) }
        let position = try XCTUnwrap(offsets.first)
        var saved = book
        saved.readingPosition = ReadingPosition(
            chapterIndex: 0, characterOffset: position, globalCharacterOffset: position, anchor: anchor(at: position)
        )
        saved.bookmarks = offsets.dropFirst().enumerated().map { number, offset in
            Bookmark(number: number + 1, chapterIndex: 0, characterOffset: offset, label: "Place \(number + 1)", anchor: anchor(at: offset))
        }
        let skipped = try skippedSection(reading)
        saved.setSkippedHeadings([SkippedHeading(skipped, anchor: anchor(at: skipped.characterOffset))])
        try saved.saveBookInfoThrowing()
        return saved
    }

    /// The heading of the section the listener skips.
    private func skippedSection(_ reading: MarginReading) throws -> Heading {
        try XCTUnwrap(content(reading).allHeadings.first { $0.text == "Tides" })
    }

    /// Asserts that `book` has every place where the text read as `reading`
    /// says has its words, and skips the same section there.
    private func assertPlaces(
        of book: Book, in reading: MarginReading, matching original: Book, _ whose: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let found = [book.readingPosition?.characterOffset ?? -1] + book.bookmarks.map(\.characterOffset)
        XCTAssertEqual(found, try offsets(in: reading), whose, file: file, line: line)
        XCTAssertEqual(book.bookmarks.map(\.id), original.bookmarks.map(\.id), whose, file: file, line: line)
        XCTAssertEqual(book.bookmarks.map(\.label), original.bookmarks.map(\.label), whose, file: file, line: line)
        XCTAssertEqual(book.skippedHeadingIDs, [try skippedSection(reading).id], "\(whose): skipped section", file: file, line: line)
    }

    /// Every place stays at its own words as the document is read again with
    /// its margins and without them, in the row, the record, and a reader
    /// that has the book open, which shows the new text at once.
    func testEveryPlaceGoesWithItsWordsAndComesBack() async throws {
        let store = makeSandboxedPreferences("document-places")
        let book = try saving(offsets(in: .neither), in: .neither, on: makeReport("Harbour"))
        let model = makeModel(with: [book])
        let reader = openReader(on: book, in: model)
        await waitForReaderToLoadYielding(reader)
        XCTAssertEqual(reader.currentCharacterOffset, try offsets(in: .neither).first)

        for reading in [MarginReading.headersAndFooters, .both, .comments, .neither] {
            _ = await follow(store, turnedTo: reading, in: model)

            try assertReads(book, in: model, reading)
            XCTAssertEqual(reader.content?.chapters.map(\.text), [Self.text(reading)], "\(reading)")
            XCTAssertEqual(reader.currentCharacterOffset, try offsets(in: reading).first, "\(reading)")
            try assertPlaces(of: XCTUnwrap(model.bookByID(book.id)), in: reading, matching: book, "the row, \(reading)")
            try assertPlaces(of: recordedBook(like: book), in: reading, matching: book, "the record, \(reading)")
            try assertPlaces(of: reader.book, in: reading, matching: book, "the reader, \(reading)")
        }
    }

    /// A bookmark in a comment, or in a header, stays when they are no longer
    /// read, at the nearest words that are.
    func testABookmarkInWhatIsNoLongerReadIsKept() async throws {
        let store = makeSandboxedPreferences("document-lost-words")
        let start = ReadingProgress<MarginReading>(reading: .both)
        DocumentPreferences.progress.write(start, to: store)
        let read = Self.text(.both), left = Self.text(.neither)
        let spots = try ["Oda Brandt", "Tide Report", "Check the table"].map { try Phrase.offset(of: $0, in: read) }
        let book = try saving(spots, in: .both, on: makeReport("Harbour", reading: .both))
        let model = makeModel(with: [book])

        _ = await follow(store, turnedTo: .neither, in: model)

        try assertReads(book, in: model, .neither)
        let row = try XCTUnwrap(model.bookByID(book.id))
        let end = try Phrase.offset(of: "one tide.", in: left) + "one tide".utf16.count
        XCTAssertEqual(row.bookmarks.map(\.label), ["Place 1", "Place 2"])
        XCTAssertEqual(row.bookmarks.first?.characterOffset, try Phrase.offset(of: "Tides", in: left))
        for offset in [row.readingPosition?.characterOffset, row.bookmarks.last?.characterOffset] {
            XCTAssertTrue((end...left.utf16.count).contains(try XCTUnwrap(offset)), "not at the end of the text: \(offset ?? -1)")
        }
    }

    // MARK: - Two Devices

    /// A reading sent for a different file must not change a book or
    /// cause an extraction. Only the deck can take the choice to omit
    /// slide numbers, and the row and record keep its new wording.
    func testASyncedChoiceMustFitTheCurrentFormat() async throws {
        let deck = try makeDeck(), report = try makeReport("Tolls")
        let model = makeModel(with: [deck, report])
        for (book, value) in [(deck, "comments"), (report, "skipSlideNumbers")] {
            let result = await model.syncApplySharedValue(
                SyncSharedValueUpdate(bookID: book.id, name: "marginReading", value: .string(value))
            )
            XCTAssertEqual(result, .left)
            XCTAssertEqual(timesReadAgain(book), 0)
            XCTAssertNil(model.bookByID(book.id)?.marginReading)
            XCTAssertNil(try BookInfo.load(from: book.tmbDirectory).metadata.marginReading)
        }
        let result = await model.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: deck.id, name: "marginReading", value: .string("headersWithoutNumbers"))
        )
        XCTAssertEqual(result, .landed)
        let saved = try XCTUnwrap(model.bookByID(deck.id))
        XCTAssertEqual(saved.marginReading, .headersWithoutNumbers)
        XCTAssertEqual(try BookInfo.load(from: deck.tmbDirectory).metadata.marginReading, .headersWithoutNumbers)
        let words = try openedContent(of: saved).allText
        XCTAssertTrue(words.contains("Harbour Pilot Briefing"))
        XCTAssertFalse(words.contains("Slide 1: Harbour Pilot Briefing"))
    }

    /// A report from another device keeps its headers when the listener
    /// changes slide numbers here, and when comments are added to the report.
    /// Only turning the header switch changes that part of its reading.
    func testOnlyTheSwitchThatChangedReplacesASyncedChoice() async throws {
        let store = makeSandboxedPreferences("document-one-choice")
        let report = try makeReport("Quays", reading: .headersAndFooters)
        let model = makeModel(with: [report])

        let heard = await follow(store, turnedTo: .skipSlideNumbers, in: model)
        XCTAssertEqual(heard, [])
        try assertReads(report, in: model, .headersAndFooters)
        XCTAssertEqual(timesReadAgain(report), 0)

        _ = await follow(store, turnedTo: .commentsWithoutNumbers, in: model)
        try assertReads(report, in: model, .both)
        _ = await follow(store, turnedTo: .bothWithoutNumbers, in: model)
        XCTAssertEqual(timesReadAgain(report), 1, "a choice already in the book caused a second reading")
        _ = await follow(store, turnedTo: .commentsWithoutNumbers, in: model)
        try assertReads(report, in: model, .comments)
    }

    /// Two changes while a file is away both take effect when it returns.
    /// Another copy takes a newer reading by sync before the launch retries
    /// the old pass. The retry must leave that copy alone.
    func testWaitingChangesSurviveASecondSwitchButYieldToLaterSync() async throws {
        let store = makeSandboxedPreferences("document-pending")
        let away = try makeReport("Quays"), synced = try makeReport("Locks")
        let model = makeModel(with: [away, synced])
        cloud.markDataless(away.bookFileURL)
        cloud.markDataless(synced.bookFileURL)

        _ = await follow(store, turnedTo: .headersAndFooters, in: model, access: cloud.access)
        _ = await follow(store, turnedTo: .both, in: model, access: cloud.access)
        let pending = DocumentPreferences.progress.read(from: store)
        XCTAssertEqual(Set(pending.waiting), [away.id, synced.id])
        XCTAssertEqual(pending.changes[away.id]?.from, .neither)
        XCTAssertEqual(pending.changes[away.id]?.to, .both)

        let result = await model.syncApplySharedValue(
            SyncSharedValueUpdate(bookID: synced.id, name: "marginReading", value: .string("comments"))
        )
        XCTAssertEqual(result, .landed)
        _ = await follow(store, in: model, atLaunch: true)
        try assertReads(away, in: model, .both)
        try assertReads(synced, in: model, .comments)
        XCTAssertEqual(DocumentPreferences.progress.read(from: store), ReadingProgress(reading: .both))
    }

    /// What is read of a document travels to the listener's other devices.
    /// Here it is read again as another device's switches had it, and stays so
    /// at every launch, though the switches here say otherwise. Text edited
    /// here stays.
    func testAnotherDevicesReadingStaysThoughTheSwitchesHereSayOtherwise() async throws {
        let store = makeSandboxedPreferences("document-devices")
        let report = try makeReport("Harbour"), edited = try makeReport("Locks")
        let editedText = MarkdownCacheService.cacheURL(for: edited)
        let own = try Data(contentsOf: editedText) + Data("\nCounted on Tuesday.\n".utf8)
        try own.write(to: editedText)
        let model = makeModel(with: [report, edited])

        var outcomes: [SyncSharedValueOutcome] = []
        for book in [report, edited] {
            outcomes.append(await model.syncApplySharedValue(
                SyncSharedValueUpdate(bookID: book.id, name: "marginReading", value: .string("both"))
            ))
        }
        XCTAssertEqual(outcomes, [.landed, .left])
        try assertReads(report, in: model, .both)
        XCTAssertEqual(contents(of: editedText), own, "the listener's own text was replaced")

        let atLaunch = await follow(store, in: model, atLaunch: true)
        XCTAssertEqual(atLaunch, [])
        try assertReads(report, in: model, .both)
    }
}
