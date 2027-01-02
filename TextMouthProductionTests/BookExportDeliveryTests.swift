import os
import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

/// Filesystem errors can reach a caller through NSError even when the
/// original throw used a Swift wrapper. Match both fields, including for
/// writes of a transcript that use the export's exclusive move.
func XCTAssertExportFileError(
    _ error: Error, _ expected: Error, _ message: String = "",
    file: StaticString = #filePath, line: UInt = #line
) {
    let actual = error as NSError
    let wanted = expected as NSError
    XCTAssertEqual(actual.domain, wanted.domain, message, file: file, line: line)
    XCTAssertEqual(actual.code, wanted.code, message, file: file, line: line)
}

/// How an export puts each file into the folder chosen (FR31, `BookExportDelivery`):
/// the iPhone's coordinated copy never replaces anything, copies a folder
/// whole, numbers a taken name, and leaves no scratch folder behind, however
/// the export ends. One file serves both apps' test bundles: the Mac's host
/// tests the iPhone's copy too, and the iPhone runs it where it is used.
///
/// Every file lives in a sandbox folder of the test's own; nothing reaches the
/// user's files.
final class BookExportDeliveryTests: XCTestCase {

    /// Conversions hold the details chosen at planning time. A correction
    /// for a second export leaves the first intact, and equality compares
    /// independently planned values as well as copies.
    func testAChangedConversionKeepsTheOriginalBookDetails() {
        let url = URL(fileURLWithPath: "/books/content.md")
        let details = ExportBookDetails(title: "Invoice register", seriesNumber: "3")
        let original = BookExportFile.Source.converted(from: url, book: details, by: .markdown)
        var copy = original
        guard case .converted(let source, var corrected, let conversion) = copy else {
            return XCTFail("Expected a converted file")
        }
        corrected.seriesNumber = "4"
        copy = .converted(from: source, book: corrected, by: conversion)
        XCTAssertNotEqual(copy, original)
        XCTAssertEqual(original, .converted(from: url, book: details, by: .markdown))
        XCTAssertEqual(copy.url, url)
    }

    // MARK: - The copy itself

    /// Both app targets use the same open handle for tags and packets.
    /// Creating the file cannot take even a dangling link's name.
    func testATaggedFileNeedsAFreeNameAndKeepsItsHandle() throws {
        let folder = try makeSandboxDirectory("Tagged file")
        let file = folder.appendingPathComponent("Speech.mp3")
        let link = folder.appendingPathComponent("Link.mp3")
        let files = FileManager.default
        try files.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try BookExportService.TaggedFile(at: link, header: Data())) { error in
            XCTAssertExportFileError(error, CocoaError(.fileWriteFileExists))
        }
        XCTAssertFalse(files.fileExists(atPath: file.path))

