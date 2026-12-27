import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// `PhoneImportWording` and `PhoneImportRefusal`: every sentence the iPhone's
/// importing says that the Mac doesn't, word for word as the spec gives it,
/// and how a refusal names the audio it can't play.
@MainActor
final class PhoneImportWordingTests: XCTestCase {

    /// Neither a copy nor feed downloads require the other to be running.
    func testProgressMenusFollowBothCards() {
        typealias Command = PhoneProgressCommand
        XCTAssertEqual(Command.offered(importing: false, downloading: false), [])
        XCTAssertEqual(Command.offered(importing: true, downloading: false), [.speakImport])
        XCTAssertEqual(Command.offered(importing: false, downloading: true), [.speakDownload])
        XCTAssertEqual(Command.offered(importing: true, downloading: true).map(\.title),
                       ["Speak Import Progress", "Speak Download Progress"])
    }

    /// Finishing while focused or while a choice is open must leave a
    /// usable command. Once dismissed the next opening sees only live jobs.
    func testProgressKeepsTheFocusedButtonAndOpenChoices() {
        var choices = PhoneProgressChoices()
        choices.focusChanged(true, live: [.speakImport])
        XCTAssertEqual(choices.commands(live: []), [.speakImport])
        choices.open(live: [])
        choices.focusChanged(false, live: [])
        XCTAssertEqual(choices.commands(live: [.speakDownload]), [.speakImport])
        choices.close()
        XCTAssertTrue(choices.commands(live: []).isEmpty)
        choices.open(live: [.speakImport, .speakDownload])
        XCTAssertEqual(choices.commands(live: []), [.speakImport, .speakDownload])
        choices.close()
        XCTAssertEqual(choices.commands(live: [.speakDownload]), [.speakDownload])
    }

    /// Hold each request until the menu has closed. Change the cards before
    /// delivery to catch both a stale status and an interrupting announcement.
    func testProgressCommandsReadTheLiveCardsAfterTheMenu() {
        let schedule = PhoneAnnouncer.schedule
        let poster = VoiceOverAnnouncer.poster
        defer {
            PhoneAnnouncer.schedule = schedule
            VoiceOverAnnouncer.poster = poster
        }
        var pending: [@MainActor @Sendable () -> Void] = []
        var heard: [VoiceOverAnnouncement] = []
        PhoneAnnouncer.schedule = { delay, work in
            XCTAssertEqual(delay, VoiceOverAnnouncer.afterSheetDelay)
            pending.append(work)
        }
        VoiceOverAnnouncer.poster = { announcement, _ in heard.append(announcement) }
        let progress = ImportProgress()
        let downloads = FeedDownloadProgress()
        let copy = PhoneImportCopyRun.Status(name: "Emma", isDownloading: true)
        var importing = true
        var waits = FeedDownloadWaits()
        var refreshes = 0

        // Simulate both actions, without ever speaking to a device.
        func requestBoth() {
            for command in [PhoneProgressCommand.speakImport, .speakDownload] {
                command.announceAfterMenu(importing: { importing }, copying: { copy }, progress: progress) {
                    refreshes += 1
                    // A change of waiting items alone need not publish progress.
                    if !waits.isEmpty { downloads.update(queued: [], waits: waits) }
                    return downloads.spokenStatus()
                }
            }
        }
        downloads.update(queued: [100], waits: FeedDownloadWaits())
        requestBoth()
        XCTAssertTrue(heard.isEmpty)
        XCTAssertEqual(refreshes, 0)
        let running = downloads.state.spokenStatus(at: Date())
        pending.forEach { $0() }
        pending.removeAll()
        requestBoth()
        importing = false
        downloads.update(queued: [], waits: FeedDownloadWaits())
        pending.forEach { $0() }
        pending.removeAll()
        requestBoth()
        waits.room = 2
        pending.forEach { $0() }
        XCTAssertEqual(refreshes, 3)
        XCTAssertEqual(heard.map(\.message), [
            "Importing Books: Downloading “Emma”.", running,
            "No import is under way.", "No feed download is under way.",
            "No import is under way.", FeedDownloadProgressWording.noneUnderWay(waits: waits),
        ])
        XCTAssertEqual(heard.map(\.priority), Array(repeating: .low, count: 6))
    }

