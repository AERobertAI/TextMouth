import Combine
import XCTest
@testable import TextMouth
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