        let output = try BookExportService.TaggedFile(at: file, header: Data("tag".utf8))
        XCTAssertThrowsError(try BookExportService.TaggedFile(at: file, header: Data()))
        try output.handle.write(contentsOf: Data("audio".utf8))
        try output.finish()
        XCTAssertEqual(try Data(contentsOf: link), Data("tagaudio".utf8))
    }

    /// A file is copied to a free name whole, and its source stays where it
    /// was for the export to remove with its scratch folder.
    func testTheCoordinatedCopyDeliversAFileToAFreeName() throws {
        let folder = try makeSandboxDirectory("Delivery Copy")
        let source = folder.appendingPathComponent("source.txt")
        let target = folder.appendingPathComponent("target.txt")
        try Data("new".utf8).write(to: source)

        try BookExportDelivery.coordinatedCopy.deliver(source, target, BookExportCancellation())

        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "new")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "new", "the copy leaves the scratch file to the export")
    }

    /// The copy refuses a name that is taken, as the Mac's move does: it
    /// throws `fileWriteFileExists`, and the file there keeps its bytes.
    func testTheCoordinatedCopyNeverReplacesAFile() throws {
        let folder = try makeSandboxDirectory("Delivery Refuse")
        let source = folder.appendingPathComponent("source.txt")
        let target = folder.appendingPathComponent("target.txt")
        try Data("new".utf8).write(to: source)
        try Data("Someone else's".utf8).write(to: target)

        XCTAssertThrowsError(try BookExportDelivery.coordinatedCopy.deliver(source, target, BookExportCancellation())) { error in
            XCTAssertExportFileError(error, CocoaError(.fileWriteFileExists))
        }

        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "Someone else's")
    }

    /// A successful write to an open file need not reach the name the
    /// listener chose. An export must not claim another app's replacement
    /// as its own, or let a move across disks discard the original.
    func testACopyThatLosesItsNameBeforeItFinishesFails() throws {
        let folder = try makeSandboxDirectory("Delivery Changed")
        let file = folder.appendingPathComponent("source.txt")
        let package = folder.appendingPathComponent("package.rtfd", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: package, withIntermediateDirectories: false)
        try Data("new".utf8).write(to: file)
        try Data("new".utf8).write(to: package.appendingPathComponent("TXT.rtf"))

        for source in [file, package] {
            let target = folder.appendingPathComponent("copy-" + source.lastPathComponent)
            let moved = folder.appendingPathComponent("moved-" + source.lastPathComponent)
            XCTAssertThrowsError(
                try BookExportService.copyExclusively(source, to: target) { _, made, copy in
                    try copy()
                    try manager.moveItem(at: made, to: moved)
                    try Data("Someone else's".utf8).write(to: made, options: .withoutOverwriting)
                }
            ) { error in
                XCTAssertExportFileError(error, CocoaError(.fileWriteFileExists))
            }
            XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "Someone else's")
            XCTAssertTrue(manager.fileExists(atPath: source.path))
        }
    }

    /// One file in the root and one nested file make a failure on the
    /// second write exercise both the file and folder cleanup.
    private func makePackage(in folder: URL) throws -> URL {
        let package = folder.appendingPathComponent("package.rtfd", isDirectory: true)
        let images = package.appendingPathComponent("Images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try Data("Export".utf8).write(to: package.appendingPathComponent("TXT.rtf"))
        try Data("Cover".utf8).write(to: images.appendingPathComponent("cover.txt"))
        return package
    }

    /// An app can save a file inside the new folder before we get to
    /// that name. Refusing it must leave the file that caused the refusal.
    func testAPackageCollisionKeepsTheOtherAppsFile() throws {
        let folder = try makeSandboxDirectory("Delivery Collision")
        let package = try makePackage(in: folder)
        let target = folder.appendingPathComponent("copy.rtfd", isDirectory: true)
        let taken = target.appendingPathComponent("TXT.rtf")

        XCTAssertThrowsError(
            try BookExportService.copyExclusively(package, to: target) { _, _, copy in
                try Data("Another save".utf8).write(to: taken, options: .withoutOverwriting)
                try copy()
            }
        ) { error in
            XCTAssertExportFileError(error, CocoaError(.fileWriteFileExists))
        }
        XCTAssertEqual(try String(contentsOf: taken, encoding: .utf8), "Another save")
    }

    /// A replacement inside a folder can arrive after we close the file.
    /// Refuse to report it as ours, and undo only our own writes even if
    /// another error, such as a full volume, ends the copy first.
    func testAPackageCopyProtectsAReplacementInsideIt() throws {
        let folder = try makeSandboxDirectory("Delivery Nested Save")
        let package = try makePackage(in: folder)
        let manager = FileManager.default

        for full in [true, false] {
            let target = folder.appendingPathComponent(full ? "full.rtfd" : "changed.rtfd", isDirectory: true)
            let cover = target.appendingPathComponent("Images/cover.txt")
            let held = folder.appendingPathComponent(full ? "held1.txt" : "held2.txt")
            XCTAssertThrowsError(
                try BookExportService.copyExclusively(package, to: target) { _, _, copy in
                    try copy()
                    try manager.moveItem(at: cover, to: held)
                    try Data("Another save".utf8).write(to: cover, options: .withoutOverwriting)
                    if full { throw POSIXError(.ENOSPC) }
                }
            ) { error in
                if full {
                    XCTAssertExportFileError(error, POSIXError(.ENOSPC))
                } else {
                    XCTAssertExportFileError(error, CocoaError(.fileWriteFileExists))
                }
            }
            XCTAssertEqual(try String(contentsOf: cover, encoding: .utf8), "Another save")
            XCTAssertEqual(try String(contentsOf: held, encoding: .utf8), "Cover")
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: target.path), ["Images"])
        }
    }

    /// An editor can also save into the file we just wrote, keeping its
    /// file number. Neither a late failure nor success can claim the edit.
    func testACopyLeavesAnEditMadeInPlaceAlone() throws {
        let folder = try makeSandboxDirectory("Delivery Edit In Place")
        let package = try makePackage(in: folder)
        let other = Data("A longer edit".utf8)
        for inPackage in [false, true] {
            let source = inPackage ? package : package.appendingPathComponent("TXT.rtf")
            for full in [false, true] {
                let target = folder.appendingPathComponent(UUID().uuidString, isDirectory: inPackage)
                let changed = inPackage ? target.appendingPathComponent("TXT.rtf") : target
                XCTAssertThrowsError(
                    try BookExportService.copyExclusively(source, to: target) { _, _, copy in
                        try copy()
                        let file = try FileHandle(forWritingTo: changed)
                        try file.write(contentsOf: other)
                        try file.close()
                        if full { throw POSIXError(.ENOSPC) }
                    }
                ) { error in
                    if full {
                        XCTAssertExportFileError(error, POSIXError(.ENOSPC))
                    } else {
                        XCTAssertExportFileError(error, CocoaError(.fileWriteFileExists))
                    }
                }
                XCTAssertEqual(try Data(contentsOf: changed), other)
            }
        }
    }

    /// A failed close in a subfolder must leave neither an incomplete
    /// package nor an empty folder at the name a retry would choose.
    func testAPackageCopyUndoesItsOwnFilesOnAFailedClose() throws {
        let folder = try makeSandboxDirectory("Delivery Package Full")
        let package = try makePackage(in: folder)
        let target = folder.appendingPathComponent("copy.rtfd", isDirectory: true)
        let manager = FileManager.default
        var closes = 0
        XCTAssertThrowsError(
            try BookExportService.copyExclusively(package, to: target, closeFile: { descriptor in
                let result = Darwin.close(descriptor)
                closes += 1
                guard closes == 2 else { return result }
                errno = ENOSPC
                return -1
            })
        ) { error in
            XCTAssertExportFileError(error, POSIXError(.ENOSPC))
        }
        XCTAssertEqual(closes, 2)
        XCTAssertFalse(manager.fileExists(atPath: target.path))
    }

    /// A folder, such as an RTFD package or an audiobook's tracks, is copied
    /// with everything in it, including nested folders and relative links.
    func testTheCoordinatedCopyCopiesAFolderWhole() throws {
        let folder = try makeSandboxDirectory("Delivery Folder")
        let package = try makePackage(in: folder)
        let manager = FileManager.default
        try manager.createSymbolicLink(atPath: package.appendingPathComponent("link").path, withDestinationPath: "TXT.rtf")
        let copy = folder.appendingPathComponent("copy.rtfd", isDirectory: true)

        try BookExportDelivery.coordinatedCopy.deliver(package, copy, BookExportCancellation())

        XCTAssertEqual(try String(contentsOf: copy.appendingPathComponent("TXT.rtf"), encoding: .utf8), "Export")
        XCTAssertEqual(try String(contentsOf: copy.appendingPathComponent("Images/cover.txt"), encoding: .utf8), "Cover")
        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: copy.appendingPathComponent("link").path), "TXT.rtf")
    }

    /// The iPhone's scratch folder is inside the app's temporary folder, new
    /// and empty each time, and asks the system for no folder near the target.
    func testTheCoordinatedCopyMakesItsScratchFolderInTheTemporaryFolder() throws {
        let target = try makeSandboxDirectory("Delivery Scratch").appendingPathComponent("target.txt")

        let first = try BookExportDelivery.coordinatedCopy.makeScratchFolder(target)
        let second = try BookExportDelivery.coordinatedCopy.makeScratchFolder(target)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.deletingLastPathComponent().standardizedFileURL, FileManager.default.temporaryDirectory.standardizedFileURL)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: first.path), [])
    }

    /// The copy makes the folder of its target, and the folders above it, under the coordinator, as the move makes them
    /// (a book's folder, a track folder): the target may be several folders down in a folder that holds none of them.
    func testTheCoordinatedCopyMakesTheFoldersOfItsTarget() throws {
        let folder = try makeSandboxDirectory("Delivery Folders")
        let source = folder.appendingPathComponent("source.txt")
        try Data("new".utf8).write(to: source)
        let target = folder.appendingPathComponent("Book/Tracks/01.txt")

        try BookExportDelivery.coordinatedCopy.deliver(source, target, BookExportCancellation())

        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "new")
    }

    /// A Stop already pressed delivers nothing and makes no folder: the copy throws `CancellationError` first. (A Stop
    /// that comes while a coordination waits on a file provider cancels it through the export's cancellation; a test
    /// has no provider to hold one.)
    func testAStoppedCopyDeliversNothingAndMakesNoFolder() throws {
        let folder = try makeSandboxDirectory("Delivery Stopped")
        let source = folder.appendingPathComponent("source.txt")
        try Data("new".utf8).write(to: source)
        let target = folder.appendingPathComponent("Book/01.txt")
        let stop = BookExportCancellation()
        stop.cancel()

        XCTAssertThrowsError(try BookExportDelivery.coordinatedCopy.deliver(source, target, stop)) { error in
            XCTAssertTrue(error is CancellationError, "\(error)")
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Book").path))
    }

    /// A Stop that comes between the copy's two coordinations, after the folder is made and before the file is, lands no
    /// file: the copy throws `CancellationError` and the target is not made.
    func testAStopBetweenTheTwoCoordinationsLandsNoFile() throws {
        let folder = try makeSandboxDirectory("Delivery Stopped Between")
        let source = folder.appendingPathComponent("source.txt")
        try Data("new".utf8).write(to: source)
        let target = folder.appendingPathComponent("Book/01.txt")
        let stop = BookExportCancellation()

        XCTAssertThrowsError(
            try BookExportDelivery.copyCoordinated(source, to: target, cancellation: stop, betweenCoordinations: { stop.cancel() })
        ) { error in
            XCTAssertTrue(error is CancellationError, "\(error)")
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "A file landed after Stop")
    }

    // MARK: - The scratch folders an earlier run left

    /// The sweep removes the scratch folders last changed more than a day before now, and leaves a newer one, a folder
    /// with a similar name, one of another name, and a file of the name.
    func testTheSweepRemovesOnlyTheStaleScratchFolders() throws {
        let temporary = try makeSandboxDirectory("Delivery Sweep")
        let prefix = BookExportDelivery.scratchFolderPrefix
        let now = Date()
        /// Make the file or folder and date it as the abandoned export would be.
        func make(_ name: String, changed: Date, isFolder: Bool = true) throws -> URL {
            let url = temporary.appendingPathComponent(name, isDirectory: isFolder)
            if isFolder {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try Data("x".utf8).write(to: url)
            }
            try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: url.path)
            return url
        }
        let stale = try make(prefix + UUID().uuidString, changed: now.addingTimeInterval(-2 * 24 * 60 * 60))
        let fresh = try make(prefix + UUID().uuidString, changed: now.addingTimeInterval(-60 * 60))
        let notes = try make(prefix + "Notes", changed: now.addingTimeInterval(-9 * 24 * 60 * 60))
        let other = try make("Another folder", changed: now.addingTimeInterval(-9 * 24 * 60 * 60))
        let file = try make(prefix + UUID().uuidString, changed: now.addingTimeInterval(-9 * 24 * 60 * 60), isFolder: false)

        BookExportDelivery.removeStaleScratchFolders(in: temporary, now: now)

        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path), "a stale scratch folder was left")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path), "a scratch folder of the last hour was removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: notes.path), "a folder with only the same prefix was removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "a folder of another name was removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "a file was removed")
    }

    /// An export starts by sweeping, through its delivery, and the Mac's delivery has nothing to sweep.
    func testAnExportSweepsThroughItsDeliveryAndTheMacsHasNothingToSweep() throws {
        let sandbox = try makeSandboxDirectory("Delivery Sweep Asked")
        let asked = ScratchRecord()
        let sweeping = BookExportDelivery(
            makeScratchFolder: BookExportDelivery.coordinatedCopy.makeScratchFolder,
            deliver: BookExportDelivery.coordinatedCopy.deliver,
            removeStaleScratchFolders: { asked.note(sandbox) }
        )

        sweeping.removeStaleScratchFolders()
        BookExportDelivery.moving.removeStaleScratchFolders()

        XCTAssertEqual(asked.folders, [sandbox], "the delivery was not asked to sweep, or the Mac's was")
    }

    // MARK: - An export through each delivery

    /// A CUE sheet for tracks joined into one recording needs the actual
    /// numbered name, with each chapter at its converted time. A file at
    /// that name that the export did not deliver must never be linked.
    func testTheSheetNamesOnlyTheJoinedRecordingThatLanded() throws {
        let folder = try makeSandboxDirectory("Joined Recording")
        let sheet = folder.appendingPathComponent("Minutes.cue")
        let original = folder.appendingPathComponent("Minutes.m4b")
        try Data("older".utf8).write(to: original)
        // List two real paths so the conversion plans a joined recording.
        // The listing reads names and sizes only, never the audio itself.
        let tracks = folder.appendingPathComponent("Tracks", isDirectory: true)
        try FileManager.default.createDirectory(at: tracks, withIntermediateDirectories: false)
        try Data([1]).write(to: tracks.appendingPathComponent("Vote.wav"))
        try Data([2]).write(to: tracks.appendingPathComponent("Result.wav"))
        let book = Book(title: "Minutes", format: .audio, filePath: tracks.path, md5Hash: "")
        let offer = BookExportService.offer(for: book)
        XCTAssertEqual(offer.item(.audio)?.files.count, 2)
        let plan = BookExportService.plan(
            [offer], kinds: [.audio, .headings], conversions: [.audio: .audio(AudioExportConversion(format: .m4b))], in: folder
        )
        let joined = try XCTUnwrap(plan.files.first)
        let entries = [ChapterListEntry(title: "Vote", file: "Minutes.m4b", start: 7.5)]
        var audio = BookExportService.ChapterListAudio()
        XCTAssertEqual(try audio.named(entries, beside: sheet), entries, "A sheet exported alone keeps the usual name")

        audio.files = [:]
        XCTAssertThrowsError(try audio.named(entries, beside: sheet)) { error in
            XCTAssertEqual(error.localizedDescription, BookExportWording.missingCueAudio)
        }
        try Data("saved".utf8).write(to: joined.target, options: .withoutOverwriting)
        audio.record(try XCTUnwrap(joined.audioReference), at: joined.target)
        XCTAssertEqual(
            try audio.named(entries, beside: sheet),
            [ChapterListEntry(title: "Vote", file: "Minutes 2.m4b", start: 7.5)]
        )
        // Something else took the same name between delivery and the
        // sheet, with the same byte count. Neither file belongs to it.
        try FileManager.default.moveItem(at: joined.target, to: folder.appendingPathComponent("Moved.m4b"))
        try Data("other".utf8).write(to: joined.target, options: .withoutOverwriting)
        XCTAssertThrowsError(try audio.named(entries, beside: sheet)) { error in
            XCTAssertEqual(error.localizedDescription, BookExportWording.missingCueAudio)
        }
        XCTAssertEqual(try Data(contentsOf: joined.target), Data("other".utf8))
        XCTAssertEqual(try Data(contentsOf: original), Data("older".utf8))
    }

    /// A package can hold transcript.json before it has the Markdown made
    /// from it. A text conversion must name the missing text even when a
    /// second book succeeds. Copying the JSON itself still works.
    func testATranscriptWithoutMarkdownSaysWhyItsTextIsMissing() throws {
        let sandbox = try makeSandboxDirectory("Transcript Without Markdown")
        let json = sandbox.appendingPathComponent(TextMouthPaths.transcriptFileName)
        let bytes = Data("{}".utf8)
        try bytes.write(to: json)
        let book = Book(title: "Minutes", format: .audio, filePath: json.path, md5Hash: "")
        let file = BookExportFile(source: .copy(json), path: "Minutes - Transcript.json", byteCount: Int64(bytes.count))
        let item = BookExportItem(kind: .transcript, folderName: nil, files: [file], fileInCloud: nil)
        let offer = BookExportOffer(book: book, items: [item], isPackageInCloud: false)
        let destination = sandbox.appendingPathComponent("Chosen", isDirectory: true)
        let other = try makeConvertedOffer(in: sandbox)

        let written = BookExportService.export(
            [offer, other], kinds: [.transcript, .markdown], conversions: [.transcript: .markdown], to: destination
        )

        XCTAssertEqual(written.exported.map(\.lastPathComponent), ["Harbour - Text.md"])
        XCTAssertEqual(written.failures.map(\.name), ["Minutes - Transcript.md"])
        XCTAssertTrue(BookExportWording.finished(written, folderName: "Chosen").contains("The transcript's Markdown text is unavailable."))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("Minutes").path))
        let copied = BookExportService.export([offer], kinds: [.transcript], to: destination)
        XCTAssertEqual(copied.failures, [])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copied.exported.first)), bytes)
    }

    /// The dialog refreshes the offer before exporting. Only the item that
    /// disappeared needs a failure. A book now in the cloud has its own
    /// notice, and a book that never had that item was never counted.
    func testAnItemThatVanishesFromABatchIsNamed() throws {
        let sandbox = try makeSandboxDirectory("Changed Listing")
        let gone = try makeOffer(named: "Absent.txt", bytes: "gone", in: sandbox)
        let away = try makeOffer(named: "Away.txt", bytes: "cloud", in: sandbox)
        let here = try makeOffer(named: "Here.txt", bytes: "local", in: sandbox)
        let other = try makeConvertedOffer(in: sandbox)
        let current = [
            BookExportOffer(book: gone.book, items: [], isPackageInCloud: false),
            BookExportOffer(book: away.book, items: [], isPackageInCloud: true),
            here, other,
        ]

        let outcome = BookExportService.export(
            current, kinds: [.originalFile], to: sandbox.appendingPathComponent("Chosen"),
            asOffered: [gone, away, here, other]
        )

        XCTAssertEqual(outcome.exported.map(\.lastPathComponent), ["Here.txt"])
        XCTAssertEqual(outcome.failures, [BookExportFailure(name: "Absent.txt", reason: BookExportWording.noLongerAvailable)])
        XCTAssertEqual(outcome.booksInCloud, [BookExportBookName(away.book)])
    }

    /// The default transcript choice promises both files when both were
    /// listed. A refreshed item with one left is only a partial success.
    /// A conversion that asked for just that file is still a full success.
    func testRefreshReportsOnlyTheTranscriptFilesThatWereRequestedAndLost() throws {
        let folder = try makeSandboxDirectory("Partial transcript")
        let book = Book(title: "Minutes", format: .audio, filePath: folder.path, md5Hash: "")
        let json = BookExportFile(
            source: .copy(folder.appendingPathComponent("transcript.json")), path: "Minutes - Transcript.json", byteCount: 2
        )
        let markdown = BookExportFile(
            source: .copy(folder.appendingPathComponent("content.md")), path: "Minutes - Transcript.md", byteCount: 7
        )
        try Data("{}".utf8).write(to: json.source.url)
        try Data("Minutes".utf8).write(to: markdown.source.url)
        /// The same dialog selection, refreshed from the files now available.
        func offer(_ files: [BookExportFile], away: URL? = nil) -> BookExportOffer {
            let item = BookExportItem(kind: .transcript, folderName: nil, files: files, fileInCloud: nil, transcriptInCloud: away)
            return BookExportOffer(book: book, items: [item], isPackageInCloud: false)
        }
        let listed = [offer([json, markdown])]
        let destination = folder.appendingPathComponent("Result")
        for (available, lost) in [(json, markdown), (markdown, json)] {
            let outcome = BookExportService.export([offer([available])], kinds: [.transcript], to: destination, asOffered: listed)
            XCTAssertEqual(outcome.exported.map(\.lastPathComponent), [available.path])
            XCTAssertEqual(outcome.failures, [BookExportFailure(name: lost.path, reason: BookExportWording.noLongerAvailable)])
            XCTAssertTrue(BookExportWording.finished(outcome, folderName: nil).contains(lost.path))
        }
        let textOnly = BookExportService.export(
            [offer([markdown])], kinds: [.transcript], conversions: [.transcript: .markdown],
            to: folder.appendingPathComponent("Text"), asOffered: listed
        )
        XCTAssertEqual(textOnly.exported.count, 1)
        XCTAssertEqual(textOnly.failures, [])
        let cloud = BookExportService.export(
            [offer([markdown], away: json.source.url)], kinds: [.transcript],
            to: folder.appendingPathComponent("Local"), asOffered: listed
        )
        XCTAssertEqual(cloud.exported.count, 1)
        XCTAssertEqual(cloud.booksInCloud, [BookExportBookName(book)])
        XCTAssertEqual(cloud.failures, [])
    }

    /// Original files can share a leaf name. Compare the source paths,
    /// and name the missing file by its place in the exported folder.
    func testRefreshNamesAMissingOriginalEvenWithAnotherOfTheSameName() throws {
        let folder = try makeSandboxDirectory("Missing original")
        let book = Book(title: "Minutes", format: .audio, filePath: folder.path, md5Hash: "")
        let kept = BookExportFile(source: .copy(folder.appendingPathComponent("B/1.wav")), path: "B/1.wav", byteCount: 3)
        let lost = BookExportFile(source: .copy(folder.appendingPathComponent("A/1.wav")), path: "A/1.wav", byteCount: 3)
        try FileManager.default.createDirectory(at: kept.source.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("one".utf8).write(to: kept.source.url)
        for kind in [BookExportKind.originalAudio, .originalFile] {
            /// One original remains after the dialog has listed both.
            func offer(_ files: [BookExportFile]) -> BookExportOffer {
                let item = BookExportItem(kind: kind, folderName: "Originals", files: files, fileInCloud: nil)
                return BookExportOffer(book: book, items: [item], isPackageInCloud: false)
            }
            let outcome = BookExportService.export(
                [offer([kept])], kinds: [kind], to: folder.appendingPathComponent("Result"), asOffered: [offer([lost, kept])]
            )
            XCTAssertEqual(outcome.exported.count, 1)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(outcome.exported.first)), Data("one".utf8))
            XCTAssertEqual(outcome.failures, [BookExportFailure(name: lost.path, reason: BookExportWording.noLongerAvailable)])
        }
    }

    /// Supply the real importer with a book and optionally its page map.
    private func importKindle(in sandbox: URL, pages: Data? = nil) throws -> Book {
        let source = sandbox.appendingPathComponent("Receipts.mobi")
        try Data(MOBIFixture().data()).write(to: source)
        try pages?.write(to: sandbox.appendingPathComponent("Receipts.apnx"))
        let book = try FileImportService.importFile(from: source)
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        return book
    }

    /// With a page map, the book and its map need one free folder. An
    /// existing copy of either must never split the pair or be changed.
    func testOriginalKindleBookCarriesItsPagesToAnotherLibrary() throws {
        let sandbox = try makeSandboxDirectory("Kindle delivery")
        let bytes = Data(MOBIFixture().data())
        let map = Data(KindlePageFileTests.pageFile(pageMap: "(1,a,17)", positions: [25]))
        let book = try importKindle(in: sandbox, pages: map)
        let offer = BookExportService.offer(for: book)
        let item = try XCTUnwrap(offer.item(.originalFile))
        XCTAssertEqual(item.files.map(\.path), ["Receipts.mobi", "Receipts.apnx"])
        XCTAssertEqual(item.byteCount, Int64(bytes.count + map.count))
        let name = try XCTUnwrap(item.folderName)
        let destination = sandbox.appendingPathComponent("Delivery", isDirectory: true)
        let taken = destination.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        let earlier = taken.appendingPathComponent("Receipts.apnx")
        let kept = Data("a different edition".utf8)
        try kept.write(to: earlier)
        for delivery in [BookExportDelivery.moving, .coordinatedCopy] {
            let result = BookExportService.export([offer], kinds: [.originalFile], to: destination, delivery: delivery)
            XCTAssertEqual(result.failures, [])
            XCTAssertEqual(result.exported.count, 2)
            let sent = try XCTUnwrap(result.exported.first { $0.pathExtension == "mobi" })
            let pages = try XCTUnwrap(result.exported.first { $0.pathExtension == "apnx" })
            XCTAssertEqual(pages, sent.deletingPathExtension().appendingPathExtension("apnx"))
            XCTAssertEqual(try Data(contentsOf: sent), bytes)
            XCTAssertEqual(try Data(contentsOf: pages), map)
            XCTAssertEqual(try Data(contentsOf: earlier), kept)
            // Read only what crossed the export boundary, with a new package.
            let received = try FileImportService.importFile(from: sent)
            defer { try? FileManager.default.removeItem(at: received.tmbDirectory) }
            XCTAssertNotEqual(received.id, book.id)
            let reopened = try MOBIParser.prepareBook(url: received.bookFileURL)
            XCTAssertEqual(reopened.chapters.flatMap { $0.chapter.pages.map(\.label) }, ["17"])
        }
    }

    /// The primary alone stays a single file. An unrelated map or a
    /// symlink cannot add a second file. A cloud-only map waits for download.
    func testOnlyTheBooksOwnPageFileChangesTheOffer() throws {
        let sandbox = try makeSandboxDirectory("Kindle alone")
        let book = try importKindle(in: sandbox)
        let unrelated = book.tmbDirectory.appendingPathComponent("Other.apnx")
        let pages = book.bookFileURL.deletingPathExtension().appendingPathExtension("apnx")
        try Data([1]).write(to: unrelated)
        let alone = try XCTUnwrap(BookExportService.offer(for: book).item(.originalFile))
        XCTAssertNil(alone.folderName)
        XCTAssertEqual(alone.files.map(\.path), ["Receipts.mobi"])
        try FileManager.default.createSymbolicLink(at: pages, withDestinationURL: unrelated)
        XCTAssertEqual(BookExportService.offer(for: book).item(.originalFile), alone)
        try FileManager.default.removeItem(at: pages)
        try Data(KindlePageFileTests.pageFile(pageMap: "(1,a,1)", positions: [25])).write(to: pages)
        let access = MaintenanceFileAccess(isDataless: { $0 == pages })
        let waiting = BookExportService.offer(for: book, access: access)
        XCTAssertEqual(waiting.item(.originalFile)?.fileInCloud, pages)
        XCTAssertTrue(BookExportService.plan([waiting], kinds: [.originalFile], in: sandbox).files.isEmpty)
    }

    /// A sync can have brought the book without its pages. Its pointer
    /// lists the map separately. An unrelated loose file can stay away.
    func testTheOriginalWaitsForItsOwnSyncedPages() throws {
        let sandbox = try makeSandboxDirectory("Kindle sync")
        let book = try importKindle(in: sandbox)
        let map = book.bookFileURL.deletingPathExtension().appendingPathExtension("apnx")
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        let files = [book.bookFileURL.lastPathComponent, "Other.apnx", map.lastPathComponent].map { name in
            StorePointer.File(path: name, sha256: String(repeating: "a", count: 64), size: 1, modified: 0,
                              onThisDevice: name == book.bookFileURL.lastPathComponent)
        }
        try StoreFetch.write(StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: UUID(), bookID: book.id,
            manifest: "m.json", uploaded: "m.json", files: files
        ), in: book.tmbDirectory)

        let waiting = BookExportService.offer(for: book)
        XCTAssertEqual(waiting.item(.originalFile)?.fileInCloud, map)
        XCTAssertTrue(BookExportService.plan([waiting], kinds: [.originalFile], in: sandbox).files.isEmpty)
        try Data(KindlePageFileTests.pageFile(pageMap: "(1,a,26)", positions: [25])).write(to: map)
        let arrived = try XCTUnwrap(BookExportService.offer(for: book).item(.originalFile))
        XCTAssertNil(arrived.fileInCloud)
        XCTAssertEqual(arrived.files.map(\.path), ["Receipts.mobi", "Receipts.apnx"])
    }

    /// Taking back a Kindle package can also preserve an earlier spelling.
    /// Keep a page file the reader uses and give the pair matching stems.
    func testPagesWithOtherCapitalsTravelUnderTheBooksName() throws {
        let sandbox = try makeSandboxDirectory("Kindle capitals")
        let book = try importKindle(in: sandbox)
        let pages = book.tmbDirectory.appendingPathComponent("RECEIPTS.ApNx")
        try Data(KindlePageFileTests.pageFile(pageMap: "(1,a,9)", positions: [25])).write(to: pages)
        XCTAssertNotNil(KindlePageFile.beside(book.bookFileURL))
        let item = try XCTUnwrap(BookExportService.offer(for: book).item(.originalFile))
        XCTAssertEqual(item.files.map(\.path), ["Receipts.mobi", "Receipts.apnx"])
    }

    /// Refresh the offer after changes or removals. A missing map or
    /// a failed delivery must be named. No later export may change a
    /// single byte that an earlier one delivered.
    func testRefreshingAndDeliveringChangedKindlePages() throws {
        let sandbox = try makeSandboxDirectory("Kindle editions")
        let book = try importKindle(in: sandbox)
        let page = book.bookFileURL.deletingPathExtension().appendingPathExtension("apnx")
        let destination = sandbox.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        var saved: [URL: Data] = [:]
        var expected: Data?
        var random = SeededGenerator(state: 467)
        for number in 1...16 {
            let before = BookExportService.offer(for: book)
            let offeredPages = expected != nil
            // Either revise the page numbers or remove the map while
            // the offer is open. The refresh should see the new version.
            if expected != nil && random.next().isMultiple(of: 3) {
                try FileManager.default.removeItem(at: page)
                expected = nil
            } else {
                let bytes = Data(KindlePageFileTests.pageFile(pageMap: "(1,a,\(number))", positions: [25]))
                try bytes.write(to: page, options: .atomic)
                expected = bytes
            }
            let fail = random.next().isMultiple(of: 4)
            let delivery = BookExportDelivery(
                makeScratchFolder: BookExportDelivery.moving.makeScratchFolder,
                deliver: { source, target, token in
                    if fail && target.pathExtension == "apnx" { throw CocoaError(.fileWriteOutOfSpace) }
                    try BookExportDelivery.moving.deliver(source, target, token)
                }
            )
            let fresh = BookExportService.offer(for: book)
            let result = BookExportService.export(
                [fresh], kinds: [.originalFile], to: destination, delivery: delivery, asOffered: [before]
            )
            let lost = expected == nil ? offeredPages : fail
            XCTAssertEqual(result.failures.map(\.name), lost ? ["Receipts.apnx"] : [])
            let sent = try XCTUnwrap(result.exported.first { $0.pathExtension == "mobi" })
            if let expected, !fail {
                let copy = sent.deletingPathExtension().appendingPathExtension("apnx")
                XCTAssertNil(saved.updateValue(expected, forKey: copy))
                XCTAssertTrue(result.exported.contains(copy))
            } else {
                XCTAssertEqual(result.exported, [sent])
            }
            for (file, bytes) in saved { XCTAssertEqual(try Data(contentsOf: file), bytes) }
        }
    }

    /// An export through the coordinated copy writes the book's file under the
    /// name the plan chose: a name that is taken is followed by a number, and
    /// the file that was there is untouched.
    func testAnExportThroughTheCopyNumbersATakenNameAndKeepsTheFileThere() throws {
        let sandbox = try makeSandboxDirectory("Delivery Export")
        let destination = sandbox.appendingPathComponent("Chosen", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("Someone else's".utf8).write(to: destination.appendingPathComponent("Harbour.txt"))
        let offer = try makeOffer(named: "Harbour.txt", bytes: "the book", in: sandbox)

        let outcome = BookExportService.export(
            [offer], kinds: [.originalFile], to: destination, delivery: .coordinatedCopy
        )

        XCTAssertEqual(outcome.exported.map(\.lastPathComponent), ["Harbour 2.txt"])
        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("Harbour.txt"), encoding: .utf8), "Someone else's")
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("Harbour 2.txt"), encoding: .utf8), "the book")
    }

    /// A book's own file may already take the disk's whole name limit.
    /// Only the new copy gives up the room its number needs.
    func testANumberStillFitsAfterALongOriginalName() throws {
        let sandbox = try makeSandboxDirectory("Numbered Original")
        let stem = String(repeating: "x", count: 251)
        let name = stem + ".txt"
        let taken = sandbox.appendingPathComponent(name)
        try Data("earlier".utf8).write(to: taken, options: .withoutOverwriting)
        let offer = try makeOffer(named: name, bytes: "later", in: sandbox)

        let outcome = BookExportService.export([offer], kinds: [.originalFile], to: sandbox)

        XCTAssertEqual(outcome.failures, [])
        let copy = try XCTUnwrap(outcome.exported.first)
        XCTAssertEqual(copy.lastPathComponent, String(stem.dropLast(2)) + " 2.txt")
        XCTAssertEqual(try Data(contentsOf: copy), Data("later".utf8))
        XCTAssertEqual(try Data(contentsOf: taken), Data("earlier".utf8))

        // These 83 letters take 249 UTF-16 units when decomposed. They
        // still fit, but the two letters after them must go for the number.
        let letters = String(repeating: "ǖ", count: 83)
        let original = letters + "ab.txt"
        var names = UniqueNames(fileExists: { $0.lastPathComponent == original })
        XCTAssertEqual(names.claim(original, in: sandbox).lastPathComponent, letters + " 2.txt")
    }

    /// A scratch folder can disappear during a long conversion. A new
    /// folder of that name belongs to someone else. Neither delivery nor
    /// cleanup may take anything from it, however the writer finished.
    func testReplacingTheScratchFolderLeavesTheNewOneAlone() throws {
        let sandbox = try makeSandboxDirectory("Changed Scratch")
        let manager = FileManager.default
        for fails in [true, false] {
            let name = fails ? "Interrupted" : "Finished"
            let scratch = sandbox.appendingPathComponent(name, isDirectory: true)
            let target = sandbox.appendingPathComponent(name + ".txt")
            let other = scratch.appendingPathComponent(target.lastPathComponent)
            let delivery = BookExportDelivery(
                makeScratchFolder: { _ in
                    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
                    return scratch
                },
                deliver: BookExportDelivery.moving.deliver
            )

            XCTAssertThrowsError(try BookExportService.writeThroughScratchFile(
                to: target, cancellation: BookExportCancellation(), delivery: delivery
            ) { file in
                try Data("new".utf8).write(to: file, options: .withoutOverwriting)
                try manager.moveItem(at: scratch, to: sandbox.appendingPathComponent(name + " Moved"))
                try manager.createDirectory(at: scratch, withIntermediateDirectories: false)
                try Data("Someone else's".utf8).write(to: other, options: .withoutOverwriting)
                if fails { throw POSIXError(.EIO) }
            })
            XCTAssertFalse(manager.fileExists(atPath: target.path))
            XCTAssertEqual(try Data(contentsOf: other), Data("Someone else's".utf8))
        }
    }

    /// Whatever way an export ends, no scratch folder is left: after it
    /// delivered a file, after Stop was pressed before the file was put in
    /// place, and after the delivery failed.
    func testNoScratchFolderIsLeftHoweverTheExportEnds() throws {
        let sandbox = try makeSandboxDirectory("Delivery Scratch Left")
        let offer = try makeOffer(named: "Harbour.txt", bytes: "the book", in: sandbox)

        // Delivered.
        let delivered = ScratchRecord()
        let deliveredFolder = sandbox.appendingPathComponent("Delivered", isDirectory: true)
        let done = BookExportService.export(
            [offer], kinds: [.originalFile], to: deliveredFolder, delivery: delivery(recording: delivered)
        )
        XCTAssertEqual(done.exported.count, 1)

        // Stopped after the file was made and before it was put in place.
        let stopped = ScratchRecord()
        let token = BookExportCancellation()
        let stoppedFolder = sandbox.appendingPathComponent("Stopped", isDirectory: true)
        let stoppedOutcome = BookExportService.export(
            [offer],
            kinds: [.originalFile],
            to: stoppedFolder,
            cancellation: token,
            delivery: delivery(recording: stopped, whenMade: { token.cancel() })
        )
        XCTAssertTrue(stoppedOutcome.wasCancelled)
        XCTAssertEqual(stoppedOutcome.exported, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: stoppedFolder.path), "Stop left a folder in the destination")

        // The delivery failed: the file is a failure, named, and nothing is left.
        let failed = ScratchRecord()
        let failedFolder = sandbox.appendingPathComponent("Failed", isDirectory: true)
        let failedOutcome = BookExportService.export(
            [offer],
            kinds: [.originalFile],
            to: failedFolder,
            delivery: delivery(recording: failed, delivering: { _, _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        )
        XCTAssertEqual(failedOutcome.exported, [])
        XCTAssertEqual(failedOutcome.failures.map(\.name), ["Harbour.txt"])

        for record in [delivered, stopped, failed] {
            XCTAssertEqual(record.folders.count, 1, "each file is made in one scratch folder")
            for folder in record.folders {
                XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "a scratch folder was left behind")
            }
        }
    }

    /// A writer that fails leaves no scratch folder and nothing in the folder chosen, and a book the memory guard refuses
    /// never makes a scratch folder at all; each is a failure named by its file, and the other books still export.
    func testAWritersErrorAndAMemoryRefusalLeaveNothingBehind() throws {
        let sandbox = try makeSandboxDirectory("Delivery Failures")
        let offer = try makeConvertedOffer(in: sandbox)
        let failing = BookExportConversion.text(TextExportConversion(FailingWriter(), options: NoTextExportOptions()))

        let afterError = ScratchRecord()
        let errorFolder = sandbox.appendingPathComponent("Error", isDirectory: true)
        let errored = BookExportService.export(
            [offer], kinds: [.markdown], conversions: [.markdown: failing], to: errorFolder, delivery: delivery(recording: afterError)
        )
        XCTAssertEqual(errored.exported, [])
        XCTAssertEqual(errored.failures.map(\.reason), ["The writer cannot write this book."])
        XCTAssertEqual(afterError.folders.count, 1, "the writer's file was made in one scratch folder")
        for folder in afterError.folders {
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "the writer's scratch folder was left")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: errorFolder.path), "the writer's error left a folder in the destination")

        let afterRefusal = ScratchRecord()
        let refusalFolder = sandbox.appendingPathComponent("Refusal", isDirectory: true)
        let refused = BookExportService.export(
            [offer], kinds: [.markdown], conversions: [.markdown: .markdown], to: refusalFolder,
            delivery: delivery(recording: afterRefusal),
            memoryGuard: { _, _ in throw TextExportError("No room.") }
        )
        XCTAssertEqual(refused.failures.map(\.reason), ["No room."])
        XCTAssertEqual(afterRefusal.folders, [], "a refused book made a scratch folder")
        XCTAssertFalse(FileManager.default.fileExists(atPath: refusalFolder.path), "the refusal left a folder in the destination")
    }

    /// The Mac's way still moves: through `.moving` the scratch file is gone
    /// from where it was made, and the file is in the folder chosen.
    func testTheMovingDeliveryStillMovesTheFileIn() throws {
        let sandbox = try makeSandboxDirectory("Delivery Moving")
        let destination = sandbox.appendingPathComponent("Chosen", isDirectory: true)
        let offer = try makeOffer(named: "Harbour.txt", bytes: "the book", in: sandbox)

        let outcome = BookExportService.export([offer], kinds: [.originalFile], to: destination, delivery: .moving)

        XCTAssertEqual(outcome.exported.map(\.lastPathComponent), ["Harbour.txt"])
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("Harbour.txt"), encoding: .utf8), "the book")
    }

    // MARK: - Export as Written (FR30)

    /// Two chapters of block quotes, each past the reader's limit.
    private var twoDeepChapters: String {
        let quote = DeepMarkdown.quotes(MarkupGuard.Limits.standard.deepestNesting + 1)
        return "<!-- chapter: One -->\n\(quote)\n\n<!-- chapter: Two -->\n\(quote)"
    }

    /// The answer for every chapter names even the books nobody was asked
    /// about. Each is named once, in order, without the ordinary book.
    func testOnlyDeliveredBooksWithDeepChaptersAreNamed() throws {
        let folder = try makeSandboxDirectory("Deep chapters")
        let quote = DeepMarkdown.quotes(MarkupGuard.Limits.standard.deepestNesting + 1)
        let first = try makeConvertedOffer(in: folder, title: "Minutes", text: twoDeepChapters)
        let other = try makeConvertedOffer(in: folder)
        let last = try makeConvertedOffer(in: folder, title: "Proceedings", text: quote)
        let result = BookExportService.export(
            [first, other, last], kinds: [.markdown], to: folder.appendingPathComponent("Chosen"),
            askAboutDeepChapters: { _ in .exportEveryOneAsWritten }
        )
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.booksWithPlainChapters.map(\.id), [first.book.id, last.book.id])
        XCTAssertEqual(
            BookExportWording.finished(result, folderName: nil),
            "Exported 3 items to the share sheet. In 2 books (Minutes and Proceedings), deeply nested text was saved as plain paragraphs with its formatting marks."
        )

        // A positive answer alone is insufficient. A file still in
        // scratch at the time of failure never reaches the listener.
        let failed = BookExportService.export(
            [first], kinds: [.markdown], to: folder.appendingPathComponent("Full"),
            delivery: delivery(recording: ScratchRecord(), delivering: { _, _, _ in throw CocoaError(.fileWriteOutOfSpace) }),
            askAboutDeepChapters: { _ in .exportEveryOneAsWritten }
        )
        XCTAssertEqual(failed.failures.count, 1)
        XCTAssertTrue(failed.booksWithPlainChapters.isEmpty)
        XCTAssertFalse(BookExportWording.finished(failed, folderName: "Full").contains("plain paragraphs"))
    }

    /// A blank title is named like its folder. The other title stays
    /// intact, including characters that a format string would interpret.
    func testPlainChapterNoticeNamesAnUntitledBook() throws {
        let folder = try makeSandboxDirectory("Untitled deep chapters")
        let blank = try makeConvertedOffer(in: folder, title: "\u{2003}", text: twoDeepChapters)
        let named = try makeConvertedOffer(in: folder, title: "第 2 章 – 50%", text: twoDeepChapters)
        let result = BookExportService.export(
            [blank, named], kinds: [.markdown], to: folder.appendingPathComponent("Chosen"),
            askAboutDeepChapters: { _ in .exportEveryOneAsWritten }
        )
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.exported.first?.deletingLastPathComponent().lastPathComponent, "Untitled")
        XCTAssertTrue(BookExportWording.finished(result, folderName: nil).contains("In 2 books (Untitled and 第 2 章 – 50%)"))
    }

    /// Stop in the second book keeps the notice about the first. The
    /// answer for an earlier chapter of the cancelled file does not count.
    func testStopKeepsOnlyTheFinishedBooksNotice() throws {
        let folder = try makeSandboxDirectory("Stopped deep chapters")
        let quote = DeepMarkdown.quotes(MarkupGuard.Limits.standard.deepestNesting + 1)
        let first = try makeConvertedOffer(in: folder, title: "Minutes", text: quote)
        let next = try makeConvertedOffer(in: folder, title: "Letters", text: twoDeepChapters)
        let result = BookExportService.export(
            [first, next], kinds: [.markdown], to: folder.appendingPathComponent("Chosen"),
            askAboutDeepChapters: { $0.chapter == 2 ? .cancelExport : .exportAsWritten }
        )
        XCTAssertTrue(result.wasCancelled)
        XCTAssertEqual(result.booksWithPlainChapters.map(\.id), [first.book.id])
        XCTAssertEqual(
            BookExportWording.finished(result, folderName: "Chosen"),
            "Exported 1 item to Chosen. The export was stopped before the rest. In 1 book (Minutes), deeply nested text was saved as plain paragraphs with its formatting marks."
        )
    }

    /// Plain Text silently keeps the marks too. Choosing it alongside
    /// Markdown for the same book still results in just one name.
    func testPlainTextReportsTheBookEvenWithoutAPrompt() throws {
        let folder = try makeSandboxDirectory("Deep plain text")
        let offer = try makeConvertedOffer(in: folder, text: twoDeepChapters)
        let source = try XCTUnwrap(offer.item(.markdown)?.files.first)
        let file = BookExportFile(source: .readingText(fromMarkdown: source.source.url), path: "Book.txt", byteCount: source.byteCount)
        let plain = BookExportItem(kind: .plainText, folderName: nil, files: [file], fileInCloud: nil)
        let both = BookExportOffer(book: offer.book, items: offer.items + [plain], isPackageInCloud: false)
        let selections: [Set<BookExportKind>] = [[.plainText], [.plainText, .markdown]]
        let every: ExportDeepChapterQuestioner.Ask = { _ in .exportEveryOneAsWritten }
        for kinds in selections {
            let result = BookExportService.export(
                [both], kinds: kinds, to: folder.appendingPathComponent("Output"),
                askAboutDeepChapters: kinds.count == 1 ? nil : every
            )
            XCTAssertEqual(result.exported.count, kinds.count)
            XCTAssertEqual(result.booksWithPlainChapters.map(\.id), [offer.book.id])
        }
    }

    // MARK: - Helpers

    /// The scratch folders an export asked a delivery for, kept in a lock
    /// since the export runs the delivery's closures off the test's thread.
    private final class ScratchRecord: Sendable {
        private let made = OSAllocatedUnfairLock<[URL]>(initialState: [])

        /// The folders made so far.
        var folders: [URL] { made.withLock { $0 } }

        /// Notes a folder made.
        func note(_ folder: URL) { made.withLock { $0.append(folder) } }
    }

    /// The coordinated copy, noting each scratch folder it makes in `record`,
    /// running `whenMade` once the folder exists, and, when `delivering` is
    /// given, delivering through that in place of the copy.
    private func delivery(
        recording record: ScratchRecord,
        whenMade: @escaping @Sendable () -> Void = {},
        delivering: (@Sendable (URL, URL, BookExportCancellation) throws -> Void)? = nil
    ) -> BookExportDelivery {
        BookExportDelivery(
            makeScratchFolder: { target in
                let folder = try BookExportDelivery.coordinatedCopy.makeScratchFolder(target)
                record.note(folder)
                whenMade()
                return folder
            },
            deliver: delivering ?? BookExportDelivery.coordinatedCopy.deliver
        )
    }

    /// A writer whose every book fails, with a sentence of its own.
    private struct FailingWriter: TextExportWriter {
        let id = "failing"
        let name = "Failing"
        let hint = "Fails."
        let fileExtension = "fail"

        func write(_ document: ExportDocument, options: NoTextExportOptions, to url: URL, cancellation: BookExportCancellation) throws {
            throw TextExportError("The writer cannot write this book.")
        }
    }

    /// An offer, made by hand, of a book's Markdown, which a conversion converts.
    private func makeConvertedOffer(
        in folder: URL, title: String = "Harbour", text: String = "# Harbour\n\nThe pilot boat ties up at the slip.\n"
    ) throws -> BookExportOffer {
        let cache = folder.appendingPathComponent("Converted \(UUID().uuidString).md")
        try Data(text.utf8).write(to: cache)
        let book = Book(title: title, format: .markdown, filePath: cache.path, md5Hash: "")
        let file = BookExportFile(
            source: .converted(from: cache, book: ExportBookDetails(book), by: .markdown),
            path: "\(title) - Text.md",
            byteCount: Int64(text.utf8.count)
        )
        let item = BookExportItem(kind: .markdown, folderName: nil, files: [file], fileInCloud: nil)
        return BookExportOffer(book: book, items: [item], isPackageInCloud: false)
    }

    /// An offer, made by hand, of one book's own file, named `name` and
    /// holding `bytes`, which is made in `folder`.
    private func makeOffer(named name: String, bytes: String, in folder: URL) throws -> BookExportOffer {
        let source = folder.appendingPathComponent("Source \(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(name)
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes.utf8).write(to: source)
        let book = Book(title: "Harbour", format: .markdown, filePath: source.path, md5Hash: "")
        let file = BookExportFile(source: .copy(source), path: name, byteCount: Int64(bytes.utf8.count))
        let item = BookExportItem(kind: .originalFile, folderName: nil, files: [file], fileInCloud: nil)
        return BookExportOffer(book: book, items: [item], isPackageInCloud: false)
    }
}