    // MARK: - Names

    /// A file is named without its extension, as its book's title will be; a
    /// name that is all extension is kept whole.
    func testDisplayNameDropsTheExtension() {
        XCTAssertEqual(PhoneImportWording.displayName(of: URL(fileURLWithPath: "/tmp/Dune.epub")), "Dune")
        XCTAssertEqual(ImportProgressWording.displayName(ofFileNamed: "Radio Drama.zip"), "Radio Drama")
        XCTAssertEqual(ImportProgressWording.displayName(ofFileNamed: "Ledger"), "Ledger")
        XCTAssertEqual(ImportProgressWording.displayName(ofFileNamed: ".epub"), ".epub")
    }

    // MARK: - Starting

    /// One item is named; several are counted; none says nothing.
    func testImportingSaysTheBookOrTheCount() {
        XCTAssertEqual(PhoneImportWording.importing(["Dune"]), "Importing Dune")
        XCTAssertEqual(PhoneImportWording.importing(["Dune", "Emma", "Ulysses"]), "Importing 3 books")
        XCTAssertNil(PhoneImportWording.importing([]))
    }

    /// A count in a sentence is a count, grouped for the region as every
    /// count is, in both sentences that hold one (FR34).
    func testACountInASentenceIsGroupedForTheRegion() {
        let many = Array(repeating: "Dune", count: 1234)
        let grouped = 1234.formatted()
        XCTAssertEqual(PhoneImportWording.importing(many), "Importing \(grouped) books")
        XCTAssertEqual(
            PhoneImportWording.stoppedWhenClosed(many),
            "Importing \(grouped) books was stopped when TextMouth closed. Add them again."
        )
    }

    // MARK: - Downloading

    /// The card's line, and the sentence after a stalled download.
    func testDownloadWords() {
        XCTAssertEqual(PhoneImportWording.downloading("Dune"), "Downloading “Dune”")
        XCTAssertEqual(
            PhoneImportWording.downloadFailed("Dune"),
            "“Dune” couldn't be downloaded from iCloud. Check the connection, then add it again."
        )
    }

    // MARK: - Stopped by Closing

    /// One import is the spec's sentence; up to three are named; more are
    /// counted; none says nothing.
    func testStoppedWhenClosed() {
        XCTAssertEqual(
            PhoneImportWording.stoppedWhenClosed(["Dune"]),
            "Importing “Dune” was stopped when TextMouth closed. Add it again."
        )
        XCTAssertEqual(
            PhoneImportWording.stoppedWhenClosed(["Dune", "Emma"]),
            "Importing “Dune” and “Emma” was stopped when TextMouth closed. Add them again."
        )
        XCTAssertEqual(
            PhoneImportWording.stoppedWhenClosed(["A", "B", "C", "D", "E"]),
            "Importing 5 books was stopped when TextMouth closed. Add them again."
        )
        XCTAssertNil(PhoneImportWording.stoppedWhenClosed([]))
    }

    // MARK: - Refusals

    /// A playlist must bring local files. Only the Mac names this Mac.
    func testPlaylistOfWebAddressesGivesTheDeviceItsOwnNextStep() {
        #if os(iOS)
        let sentence = "It lists only web addresses. TextMouth needs audio files in the playlist’s folder."
        #else
        let sentence = "It lists only web addresses, and TextMouth imports only files on this Mac."
        #endif
        XCTAssertEqual(PlaylistImportError.onlyWebAddresses.errorDescription, sentence)
    }

