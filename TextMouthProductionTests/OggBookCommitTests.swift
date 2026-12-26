import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A folder book's Ogg conversion judges the book's saved index before it
/// converts anything, and a commit that throws leaves no hidden converted
/// file behind (REV17a, finding 6). The tracks here are named .ogg but are
/// not Ogg: no real Ogg file is ever opened, played, or decoded.
@MainActor
final class OggBookCommitTests: XCTestCase {
    // MARK: - The Check Before Converting

    /// A book without a trusted saved index waits at once: the index, not a
    /// track, is the reason, and nothing is converted or hidden.
    func testABookWithoutASavedIndexWaitsBeforeAnyTrackIsConverted() async throws {
        let world = try makeIntegrationWorld("Ogg Commit No Index")
        let (book, folder) = try makeJunkBook(in: world, index: false)

        let result = await world.library.convertOggBookAudio(ofBook: book.id)

        guard case let .waiting(.failed(reason)) = result else {
            return XCTFail("The book must wait as failed, not \(result)")
        }
        XCTAssertFalse(reason.contains("could not be read for converting"), "A track was looked at before the index: \(reason)")
        XCTAssertEqual(OggTestFixtures.names(in: folder), Self.trackNames, "No hidden file may be made")
        XCTAssertFalse(world.library.oggConversion.isConverting(book.id))
    }

    /// A book with a trusted saved index gets through the check: it is the
    /// first track, unreadable as audio, that stops the conversion now.
    func testABookWithATrustedIndexGetsThroughTheCheck() async throws {
        let world = try makeIntegrationWorld("Ogg Commit Indexed")
        let (book, folder) = try makeJunkBook(in: world, index: true)

        let result = await world.library.convertOggBookAudio(ofBook: book.id)

        guard case let .waiting(.failed(reason)) = result else {
            return XCTFail("The junk tracks must fail the conversion, not \(result)")
        }
        XCTAssertTrue(reason.contains("could not be read for converting"), "The tracks were not looked at: \(reason)")
        XCTAssertEqual(OggTestFixtures.names(in: folder), Self.trackNames)
    }

    /// Observe the synchronous events that two open readers receive when
    /// one track changes its extension. Neither reader should have to close.
    func testBothReadersLearnTheNewTrackName() throws {
        let world = try makeIntegrationWorld("Shared track")
        let (book, folder) = try makeJunkBook(in: world, index: true)
        let other = book.withID(UUID())
        world.library.library.books.append(other)
        let updates = world.library.bookUpdates
        var received: [UUID: BookManifestEdit] = [:]
        let subscriptions = [book, other].map { row in
            updates.watch(row)
            return updates.events(for: row.id).sink { event in
                if case let .tracksRearranged(id, edit) = event { received[id] = edit }
            }
        }
        defer {
            subscriptions.forEach { $0.cancel() }
            updates.unwatch(book.id)
            updates.unwatch(other.id)
        }
        let conversion = try XCTUnwrap(makeConversions(in: folder).first)
        let result = try XCTUnwrap(LibraryViewModel.commitTracks([conversion], of: book, folder: folder))
        world.library.publishConvertedTracks(result.edit)

        for row in [book, other] {
            let event = try XCTUnwrap(received[row.id])
            XCTAssertEqual(event.committed.id, row.id)
            XCTAssertEqual(event.index.chapters.compactMap(\.audioFilePath), ["01.m4a", "02.ogg", "03.ogg"])
        }
    }

    // MARK: - The Commit That Throws

