import ApplicationServices
import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthExport

/// Share or Save to a Folder on the Export screen (FR72): the choice, its default and its memory; the folder an
/// export for sharing is written to, made and cleared; the decision to open the share sheet; and the screen's controls
/// as VoiceOver reads them. No test opens a real sharing picker or share sheet: only the decision to is tested.
@MainActor
final class BookExportShareTests: XCTestCase {

    // MARK: - The Choice and Its Memory

    /// Share is the choice until one is made.
    func testShareIsTheDefault() {
        XCTAssertEqual(BookExportPreferences.mode.read(from: makeDefaults("Default")), .share)
    }

    /// A Library row and File > Export must both offer the saved Share or
    /// Save choice. A plain model without a sharing service hides it.
    func testLibraryExportOffersSharingForOneOrSeveralBooks() throws {
        let world = try makeIntegrationWorld("Library Export Choice")
        let book = try world.importBook(from: writeSource())
        let other = try world.makeSilentAudioBook(title: "Tram routes", trackDurations: [1])
        for books in [[book], [book, other]] {
            let model = LibraryExportSupport.model(for: books, in: world.library, fromReadingList: false)
            XCTAssertTrue(model.offersSharing)
            XCTAssertEqual(model.books.map(\.id), books.map(\.id))
        }
    }

    /// A choice made is remembered, as a new screen reads it; a stored value no case names reads as the default.
    func testTheChoiceIsRemembered() throws {
        let defaults = makeDefaults("Memory")
        BookExportPreferences.mode.write(.saveToFolder, to: defaults)
        XCTAssertEqual(BookExportPreferences.mode.read(from: defaults), .saveToFolder)
        XCTAssertEqual(BookExportModel(books: [], sharing: sharing(defaults)).mode, .saveToFolder)

        defaults.set("somethingLater", forKey: BookExportPreferences.mode.key)
        XCTAssertEqual(BookExportPreferences.mode.read(from: defaults), .share)
    }

    /// The model starts as Share, saves each choice, and ignores one that is no change.
    func testTheModelStartsAsShareAndSavesTheChoice() {
        let defaults = makeDefaults("Model")
        let model = BookExportModel(books: [], sharing: sharing(defaults))
        XCTAssertEqual(model.mode, .share)
        XCTAssertTrue(model.offersSharing)
        XCTAssertTrue(model.isSharing)

        model.setMode(.saveToFolder)

        XCTAssertEqual(model.mode, .saveToFolder)
        XCTAssertFalse(model.isSharing)
        XCTAssertEqual(BookExportPreferences.mode.read(from: defaults), .saveToFolder)
    }

    /// Naming a folder at launch overrides a saved choice only for the sheet that opens.
    func testAStartingChoiceAppliesToThisScreenOnly() {
        let defaults = makeDefaults("Launch choice")
        BookExportPreferences.mode.write(.share, to: defaults)
        var launch = sharing(defaults)
        launch.initialMode = .saveToFolder
        XCTAssertEqual(BookExportModel(books: [], sharing: launch).mode, .saveToFolder)
        XCTAssertEqual(BookExportModel(books: [], sharing: sharing(defaults)).mode, .share)
    }

    /// A model made without what sharing needs offers only saving, as every model did before.
    func testAModelWithoutSharingOnlySaves() {
        let model = BookExportModel(books: [])
        XCTAssertFalse(model.offersSharing)
        XCTAssertFalse(model.isSharing)
        model.setMode(.share)
        XCTAssertEqual(model.mode, .saveToFolder)
    }

    /// The share sheet opens only for Share with something written, from a screen still open.
    func testTheDecisionToOpenTheShareSheet() {
        XCTAssertTrue(BookExportSharing.shouldOpenShareSheet(mode: .share, exportedCount: 1, screenIsOpen: true))
        XCTAssertFalse(BookExportSharing.shouldOpenShareSheet(mode: .share, exportedCount: 0, screenIsOpen: true))
        XCTAssertFalse(BookExportSharing.shouldOpenShareSheet(mode: .saveToFolder, exportedCount: 3, screenIsOpen: true))
        XCTAssertFalse(BookExportSharing.shouldOpenShareSheet(mode: .share, exportedCount: 1, screenIsOpen: false))
    }

    // MARK: - The Folder a Share Is Written To