    /// The refusals, each naming the file and the next step, as the spec's
    /// "What can't be imported" gives them. Braille has none since DR34: the
    /// iPhone reads it. Nor has a format of audio since FMT55: the iPhone
    /// converts what the Mac converts, and refuses only sound in a codec its
    /// FFmpeg does not decode, in the sentence every such file is told with
    /// and the next step, naming the track itself and saying no "yet".
    func testRefusalSentences() {
        let undecoded = PhoneImportRefusal.undecodedSound(fileName: "Clip.caf")
        XCTAssertEqual(
            undecoded.sentence(naming: "Radio Drama"),
            "TextMouth can't convert the sound of “Clip.caf”: it is in a kind of audio it does not read. "
                + "Add it on your Mac, then send the book here."
        )
        XCTAssertEqual(undecoded.errorDescription, undecoded.sentence(naming: "Radio Drama"))
        XCTAssertFalse(undecoded.sentence(naming: nil).contains("yet"))
        let olderWord = PhoneImportRefusal.wordOlderThanSix.sentence(naming: "Notes")
        XCTAssertEqual(
            olderWord,
            "“Notes” is a Word document older than Word 6, which TextMouth on iPhone can't read. Add it on your Mac, then send the book here."
        )
        XCTAssertFalse(olderWord.contains("Word 6 or Word 95"))
        XCTAssertFalse(olderWord.contains("yet"))
        XCTAssertEqual(
            PhoneImportRefusal.macBrailleTable("fr-bfu-g2.ctb").sentence(naming: "Manuel"),
            "“Manuel” needs “fr-bfu-g2.ctb”, one of a Mac's own braille tables, which TextMouth on iPhone doesn't have. "
                + "Add it on your Mac, then send the book here."
        )
    }

    /// Only one of a Mac's own braille tables that the app's pack has no table of the same file name for is refused, by its
    /// file name; a bundled table passes, and so does a Mac's table whose file name the pack has (FR40: the Mac's pack has
    /// the four English tables, the iPhone's has them and every other table it ships).
    func testOnlyAMacsOwnBrailleTableTheAppLacksIsRefused() {
        XCTAssertThrowsError(try PhoneImportRefusal.refuseMacBrailleTable("mac:no-such-table.ctb")) {
            XCTAssertEqual($0 as? PhoneImportRefusal, .macBrailleTable("no-such-table.ctb"))
        }
        for bundled in ["en-ueb-g2.ctb", "en_US.tbl", "mac:en-ueb-g2.ctb", "mac:en_US.tbl"] {
            XCTAssertNoThrow(try PhoneImportRefusal.refuseMacBrailleTable(bundled), bundled)
        }
        #if os(iOS)
        XCTAssertNoThrow(try PhoneImportRefusal.refuseMacBrailleTable("mac:fr-bfu-g2.ctb"), "the iPhone's pack has the French table")
        #else
        XCTAssertThrowsError(try PhoneImportRefusal.refuseMacBrailleTable("mac:fr-bfu-g2.ctb"), "the Mac's pack has English alone")
        #endif
    }

    /// Without a name, a refusal says "This file", which its error
    /// description is.
    func testRefusalWithoutANameSaysThisFile() {
        XCTAssertEqual(
            PhoneImportRefusal.wordOlderThanSix.errorDescription,
            "This file is a Word document older than Word 6, which TextMouth on iPhone can't read. Add it on your Mac, then send the book here."
        )
    }

    /// A compound-file Word document whose File Information Block has an `nFib`
    /// older than Word 6 (`0x002D`, below `0x0065`), written to a sandbox file
    /// called `name`, and its raw bytes.
    private func makeCompoundWordOlderThanSix(named name: String) throws -> (url: URL, data: Data) {
        // wIdent 0xA5DC (not Word 97's 0xA5EC) and nFib 0x002D (older than Word 6's 0x0065).
        let stream: [UInt8] = [0xDC, 0xA5, 0x2D, 0x00] + [UInt8](repeating: 0, count: 0x200 - 4)
        var compound = CompoundFileBuilder()
        compound.streams = [("WordDocument", stream)]
        let data = compound.build().data
        let url = try makeSandboxDirectory("older-word-refusal").appendingPathComponent(name)
        try data.write(to: url)
        return (url, data)
    }