    /// A commit that cannot read the book's index removes every hidden
    /// converted file; the Ogg sources and the manifest stay as they were.
    func testACommitThatThrowsRemovesTheHiddenFiles() throws {
        let world = try makeIntegrationWorld("Ogg Commit Throws")
        let (book, folder) = try makeJunkBook(in: world, index: false)
        let manifest = Data(#"{"order": ["01.ogg", "02.ogg", "03.ogg"]}"#.utf8)
        try manifest.write(to: folder.appendingPathComponent(AudioManifest.fileName))
        let before = OggTestFixtures.names(in: folder)
        let conversions = try makeConversions(in: folder)

        XCTAssertThrowsError(try LibraryViewModel.commitTracks(conversions, of: book, folder: folder))

        XCTAssertEqual(OggTestFixtures.names(in: folder), before, "Only the sources and the manifest may remain")
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(AudioManifest.fileName)), manifest)
        for conversion in conversions {
            XCTAssertFalse(FileManager.default.fileExists(atPath: conversion.converted.path))
            XCTAssertEqual(try Data(contentsOf: conversion.source), Data("not audio".utf8))
        }
    }

    /// A manifest midway through an edit cannot follow the tracks yet.
    /// Keep the index, the manifest and the originals together until it can.
    func testAConversionWaitsForAReadableManifest() throws {
        let world = try makeIntegrationWorld("Track names not ready")
        let (book, folder) = try makeJunkBook(in: world, index: true)
        let index = TextMouthPaths.contentIndexPath(in: book.tmbDirectory)
        let before = try Data(contentsOf: index)
        let manifest = folder.appendingPathComponent(AudioManifest.fileName)
        let unfinished = Data(#"{"order":["01.ogg","#.utf8)
        try unfinished.write(to: manifest)
        let names = OggTestFixtures.names(in: folder)
        let conversions = try makeConversions(in: folder)

        XCTAssertThrowsError(try LibraryViewModel.commitTracks(conversions, of: book, folder: folder)) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadCorruptFile)
        }

        XCTAssertEqual(OggTestFixtures.names(in: folder), names)
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertEqual(try Data(contentsOf: manifest), unfinished)
    }

    /// A commit that fails once it has written the index, before the book's
    /// record (a full disk), puts the index back with the files' names: no
    /// load doubts an index for files that are gone, so the book would have
    /// played nothing.
    func testACommitWhoseRecordCannotBeWrittenPutsTheIndexBack() throws {
        let world = try makeIntegrationWorld("Ogg Commit Record Locked")
        let (book, folder) = try makeJunkBook(in: world, index: true)
        let index = TextMouthPaths.contentIndexPath(in: book.tmbDirectory)
        let before = try Data(contentsOf: index)
        let conversions = try makeConversions(in: folder)
        let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: record.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: record.path) }

        XCTAssertThrowsError(try LibraryViewModel.commitTracks(conversions, of: book, folder: folder))

        XCTAssertEqual(OggTestFixtures.names(in: folder), Self.trackNames)
        XCTAssertEqual(try Data(contentsOf: index), before, "The index names files that are gone")
    }

    /// The new index is on disk when the record write fails. A second
    /// failure can stop the old index going back too (B315).
    func testASecondFailureWritingTheIndexKeepsItsConvertedTracks() throws {
        try checkInterruptedRollback(lockIndex: true)
    }

    /// The index can go back while the manifest still names the converted
    /// tracks. Keep both sets until the journal can put the names right.
    func testASecondFailureWritingTheManifestKeepsItsConvertedTracks() throws {
        try checkInterruptedRollback(lockIndex: false)
    }

    /// Write the converted index, then lock the file that the undo will
    /// have to write. Once it is unlocked, run the same recovery as at launch.
    private func checkInterruptedRollback(lockIndex: Bool) throws {
        let world = try makeIntegrationWorld("Track rollback")
        let (book, folder) = try makeJunkBook(in: world, index: true)
        let indexURL = TextMouthPaths.contentIndexPath(in: book.tmbDirectory)
        let manifest = folder.appendingPathComponent(AudioManifest.fileName)
        try JSONEncoder().encode(["order": Self.trackNames]).write(to: manifest)
        let locked = lockIndex ? indexURL : manifest
        let conversions = try makeConversions(in: folder)
        let journal = try XCTUnwrap(AudioConversionJournal.begin(
            for: book.id, conversions, in: folder, folder: makeSandboxDirectory("CheckedConversion")
        ))
        let converted = ["01.m4a", "02.m4a", "03.m4a"]
        let files = FileManager.default
        defer { try? files.setAttributes([.immutable: false], ofItemAtPath: locked.path) }

        XCTAssertThrowsError(try LibraryViewModel.commitTracks(conversions, of: book, folder: folder) { _, index in
            // Match BookInfo's date format so launch can read the new index.
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(index).write(to: indexURL, options: .atomic)
            try files.setAttributes([.immutable: true], ofItemAtPath: locked.path)
            throw CocoaError(.fileWriteOutOfSpace)
        }) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteOutOfSpace)
        }

        // Every path still in either file must work before the next launch.
        let index = try XCTUnwrap(try BookInfo.load(from: book.tmbDirectory).contentIndex)
        let expected = lockIndex ? converted : Self.trackNames
        XCTAssertEqual(index.chapters.compactMap(\.audioFilePath), expected)
        XCTAssertEqual(AudioManifest.read(inAudioFolder: folder)?.manifest.order, converted)
        for name in converted + Self.trackNames {
            XCTAssertTrue(files.fileExists(atPath: folder.appendingPathComponent(name).path), name)
        }

        try files.setAttributes([.immutable: false], ofItemAtPath: locked.path)
        try journal.settle(book, access: .live)
        XCTAssertEqual(AudioManifest.read(inAudioFolder: folder)?.manifest.order, expected)
        XCTAssertEqual(OggTestFixtures.names(in: folder), (expected + [AudioManifest.fileName]).sorted())
        let originals = lockIndex
            ? ImportAudioConverter.keptOriginals(inPackage: book.tmbDirectory)
            : Self.trackNames.map { folder.appendingPathComponent($0) }
        XCTAssertEqual(originals.map(\.lastPathComponent), Self.trackNames)
        for file in originals { XCTAssertEqual(try Data(contentsOf: file), Data("not audio".utf8)) }
        XCTAssertFalse(files.fileExists(atPath: journal.url.path))
    }

    /// A track the listener already had can have exactly the same size and
    /// modification date as a converted file. After a stop, only the file
    /// that actually took a final name may be removed (FU107).
    func testRecoveryLeavesAnUnrelatedFileWithTheSameStampAlone() throws {
        let world = try makeIntegrationWorld("Same track stamp")
        let (book, folder) = try makeJunkBook(in: world, index: true)
        let conversions = try makeConversions(in: folder)
        defer { ImportAudioConverter.discard(Array(conversions.dropFirst())) }
        let hidden = try XCTUnwrap(conversions.first)
        let other = folder.appendingPathComponent("01.m4a")
        let own = Data("unrelated".utf8)
        try own.write(to: other)
        for file in [other, hidden.converted] {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: file.path
            )
        }
        XCTAssertEqual(FileStamp(of: other), FileStamp(of: hidden.converted))
        let journal = try XCTUnwrap(AudioConversionJournal.begin(
            for: book.id, [hidden], in: folder, folder: makeSandboxDirectory("MatchingTimes")
        ))
        let named = try ImportAudioConverter.givingFinalName(hidden)
        XCTAssertEqual(named.converted.lastPathComponent, "01 2.m4a")

        try journal.settle(book, access: .live)

        XCTAssertEqual(try Data(contentsOf: other), own)
        XCTAssertFalse(FileManager.default.fileExists(atPath: named.converted.path))
        XCTAssertEqual(try Data(contentsOf: hidden.source), Data("not audio".utf8))
    }

    /// When the index already names the converted track, recovery would
    /// move the old one among the originals. A replacement is not ours.
    func testRecoveryDoesNotMoveAReplacementSourceWithTheSameStamp() throws {
        let world = try makeIntegrationWorld("Changed track")
        let (book, folder) = try makeJunkBook(in: world, index: true)
        let conversions = try makeConversions(in: folder)
        let source = try XCTUnwrap(conversions.first?.source)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let files = FileManager.default
        try files.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
        let before = try XCTUnwrap(FileStamp(of: source))
        let journal = try XCTUnwrap(AudioConversionJournal.begin(
            for: book.id, conversions, in: folder, folder: makeSandboxDirectory("ReplacedSource")
        ))
        let committed = try XCTUnwrap(LibraryViewModel.commitTracks(conversions, of: book, folder: folder))
        let replacement = Data("different".utf8)
        try replacement.write(to: source, options: .atomic)
        try files.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
        XCTAssertEqual(FileStamp(of: source), before)

        try journal.settle(book, access: .live)

        XCTAssertEqual(try Data(contentsOf: source), replacement)
        for file in committed.named { XCTAssertTrue(files.fileExists(atPath: file.converted.path)) }
        XCTAssertEqual(ImportAudioConverter.keptOriginals(inPackage: book.tmbDirectory).count, conversions.count - 1)
    }

    // MARK: - Helpers

    /// Hand-made conversions of the junk book's tracks in `folder`: each hidden file is a real file beside its source.
    private func makeConversions(in folder: URL) throws -> [ImportAudioConverter.Conversion] {
        try Self.trackNames.map { name in
            let stem = (name as NSString).deletingPathExtension
            let hidden = folder.appendingPathComponent(".\(stem).\(UUID().uuidString)\(ImportAudioConverter.temporarySuffix)")
            try Data("converted".utf8).write(to: hidden)
            return ImportAudioConverter.Conversion(
                source: folder.appendingPathComponent(name),
                converted: hidden,
                duration: 2,
                secondsTaken: 1,
                bytesBefore: 9,
                bytesAfter: 9,
                bitRate: nil
            )
        }
    }

    /// The three Ogg-named tracks of a junk book, as a folder lists them.
    private static let trackNames = ["01.ogg", "02.ogg", "03.ogg"]

    /// A folder book of three files named .ogg whose contents are not Ogg,
    /// in the world's library. With `index`, it is indexed and its record
    /// saved as an import does, with a stand-in prober; without, it has no
    /// saved index at all.
    private func makeJunkBook(in world: IntegrationWorld, index: Bool) throws -> (Book, URL) {
        let packageName = "\(UUID().uuidString).tmb"
        let folder = TextMouthPaths.tmbPath(folderPath: world.folder.path, tmbName: packageName)
            .appendingPathComponent("Tracks", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in Self.trackNames {
            try Data("not audio".utf8).write(to: folder.appendingPathComponent(name))
        }
        let book = Book(
            title: "Junk Dramas",
            format: .audio,
            filePath: folder.path,
            md5Hash: UUID().uuidString,
            folderPath: world.folder.path,
            tmbDirectoryName: packageName
        )
        if index {
            // The prober is a stand-in: the real one refuses Ogg (B09).
            let analysis = try BookContentAnalysisService.analyzeAudio(
                book: book,
                url: folder,
                prober: AudioMediaProber { _ in .success(2) }
            )
            try book.saveBookInfoThrowing(contentIndex: analysis.index)
        }
        world.library.library.addBook(book)
        return (book, folder)
    }
}