    /// Each export gets a new, empty folder under the root, which clearing removes with what it holds.
    func testTheStagingFolderIsMadeAndCleared() throws {
        let staging = BookExportStaging(root: try makeSandboxDirectory("Share Staging").appendingPathComponent("Root"))

        let first = try staging.makeFolder()
        let second = try staging.makeFolder()
        try Data("x".utf8).write(to: first.appendingPathComponent("file.txt"))

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.deletingLastPathComponent().standardizedFileURL, staging.root.standardizedFileURL)
        staging.clear(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path), "another export's folder is left")
    }

    /// Clearing removes only a folder made under the root, never one given from elsewhere.
    func testClearingNeverRemovesAFolderOutsideTheRoot() throws {
        let sandbox = try makeSandboxDirectory("Share Staging Outside")
        let staging = BookExportStaging(root: sandbox.appendingPathComponent("Root"))
        let outside = sandbox.appendingPathComponent("Keep", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        staging.clear(outside)

        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    /// A folder an earlier run left, older than a day, is swept as a new one is made; a newer one stays.
    func testStaleStagingFoldersAreSwept() throws {
        let staging = BookExportStaging(root: try makeSandboxDirectory("Share Staging Stale").appendingPathComponent("Root"))
        let old = try staging.makeFolder()
        let recent = try staging.makeFolder()

        staging.removeStaleFolders(now: Date().addingTimeInterval(2 * 24 * 60 * 60))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: recent.path), "both are older than a day by then")

        let fresh = try staging.makeFolder()
        staging.removeStaleFolders()
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path), "a folder made now is not stale")
    }

    /// No removal goes through a staging root that is a symbolic link, and no folder is made through one; under a real
    /// root, only folders named as a share names them are ever removed, by the sweep or by clearing.
    func testRemovalsNeverFollowALinkOrTakeAnotherName() throws {
        let sandbox = try makeSandboxDirectory("Share Staging Link")
        let later = Date().addingTimeInterval(2 * 24 * 60 * 60)
        // Somewhere else, a folder named as a staging folder would be, which a link at the root points to.
        let elsewhere = sandbox.appendingPathComponent("Elsewhere", isDirectory: true)
        let victim = elsewhere.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: victim, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: sandbox.appendingPathComponent("Linked").path, withDestinationPath: elsewhere.path)
        let linked = BookExportStaging(root: sandbox.appendingPathComponent("Linked", isDirectory: true))

        linked.removeStaleFolders(now: later)
        linked.clear(linked.root.appendingPathComponent(victim.lastPathComponent, isDirectory: true))
        XCTAssertThrowsError(try linked.makeFolder(), "a folder was made through a linked root")
        XCTAssertTrue(FileManager.default.fileExists(atPath: victim.path), "a removal went through a linked root")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).count, 1)

        let staging = BookExportStaging(root: sandbox.appendingPathComponent("Root", isDirectory: true))
        let own = try staging.makeFolder()
        let other = staging.root.appendingPathComponent("Keep", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        staging.removeStaleFolders(now: later)
        staging.clear(other)
        XCTAssertFalse(FileManager.default.fileExists(atPath: own.path), "a share's old folder was not swept")
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "what no share made was removed")
    }

    // MARK: - Exporting for Sharing

    /// With Share, the files are written to the app's own folder, not the folder chosen; the share sheet is asked for
    /// with them, the end says so, and they are removed once the sheet is done.
    func testExportingForSharingWritesToTheStagingFolderThenClearsIt() async throws {
        let world = try makeIntegrationWorld("Export Share")
        let book = try world.importBook(from: writeSource())
        let chosen = try makeSandboxDirectory("Export Share Chosen")
        let staging = BookExportStaging(root: try makeSandboxDirectory("Export Share Staging").appendingPathComponent("Root"))
        let model = BookExportModel(
            books: [book], library: world.library, destination: chosen,
            sharing: BookExportSharing(preferences: makeDefaults("Export"), staging: staging)
        )
        await model.load()
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        let exported = await model.export()
        let outcome = try XCTUnwrap(exported)

        let files = try XCTUnwrap(model.filesToShare)
        XCTAssertEqual(files, outcome.exported)
        XCTAssertFalse(files.isEmpty)
        for file in files {
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
            XCTAssertEqual(file.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL, staging.root.standardizedFileURL)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: chosen.path), [], "the folder chosen is not written to")
        XCTAssertTrue(model.lastExportWasShared)
        XCTAssertEqual(announcements.messages.count, 1)
        XCTAssertTrue(announcements.messages[0].hasSuffix("to the share sheet."), announcements.messages[0])
        XCTAssertFalse(model.canExport, "a new export could begin, and remove these files, while the share sheet has them")

        model.sharingEnded()

        XCTAssertNil(model.filesToShare)
        XCTAssertTrue(model.canExport, "Share… stayed dimmed once the share sheet was done")
        for file in files {
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "cleared once the share sheet is done")
        }
    }

    /// A share that ends once its screen has closed, as one under way when the dialog or the sheet goes, offers nothing
    /// and leaves nothing staged: no screen is left to open the share sheet, and nothing else would remove its files.
    func testAShareEndingAfterItsScreenClosedLeavesNothingStaged() async throws {
        let world = try makeIntegrationWorld("Export Share Closed")
        let book = try world.importBook(from: writeSource())
        let staging = BookExportStaging(root: try makeSandboxDirectory("Export Share Closed Staging").appendingPathComponent("Root"))
        let model = BookExportModel(
            books: [book], library: world.library,
            sharing: BookExportSharing(preferences: makeDefaults("Closed"), staging: staging)
        )
        await model.load()

        model.screenClosed()
        let exported = await model.export()
        let outcome = try XCTUnwrap(exported)

        XCTAssertFalse(outcome.exported.isEmpty, "nothing was written, so nothing was tested")
        XCTAssertNil(model.filesToShare, "the share sheet was asked for with no screen to open it")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.root.path), [], "the files were left staged")
    }

    /// Sharing needs no folder chosen: Export is available with none, which a saving export waits for.
    func testSharingNeedsNoFolderChosen() async throws {
        let world = try makeIntegrationWorld("Export Share No Folder")
        let book = try world.importBook(from: writeSource())
        let model = BookExportModel(
            books: [book], destinationIsChosen: false,
            sharing: sharing(makeDefaults("NoFolder"))
        )
        await model.load()

        XCTAssertTrue(model.canExport)
        model.setMode(.saveToFolder)
        XCTAssertFalse(model.canExport, "saving waits for a folder")
    }

    /// With Save to a Folder, the export is as it was: written to the folder chosen, nothing to share, nothing staged.
    func testSavingWritesToTheChosenFolderAndOffersNothingToShare() async throws {
        let world = try makeIntegrationWorld("Export Share Save")
        let book = try world.importBook(from: writeSource())
        let chosen = try makeSandboxDirectory("Export Share Save Chosen")
        let defaults = makeDefaults("Save")
        BookExportPreferences.mode.write(.saveToFolder, to: defaults)
        let staging = BookExportStaging(root: try makeSandboxDirectory("Export Share Save Staging").appendingPathComponent("Root"))
        let model = BookExportModel(
            books: [book], library: world.library, destination: chosen,
            sharing: BookExportSharing(preferences: defaults, staging: staging)
        )
        await model.load()
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        let exported = await model.export()
        _ = try XCTUnwrap(exported)

        XCTAssertNil(model.filesToShare)
        XCTAssertFalse(model.lastExportWasShared)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: chosen.path).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.root.path), "no folder was staged")
        XCTAssertTrue(announcements.messages[0].contains(BookExportWording.folderName(of: chosen)))
    }

    // MARK: - The Words

    /// The iPhone's Export button is Share… with its own hint while the choice is Share, and Export otherwise.
    func testThePhoneBarSaysShareOrExport() {
        let sharingBar = PhoneExportOffer.bar(stage: .ready, canExport: true, isSharing: true)
        XCTAssertEqual(sharingBar.export.title, BookExportWording.shareTitle)
        XCTAssertEqual(sharingBar.export.hint, BookExportWording.shareHint)
        XCTAssertTrue(sharingBar.export.isEnabled)

        let savingBar = PhoneExportOffer.bar(stage: .ready, canExport: true)
        XCTAssertEqual(savingBar.export.title, BookExportWording.exportTitle)
        XCTAssertEqual(savingBar.export.hint, BookExportWording.exportHint)
    }

    /// The choice's words: the label, each value, and a hint that says what each does.
    func testTheChoiceWords() {
        XCTAssertEqual(BookExportWording.modeLabel, "Share or save")
        XCTAssertEqual(BookExportMode.allCases.map(\.name), ["Share", "Save to a Folder"])
        XCTAssertTrue(BookExportWording.modeHint.contains("share sheet"))
        XCTAssertTrue(BookExportWording.shareHint.contains("share sheet"))
        XCTAssertEqual(BookExportWording.shareTitle, "Share…")
    }

    // MARK: - The Screen

    /// The screen draws the choice as one pop-up, "Share or save", valued Share, with its hint, first; with Share the
    /// folder line is gone and the button is Share…, and with Save to a Folder both come back.
    /// It reads as an accessibility client, as VoiceOver does, which needs no in-process gate (TL33).
    func testTheScreenDrawsTheChoiceAndFollowsIt() async throws {
        let world = try makeIntegrationWorld("Export Share Screen")
        let book = try world.importBook(from: writeSource())
        let model = BookExportModel(
            books: [book], destination: try makeSandboxDirectory("Export Share Screen Folder"),
            sharing: sharing(makeDefaults("Screen"))
        )
        await model.load()

        withHostedView(BookExportSheet(model: model, close: {}), until: { self.clientPopUps(in: $0).count == 1 }) { hostingView in
            let picker = clientPopUps(in: hostingView).first
            XCTAssertEqual(picker?.label, "Share or save")
            XCTAssertEqual(picker?.titleOfSelectedItem, "Share")
            XCTAssertEqual(picker?.control.text(kAXHelpAttribute), BookExportWording.modeHint)
            XCTAssertEqual(button(labelled: "Share…", in: hostingView)?.text(kAXHelpAttribute), BookExportWording.shareHint)
            XCTAssertNil(button(labelled: BookExportWording.chooseFolderTitle, in: hostingView), "no folder to choose")

            model.setMode(.saveToFolder)
            XCTAssertTrue(waitUntil(timeout: 5) {
                hostingView.layoutSubtreeIfNeeded()
                return self.button(labelled: BookExportWording.chooseFolderTitle, in: hostingView) != nil
            }, "Save to a Folder brings the folder row back")
            XCTAssertEqual(clientPopUps(in: hostingView).first?.titleOfSelectedItem, "Save to a Folder")
            XCTAssertEqual(
                button(labelled: BookExportWording.exportTitle, in: hostingView)?.text(kAXHelpAttribute),
                BookExportWording.exportHint
            )
        }
    }

    /// The choice is a menu VoiceOver opens: it lists Share then Save to a Folder, and choosing the second is
    /// remembered. A menu opens on the screen, so only on a GitHub runner.
    func testTheChoiceIsMadeFromItsMenu() async throws {
        try skipUnlessMenusMayOpen()
        let world = try makeIntegrationWorld("Export Share Menu")
        let book = try world.importBook(from: writeSource())
        let defaults = makeDefaults("Menu")
        let model = BookExportModel(
            books: [book], destination: try makeSandboxDirectory("Export Share Menu Folder"), sharing: sharing(defaults)
        )
        await model.load()

        withHostedView(BookExportSheet(model: model, close: {}), until: { self.clientPopUps(in: $0).count == 1 }) { hostingView in
            let picker = clientPopUps(in: hostingView)[0]
            XCTAssertEqual(picker.itemTitles, ["Share", "Save to a Folder"])
            picker.menu?.performActionForItem(at: 1)
            XCTAssertTrue(waitUntil(timeout: 5) { model.mode == .saveToFolder })
        }
        XCTAssertEqual(BookExportPreferences.mode.read(from: defaults), .saveToFolder)
    }

    // MARK: - Helpers

    /// A new, empty preferences store for one test.
    private func makeDefaults(_ name: String) -> UserDefaults {
        makeSandboxedPreferences("BookExportShareTests.\(name)")
    }

    /// Sharing that remembers in `defaults` and stages in a sandbox folder.
    private func sharing(_ defaults: UserDefaults) -> BookExportSharing {
        let root = (try? makeSandboxDirectory("Share Staging Root"))?.appendingPathComponent("Root")
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Share Staging Root")
        return BookExportSharing(preferences: defaults, staging: BookExportStaging(root: root))
    }

    /// A button of the hosted screen named `label`, as VoiceOver finds it.
    private func button(labelled label: String, in view: NSView) -> ClientControl? {
        clientControls(in: view).first { $0.role == "AXButton" && $0.label == label }
    }

    /// A small Markdown book to export.
    private func writeSource() throws -> URL {
        let file = try makeSandboxDirectory("Export Share Source").appendingPathComponent("Harbour Pilots.md")
        try Data("# First\n\nOne two three.\n".utf8).write(to: file)
        return file
    }
}
