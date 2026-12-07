import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

/// Braille books and exports with one of this Mac's tables (October 20,
/// 2026, decisions 7 and 8): a book imported with a Mac table keeps it, by
/// its stored value with the Mac prefix, in its row, its record, and the
/// removal marker; a book whose Mac table is gone keeps its text, and a
/// rebuild that needs the table fails by name and keeps the old content.md;
/// and an import or export naming a Mac table that is gone is refused by
/// name, never read with another table.
///
/// The tests of a gone table use a stored value no Mac has. The round trip
/// with this Mac's French table skips, saying why, on a Mac that lacks it.
/// Every import goes into the hosted tests' library, restored after each
/// test; nothing touches the real preferences store or plays sound.
final class MacBrailleTableBookTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?

    /// This Mac's contracted French table, and a sentence in French.
    private let french = "mac:fr-bfu-g2.ctb"
    private let sentence = "Le chat est noir."

    /// A Mac table's stored value no Mac has, as after a macOS update
    /// removed the table.
    private let gone = "mac:no-such-table-on-any-mac.ctb"

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
    }

    // MARK: - Helpers

    /// The text lines `book` shows a reader, trimmed, without blank lines.
    private func lines(of book: Book) throws -> [String] {
        allText(of: try openedContent(of: book))
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: - A Book Keeps Its Mac Table

    /// A BRF written with this Mac's French table, as Export writes one,
    /// imports with that table as the setting: the book keeps the table's
    /// stored value in its row and its record, and reads the French sentence
    /// back.
    func testABookOfThisMacsFrenchTableKeepsIt() throws {
        try XCTSkipIf(BrailleTableCatalog.table(withID: french) == nil,
                      "This Mac does not offer its French contracted table (\(BrailleTableCatalog.macTablesFolder.path))")
        let folder = try makeSandboxDirectory("MacBrailleBook")
        let brf = try BrailleDocumentWriter.brf(
            of: [.paragraph(text: sentence)], options: BrailleExportOptions(table: french), workingIn: folder
        )
        let url = folder.appendingPathComponent("Le chat.brf")
        try brf.write(to: url)

        let book = try BraillePreferences.$tableForImports.withValue(french) { try importedForTest(url).book }

        XCTAssertEqual(book.format, .braille)
        XCTAssertEqual(book.brailleTable, french)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.brailleTable, french)
        XCTAssertEqual(try lines(of: book), [sentence])
    }

    /// The removal marker carries a Mac table's stored value as it is, and
    /// the Mac's liblouis version the book was read with (review R2), so a
    /// book added back keeps both.
    func testTheRemovalMarkerCarriesAMacTable() throws {
        let package = try makeSandboxDirectory("MacBrailleMarker")
        let book = Book(
            title: "Le chat", format: .braille, filePath: package.appendingPathComponent("Le chat.brf").path,
            md5Hash: "mac-braille-marker", brailleTable: french, brailleTableVersion: "3.34.0"
        )
        try RemovedFromLibraryMarker(book: book).write(into: package)
        let marker = try RemovedFromLibraryMarker.read(in: package)
        XCTAssertEqual(marker.brailleTable, french)
        XCTAssertEqual(marker.brailleTableVersion, "3.34.0")
        // The record keeps it too, and a row made from the record has it.
        XCTAssertEqual(book.makeBookInfo().metadata.brailleTableVersion, "3.34.0")
    }

    // MARK: - A Mac Table That Changed (review R2)

    /// A book of one of this Mac's tables records the Mac's liblouis
    /// version, in its row and its record; a book of a bundled table records
    /// none.
    func testABookRecordsTheMacsLiblouisVersion() throws {
        let bundled = try BraillePreferences.$tableForImports.withValue("en-ueb-g2.ctb") {
            try importedForTest(copyOfFormatSample("brf/grade2-short.brf")).book
        }
        XCTAssertNil(bundled.brailleTableVersion)
        XCTAssertNil(BrailleTableCatalog.versionToRecord(forTable: "en-ueb-g2.ctb"))

        try XCTSkipIf(BrailleTableCatalog.table(withID: french) == nil,
                      "This Mac does not offer its French contracted table (\(BrailleTableCatalog.macTablesFolder.path))")
        let version = try XCTUnwrap(BrailleTableCatalog.currentMacLiblouisVersion(), "this Mac's tables name no version")
        let folder = try makeSandboxDirectory("MacBrailleVersion")
        let url = folder.appendingPathComponent("Le chat.brf")
        try BrailleDocumentWriter.brf(
            of: [.paragraph(text: sentence)], options: BrailleExportOptions(table: french), workingIn: folder
        ).write(to: url)
        let book = try BraillePreferences.$tableForImports.withValue(french) { try importedForTest(url).book }
        XCTAssertEqual(book.brailleTableVersion, version)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.brailleTableVersion, version)
    }

    /// A book read with one of this Mac's tables under one liblouis version
    /// keeps its text when the Mac's tables change: with a fixture whose
    /// version goes from 3.34.0 to 3.35.0, the same version passes, and the
    /// new one refuses the cache's rebuild and the content analysis's
    /// reading by name, leaving the old content.md. Tables that name no
    /// version refuse it too; a bundled table, and a book that recorded no
    /// version, are never refused.
    func testARebuildRefusesAChangedMacTableAndKeepsTheText() throws {
        let copy = try copyOfFormatSample("brf/grade2-short.brf")
        var book = try BraillePreferences.$tableForImports.withValue("en-ueb-g2.ctb") { try importedForTest(copy).book }
        let before = try lines(of: book)
        book.brailleTable = french
        book.brailleTableVersion = "3.34.0"

        let fixture = try makeSandboxDirectory("MacBrailleChangedTables").appendingPathComponent("Tables.plist")
        func setVersion(_ version: String) throws {
            try PropertyListSerialization.data(fromPropertyList: ["OpenSourceVersion": version], format: .xml, options: 0)
                .write(to: fixture)
        }
        try setVersion("3.34.0")
        try BrailleTableCatalog.$fixtureMacPropertyList.withValue(fixture) {
            XCTAssertNoThrow(try BrailleBookReader.requireUnchangedTable(french, recordedVersion: "3.34.0"))
            try setVersion("3.35.0")
            let changed = BrailleTranslator.Failure.changedTable(french, then: "3.34.0", now: "3.35.0")
            XCTAssertThrowsError(try MarkdownCacheService.generateReportedCacheContent(for: book)) {
                XCTAssertEqual($0 as? BrailleTranslator.Failure, changed)
            }
            XCTAssertThrowsError(try BookParser.parse(
                url: URL(fileURLWithPath: book.filePath), format: .braille,
                brailleTable: book.brailleTable, brailleTableVersion: book.brailleTableVersion
            )) {
                XCTAssertEqual($0 as? BrailleTranslator.Failure, changed)
            }
            XCTAssertEqual(
                changed.errorDescription,
                "This Mac's braille table \u{201C}\(french)\u{201D} changed from liblouis 3.34.0 to 3.35.0 "
                    + "since the book was read, so TextMouth keeps the book's text as it was."
            )
            XCTAssertNoThrow(try BrailleBookReader.requireUnchangedTable("en-ueb-g2.ctb", recordedVersion: "3.34.0"))
            XCTAssertNoThrow(try BrailleBookReader.requireUnchangedTable(french, recordedVersion: nil))
        }
        XCTAssertEqual(try lines(of: book), before)

        // Tables that no longer name a version may have changed: refused.
        try BrailleTableCatalog.$fixtureMacPropertyList.withValue(fixture.deletingLastPathComponent().appendingPathComponent("none.plist")) {
            XCTAssertThrowsError(try BrailleBookReader.requireUnchangedTable(french, recordedVersion: "3.34.0")) {
                XCTAssertEqual(
                    ($0 as? LocalizedError)?.errorDescription,
                    "This Mac's braille table \u{201C}\(french)\u{201D} may have changed since liblouis 3.34.0 "
                        + "read the book, so TextMouth keeps the book's text as it was."
                )
            }
        }
    }

    // MARK: - A Bare Value The Mac's Pack Lacks

    /// A bare value the Mac's pack lacks, such as the `fr-bfu-g2.ctb` the iPhone stores (FR32), reads with VoiceOver's file of
    /// that name, keeps the value it was asked for, records and is held to this Mac's liblouis version, and translates as the
    /// `mac:` value of the same file does; one VoiceOver lacks too is refused as before.
    func testABareValueThePackLacksReadsWithVoiceOversFile() throws {
        try XCTSkipIf(BrailleTableCatalog.table(withID: french) == nil,
                      "This Mac does not offer its French contracted table (\(BrailleTableCatalog.macTablesFolder.path))")
        let bare = BrailleTableSource.parse(french).fileName
        XCTAssertNil(BrailleTableCatalog.bundled.first { $0.id == bare }, "the Mac's pack has English alone")
        let table = try XCTUnwrap(BrailleTableCatalog.table(withID: bare))
        XCTAssertEqual(table.id, bare)
        XCTAssertTrue(BrailleTableCatalog.readsFromMacFolder(bare))
        XCTAssertFalse(BrailleTableCatalog.readsFromMacFolder("en-ueb-g2.ctb"))
        let version = try XCTUnwrap(BrailleTableCatalog.currentMacLiblouisVersion(), "this Mac's tables name no version")
        XCTAssertEqual(BrailleTableCatalog.versionToRecord(forTable: bare), version)
        XCTAssertNoThrow(try BrailleBookReader.requireUnchangedTable(bare, recordedVersion: version))
        XCTAssertThrowsError(try BrailleBookReader.requireUnchangedTable(bare, recordedVersion: "2.0.0")) {
            XCTAssertEqual($0 as? BrailleTranslator.Failure, .changedTable(bare, then: "2.0.0", now: version))
        }
        XCTAssertNoThrow(try BrailleBookReader.requireUnchangedTable(bare, recordedVersion: nil))

        let work = try makeSandboxDirectory("MacBrailleBare")
        let print = "Le chat est sur la table."
        let named = try BrailleTranslator.translate([print], table: bare, direction: .printToBraille, workingIn: work)
        let mac = try BrailleTranslator.translate([print], table: french, direction: .printToBraille, workingIn: work)
        XCTAssertEqual(named, mac)
        XCTAssertFalse(named.joined().isEmpty)
        XCTAssertNil(BrailleTableCatalog.table(withID: "no-such-table.ctb"))
        XCTAssertThrowsError(try BrailleTranslator.translate([print], table: "no-such-table.ctb", direction: .printToBraille, workingIn: work)) {
            XCTAssertEqual($0 as? BrailleTranslator.Failure, .unknownTable("no-such-table.ctb"))
        }
    }

    // MARK: - A Mac Table That Is Gone

    /// A book whose Mac table is gone keeps its text: a rebuild that needs
    /// the table fails by its stored value and leaves the old content.md,
    /// and Book Info names the table by that value.
    func testABookWhoseMacTableIsGoneKeepsItsText() throws {
        let copy = try copyOfFormatSample("brf/grade2-short.brf")
        var book = try BraillePreferences.$tableForImports.withValue("en-ueb-g2.ctb") { try importedForTest(copy).book }
        let before = try lines(of: book)
        XCTAssertFalse(before.isEmpty)
        book.brailleTable = gone

        XCTAssertThrowsError(try MarkdownCacheService.generateReportedCacheContent(for: book)) {
            XCTAssertEqual($0 as? BrailleTranslator.Failure, .unknownTable(gone))
        }

        XCTAssertEqual(try lines(of: book), before)
        XCTAssertEqual(book.brailleCodeDescription, gone)
    }

    /// An import whose setting names a Mac table that is gone is refused by
    /// name, never read with another table, and leaves nothing behind.
    func testAnImportWithAGoneMacTableIsRefusedByName() throws {
        let copy = try copyOfFormatSample("brf/grade2-short.brf")
        let folderPath = "Mac Braille Import \(UUID().uuidString.prefix(8))"
        defer {
            try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
        }
        try BraillePreferences.$tableForImports.withValue(gone) {
            XCTAssertThrowsError(try FileImportService.importFileWithReport(from: copy, toFolder: folderPath)) {
                XCTAssertEqual(
                    $0.localizedDescription,
                    "Could not import \u{201C}grade2-short.brf\u{201D}. Reading its text failed: "
                        + "TextMouth has no braille table named \u{201C}\(gone)\u{201D}."
                )
            }
        }
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [], [])
    }

    // MARK: - Export's Options (review R4)

    /// Export's options start from the default table, and say so, when the
    /// Braille setting names one of this Mac's tables that this Mac cannot
    /// use: one no Mac has, or one its check refused this session. A usable
    /// setting is kept, and choosing another table forgets the replacement.
    func testExportStartsFromTheDefaultWhenTheSettingsMacTableCannotBeUsed() throws {
        BraillePreferences.$tableForImports.withValue(gone) {
            let options = BrailleExportOptions.standard()
            XCTAssertEqual(options.table, BrailleTableCatalog.defaultTableID)
            XCTAssertEqual(options.replacedTable, gone)
        }
        BraillePreferences.$tableForImports.withValue("en-us-g1.ctb") {
            XCTAssertEqual(BrailleExportOptions.standard(), BrailleExportOptions(table: "en-us-g1.ctb"))
        }
        if let offered = BrailleTableCatalog.offeredTables.first(where: { $0.source == .mac })?.id {
            let verdicts = MacBrailleTableCheck.Verdicts()
            _ = verdicts.verdict(for: offered) { .refused(.doesNotLoad) }
            MacBrailleTableCheck.$verdicts.withValue(verdicts) {
                BraillePreferences.$tableForImports.withValue(offered) {
                    XCTAssertEqual(BrailleExportOptions.standard().replacedTable, offered)
                }
            }
            BraillePreferences.$tableForImports.withValue(offered) {
                XCTAssertEqual(BrailleExportOptions.standard(), BrailleExportOptions(table: offered), "a table not yet checked is kept")
            }
        }
        var options = BrailleExportOptions(table: BrailleTableCatalog.defaultTableID, replacedTable: gone)
        options.table = "en-us-g1.ctb"
        XCTAssertNil(options.replacedTable)
        // The table is named by its file name when no Mac offers it, and by
        // its display name when this one does (review F6).
        XCTAssertEqual(
            BrailleExportWording.startsFromDefault(replacing: gone),
            "TextMouth can't use the braille table chosen in Settings, \u{201C}no-such-table-on-any-mac.ctb\u{201D}, "
                + "so this export starts from Unified English Braille, contracted (Grade 2)."
        )
        if let offered = BrailleTableCatalog.offeredTables.first(where: { $0.source == .mac }) {
            XCTAssertTrue(
                BrailleExportWording.startsFromDefault(replacing: offered.id).contains("\u{201C}\(offered.displayName)\u{201D}"),
                offered.id
            )
        }
    }

    // MARK: - An Export During a Check (review R5, F3)

    /// Whether a stand-in check has ended.
    private final class Ended {
        var value = false
    }

    /// The wait for the checks of tables just chosen lasts until none is
    /// running, a check started during the wait included, and ends at once
    /// when the export is stopped.
    @MainActor
    func testTheWaitLastsUntilNoCheckIsPendingOrTheExportStops() async {
        let checks = BrailleTableChoiceChecks.shared
        let first = Ended(), second = Ended()
        checks.run {
            try? await Task.sleep(nanoseconds: 100_000_000)
            first.value = true
            // A table chosen while the export waits.
            checks.run {
                try? await Task.sleep(nanoseconds: 200_000_000)
                second.value = true
            }
        }
        XCTAssertTrue(checks.isChecking)
        await checks.finished()
        XCTAssertTrue(first.value && second.value, "the wait ended before every check")
        XCTAssertFalse(checks.isChecking)

        let stopped = BookExportCancellation()
        stopped.cancel()
        let late = Ended()
        checks.run {
            try? await Task.sleep(nanoseconds: 300_000_000)
            late.value = true
        }
        await checks.finished(unless: stopped)
        XCTAssertFalse(late.value, "a stopped export waited for the check")
        await checks.finished()
    }

    /// An export waiting for a check is exporting, so Stop is offered, and
    /// Stop ends it before it writes anything; the dialog is then as it was.
    @MainActor
    func testWaitingForACheckIsPartOfExportingAndStopEndsIt() async throws {
        let world = try makeIntegrationWorld("Mac Braille Export Wait")
        let source = try makeSandboxDirectory("MacBrailleExportWaitSource").appendingPathComponent("Harbour Notes.md")
        try "# Harbour Notes\n\nThe tide turns at noon.\n".write(to: source, atomically: true, encoding: .utf8)
        let book = try world.importBook(from: source)
        let folder = try makeSandboxDirectory("MacBrailleExportWaitFolder")
        let model = BookExportModel(books: [book], destination: folder)
        // What the dialog's sheet does as it opens: list what the book holds.
        await model.load()
        XCTAssertTrue(model.canExport, "the dialog never became ready")

        let checks = BrailleTableChoiceChecks.shared
        checks.run { try? await Task.sleep(nanoseconds: 1_000_000_000) }
        let export = Task { await model.export() }
        for _ in 0..<200 where !model.isExporting {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(model.isExporting, "Stop is not offered while the export waits")
        model.stop()
        let outcome = await export.value
        XCTAssertNil(outcome)
        XCTAssertFalse(model.isExporting)
        XCTAssertTrue(model.canExport, "the dialog is not as it was")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        await checks.finished()
    }

    // MARK: - config.json

    /// config.json may name one of this Mac's tables, which is taken by its
    /// stored value without reading this Mac's tables (review R3): one no
    /// Mac has is kept too, and refused by name when an import uses it; a
    /// malformed one leaves the setting alone.
    @MainActor
    func testConfigJSONNamesAMacTable() throws {
        func decoded(_ value: String) throws -> String {
            try JSONDecoder().decode(ConfigService.AppConfig.self, from: Data(#"{"brailleTable": "\#(value)"}"#.utf8)).brailleTable
        }
        XCTAssertEqual(try decoded(gone), gone)
        XCTAssertEqual(try decoded("mac:../escape.ctb"), "")
        let defaults = try isolatedDefaults()
        let service = makeConfigService(fileURL: try makeConfigFileURL())
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: defaults, configService: service
        )
        var edit = service.config
        edit.brailleTable = "mac:../escape.ctb"
        settings.applyConfigChanges(edit)
        XCTAssertEqual(settings.brailleTable, "en-ueb-g2.ctb")
        edit.brailleTable = gone
        settings.applyConfigChanges(edit)
        XCTAssertEqual(settings.brailleTable, gone)
        XCTAssertEqual(BraillePreferences.table.read(from: defaults), gone)

        let spanish = "mac:es.tbl"
        try XCTSkipIf(BrailleTableCatalog.table(withID: spanish) == nil,
                      "This Mac does not offer its Spanish table (\(BrailleTableCatalog.macTablesFolder.path))")
        XCTAssertEqual(try decoded(spanish), spanish)
        edit.brailleTable = spanish
        settings.applyConfigChanges(edit)
        XCTAssertEqual(settings.brailleTable, spanish)
        XCTAssertEqual(BraillePreferences.table.read(from: defaults), spanish)
    }

    /// An iPhone's choice this Mac lacks survives the Mac's launch save: a bare table name this Mac has no table of (an
    /// iPhone's `en-nz-g2.ctb`, say) is not taken, the Mac keeps reading with its own table, and the save writes the file's
    /// value back as it was, until the table is changed on this Mac, which writes the Mac's own. A file that then names a
    /// table the Mac takes ends the hold.
    @MainActor
    func testAnIPhonesChoiceTheMacLacksSurvivesTheLaunchSave() throws {
        let theirs = "table-only-the-iphone-has.ctb"
        let url = try makeConfigFileURL()
        try Data(#"{"brailleTable": "\#(theirs)"}"#.utf8).write(to: url)
        let defaults = try isolatedDefaults()
        let service = makeConfigService(fileURL: url)
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: defaults, configService: service
        )
        // The file's value is kept as it is, never repaired to empty; the setting refuses it and keeps the Mac's own.
        XCTAssertEqual(service.config.brailleTable, theirs)
        settings.applyConfigChanges(service.config)
        XCTAssertEqual(settings.brailleTable, "en-ueb-g2.ctb")

        // What the launch's save writes, and what every later save of another setting writes.
        var written = service.config
        settings.writePreferences(into: &written)
        XCTAssertEqual(written.brailleTable, theirs, "the launch save handed the iPhone this Mac's table")
        settings.wordsPerMinute = 200
        settings.writePreferences(into: &written)
        XCTAssertEqual(written.brailleTable, theirs)

        // A change on this Mac replaces it, and stays replaced.
        settings.brailleTable = "en-us-g1.ctb"
        settings.writePreferences(into: &written)
        XCTAssertEqual(written.brailleTable, "en-us-g1.ctb")
        settings.writePreferences(into: &written)
        XCTAssertEqual(written.brailleTable, "en-us-g1.ctb")

        // The file naming a table this Mac takes ends the hold.
        var edit = written
        edit.brailleTable = theirs
        settings.applyConfigChanges(edit)
        edit.brailleTable = "en_US.tbl"
        settings.applyConfigChanges(edit)
        settings.writePreferences(into: &written)
        XCTAssertEqual(written.brailleTable, "en_US.tbl")
    }

    /// A table that says six dots but writes a character with eight, as the
    /// Mac's Swedish table writes «, fails the book's export naming the
    /// character, in a BRF and a PEF alike, rather than dropping the extra
    /// dots (review R1); text without it exports.
    func testAnEightDotCellFailsTheExportNamingTheCharacter() throws {
        let swedish = "mac:sv-g1.ctb"
        try XCTSkipIf(BrailleTableCatalog.table(withID: swedish) == nil,
                      "This Mac does not offer its Swedish table (\(BrailleTableCatalog.macTablesFolder.path))")
        let folder = try makeSandboxDirectory("MacBrailleEightDots")
        let book = ExportBookDetails(title: "Bok", author: nil, language: "sv")
        let quoted = try ExportDocumentWalker.document(fromMarkdown: "Han sa \u{00AB}hej\u{00BB} till dem.\n", book: book)
        let options = BrailleExportOptions(table: swedish)
        let sentence = "The braille table writes \u{201C}\u{00AB}\u{201D} as an eight-dot cell, but "
            + "TextMouth's BRF and PEF files are six-dot only."
        try MacBrailleTableCheck.$verdicts.withValue(MacBrailleTableCheck.Verdicts()) {
            XCTAssertThrowsError(try BRFExportWriter().write(
                quoted, options: options, to: folder.appendingPathComponent("bok.brf"), cancellation: BookExportCancellation()
            )) {
                XCTAssertEqual($0 as? TextExportError, TextExportError(sentence))
            }
            XCTAssertThrowsError(try PEFExportWriter().write(
                quoted, options: options, to: folder.appendingPathComponent("bok.pef"), cancellation: BookExportCancellation()
            )) {
                XCTAssertEqual($0 as? TextExportError, TextExportError(sentence))
            }
            let plain = try ExportDocumentWalker.document(fromMarkdown: "Han sa hej till dem.\n", book: book)
            XCTAssertNoThrow(try BRFExportWriter().write(
                plain, options: options, to: folder.appendingPathComponent("plain.brf"), cancellation: BookExportCancellation()
            ))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["plain.brf"])
    }

    /// A table that writes a rare symbol in eight-dot computer braille stays
    /// offered, and a book holding the symbol fails its export by name (the
    /// coordinator's decision on review F5): the Mac's Ethiopic and Mainland
    /// Chinese tables pass their check, yet write "@" with eight dots, so a
    /// book holding an e-mail address fails, naming "@", in a BRF and a PEF
    /// alike, and leaves no file.
    func testABookHoldingAnAtSignFailsItsExportByName() throws {
        guard let table = ["mac:gez.tbl", "mac:zh_CHN.tbl"].first(where: { BrailleTableCatalog.table(withID: $0) != nil }) else {
            throw XCTSkip("This Mac offers neither its Ethiopic nor its Mainland Chinese table (\(BrailleTableCatalog.macTablesFolder.path))")
        }
        let folder = try makeSandboxDirectory("MacBrailleAtSign")
        let note = try ExportDocumentWalker.document(
            fromMarkdown: "write to info@example.org\n", book: ExportBookDetails(title: "Note", author: nil, language: nil)
        )
        let options = BrailleExportOptions(table: table)
        let sentence = "The braille table writes \u{201C}@\u{201D} as an eight-dot cell, but TextMouth's BRF "
            + "and PEF files are six-dot only."
        try MacBrailleTableCheck.$verdicts.withValue(MacBrailleTableCheck.Verdicts()) {
            XCTAssertTrue(try MacBrailleTableCheck.check(table, workingIn: folder).isUsable, "\(table) is not offered")
            XCTAssertThrowsError(try BRFExportWriter().write(
                note, options: options, to: folder.appendingPathComponent("note.brf"), cancellation: BookExportCancellation()
            )) {
                XCTAssertEqual($0 as? TextExportError, TextExportError(sentence), table)
            }
            XCTAssertThrowsError(try PEFExportWriter().write(
                note, options: options, to: folder.appendingPathComponent("note.pef"), cancellation: BookExportCancellation()
            )) {
                XCTAssertEqual($0 as? TextExportError, TextExportError(sentence), table)
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// An export with a Mac table that is gone is refused by name.
    func testAnExportWithAGoneMacTableIsRefusedByName() throws {
        let folder = try makeSandboxDirectory("MacBrailleExport")
        XCTAssertThrowsError(try BrailleDocumentWriter.brf(
            of: [.paragraph(text: "Words.")], options: BrailleExportOptions(table: gone), workingIn: folder
        )) {
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "TextMouth has no braille table named \u{201C}\(gone)\u{201D}.")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }
}