    /// A compound-file Word document older than Word 6 is left alone by
    /// TextMouth's own Word reader: on the iPhone its import is refused with
    /// the sentence naming what is refused and nothing is left in the library;
    /// on the Mac it reaches textutil instead (B64).
    func testOlderThanWordSixFileIsRefusedOnPhoneAndHandedToTextutilOnMac() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let folderPath = "Old Word Refusal \(UUID().uuidString.prefix(8))"
        let folderURL = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folderURL) }

        let (file, data) = try makeCompoundWordOlderThanSix(named: "Notes.doc")
        XCTAssertNil(try WordDocumentReader.html(from: data, includesPages: false))
        XCTAssertNil(try OwnDocumentReaders.html(of: file, as: .doc, includesPages: false))

        #if os(iOS)
        let expected = "“Notes” is a Word document older than Word 6, which TextMouth on iPhone can't read. "
            + "Add it on your Mac, then send the book here."
        XCTAssertThrowsError(try TextutilDocumentReader.extract(from: file, bookFormat: .doc)) { error in
            XCTAssertEqual(error as? PhoneImportRefusal, .wordOlderThanSix, "\(error)")
        }
        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: file, toFolder: folderPath)) { error in
            let failure = error as? ImportFailure
            XCTAssertEqual(failure?.underlying as? PhoneImportRefusal, .wordOlderThanSix, "\(error)")
            XCTAssertEqual(failure?.fileName, "Notes.doc")
            XCTAssertEqual(failure?.errorDescription, expected)
            XCTAssertEqual(failure?.reason, expected)
            XCTAssertFalse((failure?.errorDescription ?? "").contains("Word 6 or Word 95"))
        }
        let remaining = (try? FileManager.default.contentsOfDirectory(atPath: folderURL.path)) ?? []
        XCTAssertEqual(remaining, [])
        #else
        let tempRoot = try makeSandboxDirectory("older-word-textutil-temp")
        let standIn = TextutilConverter.Tool(
            command: { _, _, _ in (URL(fileURLWithPath: "/usr/bin/false"), []) },
            limits: { TextutilConverter.limits(forBytes: $0) },
            residentMemory: { WatchedProcess.residentMemory(of: $0) }
        )
        try TextutilDocumentReader.$temporaryRoot.withValue(tempRoot) {
            try TextutilConverter.$tool.withValue(standIn) {
                XCTAssertThrowsError(try FileImportService.importFileWithReport(from: file, toFolder: folderPath)) { error in
                    let failure = error as? ImportFailure
                    XCTAssertFalse(failure?.underlying is PhoneImportRefusal, "\(error)")
                    XCTAssertEqual(failure?.underlying as? TextutilConverter.Failure, .didNotRun(.doc), "\(error)")
                }
            }
        }
        #endif
    }

    /// A real Word 97 file with only its identifier changed to Word 6's
    /// still opens with textutil. Its version cannot be called older than
    /// Word 6 on the iPhone (B87).
    func testAWordSixIdentifierAndWordNinetySevenVersionDisagree() throws {
        let file = try copyOfFormatSample("doc/page-breaks.doc", named: "Notes.doc")
        var data = try Data(contentsOf: file)
        let header = try XCTUnwrap(data.range(of: Data([0xEC, 0xA5, 0xC1, 0])))
        data.replaceSubrange(header, with: [0xDC, 0xA5, 0xC1, 0])
        try data.write(to: file)
        let refusal = PhoneImportRefusal.conflictingWordVersions
        let advice = "“Notes” lists two different versions of Word. Add it on your Mac, then send the book here."
        XCTAssertEqual(refusal.sentence(naming: "Notes"), advice)
        XCTAssertEqual(refusal.errorDescription, "This file lists two different versions of Word. Add it on your Mac, then send the book here.")
        #if os(iOS)
        XCTAssertThrowsError(try TextutilDocumentReader.extract(from: file, bookFormat: .doc)) { error in
            XCTAssertEqual(error as? PhoneImportRefusal, refusal)
            let failure = ImportFailure(fileName: file.lastPathComponent, step: .readingSource, underlying: error)
            XCTAssertEqual(failure.errorDescription, advice)
        }
        #else
        XCTAssertNil(try OwnDocumentReaders.html(of: file, as: .doc, includesPages: false), "Leave this file to textutil")
        #endif
    }

    /// Word 6 and Word 95 documents are read by TextMouth's own Word reader
    /// and import on both the Mac and the iPhone (B64).
    func testWordSixAndWordNinetyFiveDocumentsImport() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let folderPath = "Word 6 and 95 \(UUID().uuidString.prefix(8))"
        let folderURL = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folderURL) }

        let samples: [(path: String, expectedWords: String)] = [
            ("doc6/poi-Word6.doc", "The quick brown fox jumps over the lazy dog"),
            ("doc/poi-Bug51944.doc", "By Post and Fax (5555 5555)"),
        ]
        for sample in samples {
            let copy = try copyOfFormatSample(sample.path)
            let imported = try FileImportService.importFileWithReport(from: copy, toFolder: folderPath)
            addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
            XCTAssertEqual(imported.book.format, .doc, sample.path)
            let text = allText(of: try openedContent(of: imported.book))
            XCTAssertTrue(text.contains(sample.expectedWords), "\(sample.path) lacks “\(sample.expectedWords)” in: \(text)")
        }
    }

    /// The refusal before a conversion throws for no format (FMT55): not
    /// for no files, and not for an Ogg file, which the iPhone converts.
    func testRefuseConversionRefusesNoFormat() throws {
        XCTAssertNoThrow(try PhoneImportRefusal.refuseConversion(of: []))
        let ogg = URL(fileURLWithPath: "/nonexistent/Radio Drama.ogg")
        XCTAssertNoThrow(try PhoneImportRefusal.refuseConversion(of: [ogg]))
    }

    // MARK: - The Progress Card

    /// While a file comes down from iCloud the card says so; while a local
    /// file is copied it says the Mac's first step; once the shared import
    /// has it, the Mac's own lines; and VoiceOver reads the Mac's title
    /// before them.
    func testCardLines() {
        let now = Date(timeIntervalSinceReferenceDate: 100)
        let idle = ImportProgressState()
        let downloading = PhoneImportCopyRun.Status(name: "Dune", isDownloading: true)
        let local = PhoneImportCopyRun.Status(name: "Dune", isDownloading: false)

        XCTAssertEqual(PhoneImportWording.cardLines(copying: downloading, state: idle, at: now), ["Downloading “Dune”"])
        XCTAssertEqual(
            PhoneImportWording.cardLines(copying: local, state: idle, at: now),
            [ImportProgressWording.book("Dune", step: .readingSource)]
        )
        XCTAssertEqual(
            PhoneImportWording.cardSummary(copying: downloading, state: idle, at: now),
            "Importing Books: Downloading “Dune”."
        )

        let importing = ImportProgressState(book: "Dune.epub", at: now, step: .readingText)
        XCTAssertEqual(PhoneImportWording.cardLines(copying: nil, state: importing, at: now), importing.lines(at: now))
        XCTAssertEqual(PhoneImportWording.cardLines(copying: nil, state: idle, at: now), [], "An empty line is left out")
    }

    // MARK: - The Library's Button

    /// The toolbar hint includes making a book from text and adding a URL.
    func testAddToLibraryButtonHint() {
        XCTAssertEqual(
            PhoneRowWording.addToLibraryHint,
            "Opens a sheet to open a book, import a folder, make a book from text, record audio, add a feed, or add from a web address"
        )
    }

    /// The phone's Add to Library sheet lists its rows in the Mac's order, and
    /// ends with them: the note that named what only the Mac had is gone, now
    /// that the iPhone transcribes (DR27). Read from the sheet's source, since
    /// the Mac's test host cannot draw an iPhone view (the order itself is
    /// `ScreenOrderUITests`'s, on GitHub).
    func testTheAddToLibrarySheetEndsWithItsRows() throws {
        let file = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let importFolder = try XCTUnwrap(source.range(of: "row(for: .importFolder, mode: .folder)"))
        // Both sheets offer New from Text… between the folder and recording.
        let newFromText = try XCTUnwrap(source.range(of: "                    newFromTextRow\n"))
        let newRecording = try XCTUnwrap(source.range(of: "                    newRecordingRow\n"))
        let addFeed = try XCTUnwrap(source.range(of: "                    addFeedRow\n"))
        // Add from URL… is the last row (FR67).
        let addFromURL = try XCTUnwrap(source.range(of: "                    addFromURLRow\n"))
        XCTAssertLessThan(importFolder.lowerBound, newFromText.lowerBound)
        XCTAssertLessThan(newFromText.lowerBound, newRecording.lowerBound)
        XCTAssertLessThan(newRecording.lowerBound, addFeed.lowerBound)
        XCTAssertLessThan(addFeed.lowerBound, addFromURL.lowerBound)
        XCTAssertFalse(source.contains("footer:"), "nothing follows the rows")
    }
}
