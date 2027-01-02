import AVFoundation
import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// An audiobook's audio exported in another format (FMT30): a book of tracks
/// as one file with its headings as chapters, or as its tracks, each
/// converted; a file already in the format copied; and what is refused, with
/// nothing left behind and the book's own files as they were. The Export
/// dialog's choices are tested here too. Nothing is played.
@MainActor
final class AudiobookAudioExportTests: XCTestCase {
    /// How far a chapter or a length may stand from where it was asked for:
    /// what the export itself allows (B266).
    private static let tolerance = AudioExportJob.lengthTolerance
    /// Only these encoders can change the level of a generated tone by
    /// more than the rounding error of the measurement.
    private static let lossyFormats: Set<AudioExportFormat> = [.m4a, .m4b, .mp3]
    /// The shorter reasons when the file name is already spoken.
    private static let changed = "The audio changed. Close this dialog and try again."
    private static let missing = "The track is missing from the book."

    // MARK: - One File of a Book of Tracks

    /// Every format makes one file of a book of three tracks, named after the
    /// book, in the folder chosen and with nothing beside it: as long as the
    /// tracks together, with a chapter for each, read back through TextMouth's
    /// own parser. Measure the samples too. A header can promise the right
    /// duration on a silent file or one cut short. The originals stay as they
    /// were.
    func testEveryFormatJoinsTheTracksWithAChapterForEach() async throws {
        let world = try makeIntegrationWorld("Audio Joined")
        let tones = [
            ToneWriting.Tone(seconds: 1, frequency: 330, amplitude: 0.18),
            ToneWriting.Tone(seconds: 2, frequency: 550, amplitude: 0.45),
            ToneWriting.Tone(seconds: 1.5, frequency: 770, amplitude: 0.31),
        ]
        // Identical signals in the two channels would pass after a
        // downmix, a duplicate or a swap. Vary both pitch and level.
        let right = tones.map {
            ToneWriting.Tone(seconds: $0.seconds, frequency: $0.frequency + 110, amplitude: 0.6 - $0.amplitude)
        }
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: tones.map(\.seconds))
        for (index, pair) in zip(tones, right).enumerated() {
            let track = book.bookFileURL.appendingPathComponent("0\(index + 1).wav")
            try ToneWriting.wave(left: pair.0, right: pair.1, sampleRate: 44_100).write(to: track)
        }
        let titles = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex).chapters.map(\.title)
        let before = try contents(of: book.bookFileURL)

        for format in AudioExportFormat.allCases {
            do {
                try await checkJoin(book, as: format, channels: [tones, right], titles: titles)
            } catch {
                XCTFail("\(format.title) could not be checked: \(error)")
            }
        }
        XCTAssertEqual(try contents(of: book.bookFileURL), before, "the book's own files changed")
    }

    /// The same checks for every format, with a failure in one leaving
    /// the next format free to run.
    private func checkJoin(_ book: Book, as format: AudioExportFormat, channels: [[ToneWriting.Tone]], titles: [String]) async throws {
        let destination = try makeSandboxDirectory("Audio Joined \(format.rawValue)")
        let outcome = export(book, as: format, to: destination)
        XCTAssertEqual(outcome.failures, [], format.title)
        XCTAssertEqual(outcome.chapterLosses, [], format.title)
        let name = "\(book.title).\(format.fileExtension)"
        XCTAssertEqual(try names(in: destination), [name], format.title)
        let file = destination.appendingPathComponent(name)
        let read = try await AudioEditBase.load(file, name: name)
        XCTAssertTrue(format.isFormat(of: read), format.title)
        XCTAssertEqual(read.sampleRate, 44_100, format.title)
        XCTAssertEqual(read.channelCount, channels.count, format.title)
        XCTAssertEqual(Double(read.frames) / read.sampleRate, 4.5, accuracy: Self.tolerance, format.title)
        for (channel, tones) in channels.enumerated() {
            let samples = try AudioTestFixtures.floatSamples(of: file, channel: channel)
            try check(samples, against: tones, format: format, in: "\(format.title), channel \(channel + 1)")
        }
        XCTAssertEqual(read.chapters.map(\.title), titles, format.title)
        for (chapter, start) in zip(read.chapters, [0.0, 1, 3]) {
            XCTAssertEqual(Double(chapter.frame) / read.sampleRate, start, accuracy: 0.02, "\(format.title): \(chapter.title)")
        }
    }

    /// At 8 kHz these two tracks together have just 3,200 frames. Even
    /// when the whole book fits in one FLAC packet, the samples must
    /// survive. Measure energy against the input frame count, so a small
    /// amount of decoder delay cannot disguise a missing part.
    func testEveryFormatWritesTheSoundOfAShortMonoBook() async throws {
        let world = try makeIntegrationWorld("Audio Short Mono")
        let book = try world.makeSilentAudioBook(title: "Dock Charges", trackDurations: [0.2, 0.2])
        let rate = 8_000.0
        let tone = ToneWriting.Tone(seconds: 0.2, frequency: 440, amplitude: 0.35)
        for name in ["01.wav", "02.wav"] {
            try ToneWriting.writeWAVE([tone], to: book.bookFileURL.appendingPathComponent(name), sampleRate: rate)
        }
        let before = try contents(of: book.bookFileURL)
        let inputLevel = AudioTestFixtures.rms(tone.samples(at: rate))
        for format in AudioExportFormat.allCases {
            do {
                let destination = try makeSandboxDirectory("Audio Short \(format.rawValue)")
                let outcome = export(book, as: format, to: destination)
                XCTAssertEqual(outcome.failures, [], format.title)
                let file = try XCTUnwrap(outcome.exported.first, format.title)
                let samples = try AudioTestFixtures.floatSamples(of: file)
                let reader = try await AudioEditBase.load(file, name: file.lastPathComponent)
                XCTAssertEqual(reader.sampleRate, rate, format.title)
                XCTAssertEqual(reader.channelCount, 1, format.title)
                XCTAssertEqual(Double(samples.count) / rate, 0.4, accuracy: Self.tolerance, format.title)
                let level = AudioTestFixtures.rms(samples) * (Float(samples.count) / 3_200).squareRoot()
                if Self.lossyFormats.contains(format) {
                    XCTAssertEqual(level, inputLevel, accuracy: inputLevel * 0.12, format.title)
                } else {
                    XCTAssertEqual(samples.count, 3_200, format.title)
                    XCTAssertEqual(level, inputLevel, accuracy: 0.001, format.title)
                }
            } catch {
                XCTFail("Short \(format.title) could not be checked: \(error)")
            }
        }
        XCTAssertEqual(try contents(of: book.bookFileURL), before)
    }

    /// Tracks of other rates, channels, and encodings join at the richest
    /// one's, each heard in its own place: a tone in the second of three
    /// tracks is in the second third of the file, on both channels.
    func testTracksThatDifferJoinAtTheRichestOnesRate() async throws {
        let world = try makeIntegrationWorld("Audio Mixed")
        let book = try world.makeSilentAudioBook(title: "Weir Talks", trackDurations: [1, 1, 1])
        let tone = AudioTestFixtures.Tone(seconds: 1, frequency: 440, amplitude: 0.3)
        // The same track names and lengths, so that the record's index still holds.
        let second = book.bookFileURL.appendingPathComponent("02.wav")
        try ToneWriting.writeWAVE([tone], to: second, sampleRate: 44_100, channels: 2)
        let destination = try makeSandboxDirectory("Audio Mixed Folder")

        let outcome = export(book, as: .wav, to: destination)

        XCTAssertEqual(outcome.failures, [])
        let file = destination.appendingPathComponent("Weir Talks.wav")
        let read = try await AudioEditBase.load(file, name: "Weir Talks.wav")
        XCTAssertEqual(read.sampleRate, 44_100)
        XCTAssertEqual(read.channelCount, 2)
        for channel in 0..<2 {
            let samples = try AudioTestFixtures.floatSamples(of: file, channel: channel)
            XCTAssertEqual(samples.count, 3 * 44_100)
            try check(samples, against: [.silence(1), tone, .silence(1)], format: .wav, in: "mixed, channel \(channel + 1)")
        }
    }

    /// A book whose manifest plays sections of its tracks (DR30), as a DAISY
    /// audiobook is read, joins its tracks whole, with a chapter where each
    /// section begins: one in the middle of a track, one in the next track.
    func testABookOfSectionsHasAChapterWhereEachSectionBegins() async throws {
        let world = try makeIntegrationWorld("Audio Sections")
        let book = try world.makeSegmentedAudioBook(
            title: "Harbour Sections",
            files: ["part1.wav": 4, "part2.wav": 3],
            sections: [
                AudioSegment(title: "First", file: "part1.wav", startTime: 0, endTime: 1.5),
                AudioSegment(title: "Second", file: "part1.wav", startTime: 1.5, endTime: 0),
                AudioSegment(title: "Third", file: "part2.wav", startTime: 0.5, endTime: 0),
            ]
        )
        let destination = try makeSandboxDirectory("Audio Sections Folder")

        let outcome = export(book, as: .m4b, to: destination)

        XCTAssertEqual(outcome.failures, [])
        let read = try await AudioEditBase.load(destination.appendingPathComponent("Harbour Sections.m4b"), name: "Harbour Sections.m4b")
        XCTAssertEqual(Double(read.frames) / read.sampleRate, 7, accuracy: Self.tolerance)
        XCTAssertEqual(read.chapters.map(\.title), ["First", "Second", "Third"])
        for (chapter, start) in zip(read.chapters, [0, 1.5, 4.5]) {
            XCTAssertEqual(Double(chapter.frame) / read.sampleRate, start, accuracy: 0.02, chapter.title)
        }
    }

    /// A section starts partway into one track and continues into another.
    /// Both files need a way in when joined. The one section's own start
    /// must also survive a conversion of its track alone.
    func testASectionAcrossTwoTracksMarksBothInTheJoinedBookAndKeepsItsOffsetApart() async throws {
        let world = try makeIntegrationWorld("Audio Crossing")
        let section = try XCTUnwrap(AudioSegment(title: "Tickets", clips: [
            AudioClip(file: "part1.wav", startTime: 0.25, endTime: 2),
            AudioClip(file: "part2.wav", startTime: 0, endTime: 1),
        ]))
        let book = try world.makeSegmentedAudioBook(
            title: "Fare Tables", files: ["part1.wav": 2, "part2.wav": 1], sections: [section]
        )
        let folder = try makeSandboxDirectory("Audio Crossing Files")
        XCTAssertEqual(export(book, as: .flac, to: folder).failures, [])
        let joined = try await AudioEditBase.load(folder.appendingPathComponent("Fare Tables.flac"), name: "Fare Tables.flac")
        XCTAssertEqual(joined.chapters.map(\.title), ["Fare Tables", "Tickets", "part2"])
        XCTAssertEqual(joined.chapters.map { Double($0.frame) / joined.sampleRate }, [0, 0.25, 2])
        XCTAssertEqual(Double(joined.frames) / joined.sampleRate, 3, accuracy: Self.tolerance)

        XCTAssertEqual(export(book, as: .flac, joined: false, to: folder).failures, [])
        let tracks = folder.appendingPathComponent("Fare Tables")
        let first = try XCTUnwrap(try names(in: tracks).first)
        let apart = try await AudioEditBase.load(tracks.appendingPathComponent(first), name: first)
        XCTAssertEqual(apart.chapters.last?.title, "Tickets")
        XCTAssertEqual(apart.chapters.map { Double($0.frame) / apart.sampleRate }, [0, 0.25])
    }

    /// A book's publication tags can be inspected without starting a
    /// render, opening a recording or using the audio system.
    func testPublicationTagsForFLACAndMPEG4() {
        var book = ExportBookDetails(title: "Accounts", language: "fr-CA")
        book.publisher = "Éditions du Quai"
        book.publicationDate = "1980-03"
        book.named.bookDescription = "Le bilan."
        book.named.subjects = ["Comptes", "Canada, 1979"]
        XCTAssertEqual(FLACTag(publication: book).comments, [
            "PUBLISHER=Éditions du Quai", "PUBLISHDATE=1980-03", "LANGUAGE=fr-CA",
            "DESCRIPTION=Le bilan.", "SUBJECT=Comptes", "SUBJECT=Canada, 1979",
        ])
        XCTAssertEqual(book.mpeg4PublicationItems.compactMap(\.identifier), [
            .iTunesMetadataPublisher, .iTunesMetadataReleaseDate, .commonIdentifierLanguage, .iTunesMetadataDescription,
        ])
        XCTAssertEqual(FLACTag(publication: ExportBookDetails(title: "")).comments, [])
        XCTAssertTrue(ExportBookDetails(title: "", language: "und").mpeg4PublicationItems.isEmpty)
    }

    /// The file is tagged with the book's title and author, and with the
    /// narrator, series, and number the library knows.
    func testTheFileIsTaggedWithWhatTheLibraryKnows() async throws {
        let world = try makeIntegrationWorld("Audio Tags")
        var book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1])
        book.author = "Ada Okafor"
        var record = try BookInfo.load(from: book.tmbDirectory)
        record.metadata.details = BookDetails(NamedDetails(series: "Harbour Notices", number: "2", narrators: ["Bram Oduya"]))
        try record.save(to: book.tmbDirectory)
        let destination = try makeSandboxDirectory("Audio Tags Folder")

        for format in [AudioExportFormat.m4b, .mp3, .flac] {
            XCTAssertEqual(export(book, as: format, to: destination).failures, [], format.title)
            let file = destination.appendingPathComponent("Tide Clock Recordings.\(format.fileExtension)")
            let tags = await AudioPlaybackService.extractFullMetadata(from: file)
            XCTAssertEqual(tags.title, "Tide Clock Recordings", format.title)
            XCTAssertEqual(tags.artist, "Ada Okafor", format.title)
            XCTAssertEqual(tags.details, NamedDetails(series: "Harbour Notices", number: "2", narrators: ["Bram Oduya"]), format.title)
        }
    }

    /// A book exported as FLAC and added again, under another file name, keeps
    /// its title, its author, and its chapters (B302).
    func testAFLACExportAddedAgainKeepsTitleAuthorAndChapters() async throws {
        let world = try makeIntegrationWorld("Audio FLAC Again")
        var book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 2, 1])
        book.author = "Ada Okafor"
        let titles = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex).chapters.map(\.title)
        let destination = try makeSandboxDirectory("Audio FLAC Again Folder")
        XCTAssertEqual(export(book, as: .flac, to: destination).failures, [])
        let renamed = destination.appendingPathComponent("Copied.flac")
        try FileManager.default.moveItem(at: destination.appendingPathComponent("Tide Clock Recordings.flac"), to: renamed)

        let again = try world.importBook(from: renamed)

        XCTAssertEqual(again.title, "Tide Clock Recordings")
        XCTAssertEqual(again.author, "Ada Okafor")
        let chapters = await AudioPlaybackService.extractChapters(from: again.bookFileURL)
        XCTAssertEqual(chapters.map(\.title), titles)
        for (chapter, start) in zip(chapters, [0.0, 1, 3]) {
            XCTAssertEqual(chapter.startTime, start, accuracy: 0.02, chapter.title)
        }
    }

    // MARK: - Tracks, Each Converted

    /// Without joining, the tracks are converted each on its own, in a folder
    /// named after the book and under the names a plain export gives them.
    func testTracksConvertedEachKeepTheirNamesInTheBooksFolder() async throws {
        let world = try makeIntegrationWorld("Audio Apart")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 2])
        let plain = try XCTUnwrap(BookExportService.offer(for: book).item(.audio)).files.map(\.path)
        let destination = try makeSandboxDirectory("Audio Apart Folder")

        let outcome = export(book, as: .m4a, joined: false, to: destination)

        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(try names(in: destination), ["Tide Clock Recordings"])
        let folder = destination.appendingPathComponent("Tide Clock Recordings")
        XCTAssertEqual(try names(in: folder), plain.map { ($0 as NSString).deletingPathExtension + ".m4a" })
        for (name, seconds) in zip(try names(in: folder), [1.0, 2.0]) {
            let read = try await AudioEditBase.load(folder.appendingPathComponent(name), name: name)
            XCTAssertEqual(read.format.mFormatID, kAudioFormatMPEG4AAC)
            XCTAssertEqual(Double(read.frames) / read.sampleRate, seconds, accuracy: Self.tolerance, name)
        }
    }

    /// A file already in the format asked for is copied byte for byte: a track
    /// among those converted each on its own, and the one file of a book.
    func testAFileAlreadyInTheFormatIsCopiedAsItIs() throws {
        let world = try makeIntegrationWorld("Audio Same")
        let tracks = try world.makeSilentAudioBook(title: "Weir Talks", trackDurations: [1, 1])
        let one = try world.makeOneFileAudioBook(title: "Lock Lore", fileName: "Lock Lore.mp3") { try AudioTestFixtures.writeToneMP3(to: $0) }
        let destination = try makeSandboxDirectory("Audio Same Folder")

        XCTAssertEqual(export(tracks, as: .wav, joined: false, to: destination).failures, [])
        XCTAssertEqual(export(one, as: .mp3, to: destination).failures, [])

        let folder = destination.appendingPathComponent("Weir Talks")
        let written = try names(in: folder).map { try Data(contentsOf: folder.appendingPathComponent($0)) }
        let kept = try ["01.wav", "02.wav"].map { try Data(contentsOf: tracks.bookFileURL.appendingPathComponent($0)) }
        XCTAssertEqual(written, kept)
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("Lock Lore.mp3")), try Data(contentsOf: one.bookFileURL))
    }

    /// A one-file import can keep a link to the recording. Copying that
    /// link leaves a broken file in a different folder. Both copy paths
    /// must export the recording and leave the link and its target alone.
    func testACopyOfALinkedRecordingContainsTheSoundItself() throws {
        let world = try makeIntegrationWorld("Audio Linked")
        let book = try world.makeSilentAudioFileBook(title: "Berth Fees", duration: 1)
        let link = book.bookFileURL
        let target = link.deletingLastPathComponent().appendingPathComponent("Master.wav")
        let manager = FileManager.default
        try manager.moveItem(at: link, to: target)
        try manager.createSymbolicLink(atPath: link.path, withDestinationPath: target.lastPathComponent)
        let original = try Data(contentsOf: target)
        let offer = BookExportService.offer(for: book)
        let destination = try makeSandboxDirectory("Audio Linked Result")

        for choices in [[:], conversions(.wav)] {
            let outcome = BookExportService.export([offer], kinds: [.audio], conversions: choices, to: destination)
            XCTAssertTrue(outcome.failures.isEmpty)
            let copy = try XCTUnwrap(outcome.exported.first)
            XCTAssertFalse(FileImportService.isSymbolicLink(copy))
            XCTAssertEqual(try Data(contentsOf: copy), original)
            XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: link.path), target.lastPathComponent)
            XCTAssertEqual(try Data(contentsOf: target), original)
        }
    }

    // MARK: - What Is Refused

    /// The file in the panel can be replaced before Export is pressed.
    /// A new file of the same size is still a different recording. Neither
    /// that file nor another track that vanished may be copied as offered.
    func testAPlainCopyChecksWhatStillOccupiesEachOfferedPath() throws {
        let world = try makeIntegrationWorld("Audio Replaced")
        let book = try world.makeSilentAudioBook(title: "Port Fees", trackDurations: [1, 1])
        let offer = BookExportService.offer(for: book)
        let first = book.bookFileURL.appendingPathComponent("01.wav")
        var bytes = try Data(contentsOf: first)
        guard let last = bytes.indices.last else { return XCTFail("The sample was empty") }
        bytes[last] ^= 1
        try bytes.write(to: first, options: .atomic)
        try FileManager.default.removeItem(at: book.bookFileURL.appendingPathComponent("02.wav"))
        let folder = try makeSandboxDirectory("Audio Replaced Result")

        let outcome = BookExportService.export([offer], kinds: [.audio], to: folder)

        XCTAssertEqual(outcome.failures.map(\.reason), [
            AudioExportError.changedSource("01.wav").localizedDescription,
            AudioExportError.missingTrack("02.wav").localizedDescription,
        ])
        XCTAssertTrue(outcome.exported.isEmpty)
        XCTAssertTrue(try names(in: folder).isEmpty)
        XCTAssertEqual(try Data(contentsOf: first), bytes)
    }

    /// A sync can put the date back after writing new samples in place.
    /// The same file number, byte count and date do not prove this is
    /// still the recording that was offered.
    func testAnEditThatKeptTheSizeAndDateStillInvalidatesTheOffer() throws {
        let world = try makeIntegrationWorld("Audio In Place")
        let book = try world.makeSilentAudioFileBook(title: "Lading Fees", duration: 1)
        let file = book.bookFileURL
        let date = Date(timeIntervalSince1970: 1_500_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let offer = BookExportService.offer(for: book)
        let identity = try XCTUnwrap(BookExportService.ItemIdentity(ofItemAt: file))
        let stamp = try XCTUnwrap(FileStamp(of: file))
        let before = try Data(contentsOf: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        guard end > 0, let last = before.last else { return XCTFail("The sample was empty") }
        try handle.seek(toOffset: end - 1)
        try handle.write(contentsOf: Data([last ^ 1]))
        try handle.synchronize()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        // The same file, with the same length and date: only the time of its
        // last change, which no program can set back, tells of the edit.
        let editedIdentity = try XCTUnwrap(BookExportService.ItemIdentity(ofItemAt: file))
        XCTAssertEqual(editedIdentity.file, identity.file, "The device and inode must both stay the same")
        XCTAssertEqual(FileStamp(of: file), stamp)
        XCTAssertNotEqual(editedIdentity, identity)
        let edited = try Data(contentsOf: file)
        XCTAssertNotEqual(edited, before)
        let destination = try makeSandboxDirectory("Audio In Place Result")
        for choices in [[:], conversions(.wav)] {
            let outcome = BookExportService.export([offer], kinds: [.audio], conversions: choices, to: destination)
            XCTAssertEqual(outcome.failures, [BookExportFailure(name: file.lastPathComponent, reason: Self.changed)])
            XCTAssertTrue(outcome.exported.isEmpty)
            XCTAssertTrue(try names(in: destination).isEmpty)
            XCTAssertEqual(try Data(contentsOf: file), edited)
        }
    }

    /// A sync can remove the index along with a track. Relisting the
    /// folder would silently join a different set of tracks.
    func testAJoinedBookCannotLoseATrackWhenItsIndexAlsoGoesAway() async throws {
        let world = try makeIntegrationWorld("Audio Sync")
        let book = try world.makeSilentAudioBook(title: "Port Fees", trackDurations: [1, 1])
        let destination = try makeSandboxDirectory("Audio Sync Result")
        let model = BookExportModel(books: [book], destination: destination)
        await model.load()
        model.setConversionID(AudioExportFormat.flac.choiceID, for: .audio)
        XCTAssertTrue(model.offersJoiningTracks)
        var record = try BookInfo.load(from: book.tmbDirectory)
        record.contentIndex = nil
        try record.save(to: book.tmbDirectory)
        let folder = book.bookFileURL
        try FileManager.default.moveItem(at: folder.appendingPathComponent("02.wav"), to: folder.appendingPathComponent("03.wav"))
        let before = try contents(of: folder)
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        let ended = await model.export()
        let outcome = try XCTUnwrap(ended)

        XCTAssertEqual(outcome.failures.map(\.reason), [AudioExportError.missingTrack("02.wav").localizedDescription])
        XCTAssertTrue(outcome.exported.isEmpty)
        XCTAssertTrue(try names(in: destination).isEmpty)
        XCTAssertEqual(try contents(of: folder), before)
        let summary = try XCTUnwrap(model.summary)
        XCTAssertTrue(summary.contains("02.wav"))
        XCTAssertEqual(announcements.messages, [summary])
    }

    /// A second look at the library before writing is required, but that
    /// look must not substitute new sound at an old path. An unrelated
    /// book in the same selection should still be exported.
    func testTheDialogsNewListingCannotReplaceTheChosenRecording() async throws {
        let world = try makeIntegrationWorld("Audio Dialog Changed")
        let changed = try world.makeSilentAudioFileBook(title: "Port Fees", duration: 1)
        let unchanged = try world.makeSilentAudioFileBook(title: "Dock Charges", duration: 2)
        let destination = try makeSandboxDirectory("Audio Dialog Changed Result")
        let model = BookExportModel(books: [changed, unchanged], destination: destination)
        await model.load()
        XCTAssertTrue(model.isChecked(.audio))
        let source = changed.bookFileURL
        let other = try Data(contentsOf: unchanged.bookFileURL)
        let replacement = ToneWriting.wave([.init(seconds: 1, frequency: 550, amplitude: 0.2)], sampleRate: 8_000)
        try replacement.write(to: source, options: .atomic)
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        let ended = await model.export()
        let outcome = try XCTUnwrap(ended)

        XCTAssertEqual(outcome.failures, [BookExportFailure(name: source.lastPathComponent, reason: Self.changed)])
        XCTAssertEqual(outcome.exported.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(outcome.exported.first)), other)
        XCTAssertEqual(try Data(contentsOf: source), replacement)
        let summary = try XCTUnwrap(model.summary)
        XCTAssertTrue(summary.contains(source.lastPathComponent))
        XCTAssertEqual(announcements.messages, [summary])
    }

    /// A library move invalidates the old book path even while the original
    /// files still exist there. A new cloud refusal has priority over the
    /// earlier list so it can never turn into an attempt to read a file.
    func testRefreshingAudioHonorsAMoveAndANewCloudRefusal() throws {
        let world = try makeIntegrationWorld("Audio Moved")
        let book = try world.makeSilentAudioBook(title: "Port Fees", trackDurations: [1, 1])
        let chosen = BookExportService.offer(for: book)
        let destination = try makeSandboxDirectory("Audio Moved Result")
        // The library stores these paths independently. A change to
        // either one invalidates the earlier pairing of sound and index.
        var movedPackage = book
        movedPackage.tmbDirectoryName = "Moved.tmb"
        var movedAudio = book
        movedAudio.filePath = book.tmbDirectory.appendingPathComponent("New Tracks").path
        XCTAssertEqual(movedPackage.bookFileURL, book.bookFileURL)
        XCTAssertNotEqual(movedAudio.bookFileURL, book.bookFileURL)
        for changed in [movedPackage, movedAudio] {
            let relocated = BookExportOffer(book: changed, items: [], isPackageInCloud: false)
            let refused = BookExportService.export(
                [relocated], kinds: [.audio, .headings], to: destination, asOffered: [chosen]
            )
            XCTAssertEqual(refused.failures, [BookExportFailure(name: book.title, reason: Self.changed)])
            XCTAssertTrue(refused.exported.isEmpty)
        }

        let away = BookExportOffer(book: book, items: [], isPackageInCloud: true)
        let skipped = BookExportService.export([away], kinds: [.audio], to: destination, asOffered: [chosen])
        XCTAssertEqual(skipped.booksInCloud.map(\.id), [book.id])
        XCTAssertTrue(skipped.exported.isEmpty)
        XCTAssertTrue(skipped.failures.isEmpty)
        XCTAssertTrue(try names(in: destination).isEmpty)
    }

    /// The file changed after the scratch copy finished, before delivery.
    /// The replacement is the other device's and must be left as it is.
    func testASingleFileReplacedAtTheEndIsNotDelivered() throws {
        let world = try makeIntegrationWorld("Audio Late Replacement")
        let book = try world.makeSilentAudioFileBook(title: "Port Fees", duration: 1)
        let source = book.bookFileURL
        let replacement = ToneWriting.wave([.init(seconds: 1, frequency: 550, amplitude: 0.2)], sampleRate: 8_000)
        let destination = try makeSandboxDirectory("Audio Late Result")

        let outcome = BookExportService.export(
            [BookExportService.offer(for: book)], kinds: [.audio], conversions: conversions(.wav), to: destination,
            chapters: { report in
                if report.audio == 1 {
                    do { try replacement.write(to: source, options: .atomic) }
                    catch { XCTFail("Could not replace the test file: \(error)") }
                }
            }
        )

        XCTAssertEqual(try Data(contentsOf: source), replacement)
        XCTAssertEqual(outcome.failures, [BookExportFailure(name: source.lastPathComponent, reason: Self.changed)])
        XCTAssertTrue(outcome.exported.isEmpty)
        XCTAssertTrue(try names(in: destination).isEmpty)
    }

    /// Track-by-track conversion has one source per output. A late arrival
    /// cannot reorder those sources, change the chapter titles or count
    /// toward the first track's disk estimate.
    func testEachPlannedConversionUsesItsOwnTrackAndFollowingByteCount() throws {
        let world = try makeIntegrationWorld("Audio Plan")
        let book = try world.makeSilentAudioBook(title: "Port Fees", trackDurations: [1, 2, 3])
        let offer = BookExportService.offer(for: book)
        let offered = try XCTUnwrap(offer.item(.audio)).files
        try ToneWriting.writeWAVE([.silence(4)], to: book.bookFileURL.appendingPathComponent("00.wav"), sampleRate: 8_000)
        let plan = BookExportService.plan(
            [offer], kinds: [.audio], conversions: conversions(.flac, joined: false), in: try makeSandboxDirectory("Audio Plan Result")
        )
        XCTAssertEqual(plan.files.map { $0.file.source.url }, offered.map { $0.source.url })
        for (index, planned) in plan.files.enumerated() {
            guard case .converted(let file, _, .audio(let conversion)) = planned.file.source else {
                return XCTFail("Expected a conversion")
            }
            let source = try XCTUnwrap(conversion.source)
            XCTAssertEqual(source.tracks.map(\.path), [file.lastPathComponent])
            XCTAssertEqual(source.headings.map(\.track), [0])
            XCTAssertEqual(source.bytesToFollow, offered.dropFirst(index + 1).reduce(0) { $0 + $1.byteCount })
        }
    }

    /// Two tracks that each decode less than 0.2 seconds short can add
    /// up to more than the book may lose. Their padding used to hide the
    /// loss from the length check. Even a very short track must decode.
    func testAJoinedBookHasOneLimitForMissingSound() throws {
        var book = AudioEditRenderer.DecodeShortfall(bookLimit: Self.tolerance)
        XCTAssertEqual(try book.padding(for: 8_000, decoded: 7_040, rate: 8_000), 960)
        XCTAssertEqual(try book.padding(for: 8_000, decoded: 7_360, rate: 8_000), 640)
        XCTAssertEqual(try book.padding(for: 8_000, decoded: 8_000, rate: 8_000), 0)
        XCTAssertThrowsError(try book.padding(for: 8_000, decoded: 7_999, rate: 8_000))
        var short = AudioEditRenderer.DecodeShortfall(bookLimit: Self.tolerance)
        XCTAssertThrowsError(try short.padding(for: 800, decoded: 0, rate: 8_000))

        // Each resampled edit still gets its own small allowance.
        var edits = AudioEditRenderer.DecodeShortfall(bookLimit: nil)
        for _ in 0..<100 {
            XCTAssertEqual(try edits.padding(for: 8_000, decoded: 7_969, rate: 8_000), 31)
        }
        XCTAssertThrowsError(try edits.padding(for: 8_000, decoded: 7_040, rate: 8_000))
    }

    /// Stop at the halfway progress report. Before Stop and afterwards the
    /// only file under the chosen folder must be its previous occupant.
    func testStopLeavesNothing() throws {
        let world = try makeIntegrationWorld("Audio Stopped")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [60, 60])
        let destination = try makeSandboxDirectory("Audio Stopped Folder")
        let before = try contents(of: book.bookFileURL)
        let name = "Tide Clock Recordings.m4b"
        let old = Data("earlier export".utf8)
        try old.write(to: destination.appendingPathComponent(name))
        let stop = BookExportCancellation()
        let stoppedAt = OSAllocatedUnfairLock<Double?>(initialState: nil)

        let outcome = BookExportService.export(
            [BookExportService.offer(for: book)], kinds: [.audio], conversions: conversions(.m4b), to: destination,
            cancellation: stop, chapters: { report in
                guard let fraction = report.audio, fraction >= 0.5, !stop.isCancelled else { return }
                stoppedAt.withLock { $0 = fraction }
                XCTAssertEqual(try? FileManager.default.contentsOfDirectory(atPath: destination.path), [name])
                stop.cancel()
            }
        )

        let fraction = try XCTUnwrap(stoppedAt.withLock { $0 })
        XCTAssertLessThan(fraction, 1)
        XCTAssertTrue(outcome.wasCancelled)
        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.exported, [])
        XCTAssertEqual(try contents(of: destination), [name: old])
        XCTAssertEqual(try contents(of: book.bookFileURL), before)
    }

    /// A track that is gone refuses the joined file, which would lack a part
    /// of the book; converted each on its own, or copied (B301), the others
    /// are written and the end names the one that isn't. The sentence names
    /// the track's file.
    func testAMissingTrackIsNamed() throws {
        let world = try makeIntegrationWorld("Audio Missing")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1, 1])
        try FileManager.default.removeItem(at: book.bookFileURL.appendingPathComponent("02.wav"))
        let before = try contents(of: book.bookFileURL)
        let joined = try makeSandboxDirectory("Audio Missing Joined")
        let apart = try makeSandboxDirectory("Audio Missing Apart")
        let sentence = "The track “02.wav” is missing from the book."

        let refused = export(book, as: .m4b, to: joined)
        let partly = export(book, as: .m4b, joined: false, to: apart)
        let copied = BookExportService.export(
            [BookExportService.offer(for: book)], kinds: [.audio], to: try makeSandboxDirectory("Audio Missing Copied")
        )

        XCTAssertEqual(refused.failures.map(\.reason), [sentence])
        XCTAssertEqual(try names(in: joined), [])
        for (outcome, how) in [(partly, "converted"), (copied, "copied")] {
            XCTAssertEqual(outcome.failures, [BookExportFailure(name: "02.wav", reason: Self.missing)], how)
            XCTAssertEqual(outcome.exported.count, 2, how)
        }
        XCTAssertEqual(try contents(of: book.bookFileURL), before)
    }

    /// The dialog, the Mac's and the iPhone's, names a missing track before
    /// anything is exported, and the end of a plain export says that it wasn't
    /// whole, so the dialog stays open (B301). With several books each track
    /// is named with its book, and past three the rest are counted. A whole
    /// book, and an export without its audio, are told nothing.
    func testTheDialogNamesMissingTracksBeforeAndAfterAPlainExport() async throws {
        let world = try makeIntegrationWorld("Audio Missing Dialog")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1, 1])
        try FileManager.default.removeItem(at: book.bookFileURL.appendingPathComponent("02.wav"))
        let whole = try world.makeSilentAudioBook(title: "Weir Talks", trackDurations: [1, 1])
        let folder = try makeSandboxDirectory("Audio Missing Dialog Folder")
        let sentence = "The track “02.wav” is missing from the book."

        let model = BookExportModel(books: [book], destination: folder)
        await model.load()
        XCTAssertEqual(model.notice, sentence)
        XCTAssertEqual(try names(in: folder), [])
        model.setChecked(true, for: .audio)
        let ended = await model.export()
        let outcome = try XCTUnwrap(ended)
        XCTAssertFalse(BookExportModel.didEverything(outcome))
        XCTAssertEqual(
            model.summary,
            "Exported 2 items to \(BookExportWording.folderName(of: folder)). Couldn't export 02.wav: The track is missing from the book."
        )

        let both = BookExportModel(books: [book, whole], destination: folder)
        await both.load()
        XCTAssertEqual(both.notice, "Tide Clock Recordings: \(sentence)")
        let offers = [book, whole].map { BookExportService.offer(for: $0) }
        let missing = BookExportService.missingTracks(offers, kinds: [.audio], conversions: [:])
        XCTAssertEqual(missing, [BookExportFailure(name: "Tide Clock Recordings/02.wav", reason: Self.missing)])
        XCTAssertEqual(BookExportService.missingTracks(offers, kinds: [.headings], conversions: [:]).count, 0)

        let alone = BookExportModel(books: [whole], destination: folder)
        await alone.load()
        XCTAssertNil(alone.notice)
        XCTAssertEqual(BookExportWording.tracksMissing(["1.mp3", "2.mp3"]), "The tracks 1.mp3 and 2.mp3 are missing from the book.")
        XCTAssertEqual(
            BookExportWording.tracksMissing(["1.mp3", "2.mp3", "3.mp3", "4.mp3", "5.mp3"]),
            "The tracks 1.mp3, 2.mp3, 3.mp3, and 2 more are missing from the book."
        )
    }

    /// Only an exact file name in the spoken label replaces the name in
    /// the reason. Keep the source when the target has another extension.
    func testAnAudioFailureNamesItsTrackOnceAndKeepsTheDiagnostic() {
        let error = AudioExportError.unreadableTrack("02.wav")
        let same = BookExportFailure(name: "02.wav", error: error)
        XCTAssertEqual(same.reason, "This file can't be converted. Export the audio unchanged instead.")
        XCTAssertEqual(same.logReason, error.logDescription)
        let other = BookExportFailure(name: "02.m4b", error: error)
        XCTAssertEqual(other.reason, error.localizedDescription)
        XCTAssertEqual(other.logReason, error.logDescription)
    }

    /// A track that isn't audio, and an Ogg one, which TextMouth never hands
    /// to Apple's decoders, are refused by name, with nothing left behind.
    func testATrackThatCannotBeReadIsNamed() throws {
        let world = try makeIntegrationWorld("Audio Unreadable")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1])
        let track = book.bookFileURL.appendingPathComponent("02.wav")
        // The start of an Ogg page under a WAVE file's name: the check reads the bytes, not the name.
        for bytes in [Data("no sound at all".utf8), Data("OggS".utf8) + Data(count: 60)] {
            try bytes.write(to: track)
            let destination = try makeSandboxDirectory("Audio Unreadable Folder \(bytes.count)")

            let outcome = export(book, as: .m4b, to: destination)

            XCTAssertEqual(outcome.failures.map(\.reason), ["“02.wav” can't be converted. Export the audio unchanged instead."])
            XCTAssertEqual(try names(in: destination), [])
        }
    }

    /// Check the estimate before encoding. Two mono seconds at 8 kHz and
    /// 16 bits need about 32,000 bytes. On one volume the phone needs room
    /// for the scratch file and its copy, the Mac only for the file.
    func testADiskWithoutRoomIsToldOfFirst() throws {
        let world = try makeIntegrationWorld("Audio No Room")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1])
        let destination = try makeSandboxDirectory("Audio No Room Folder")
        let before = try contents(of: book.bookFileURL)
        var speech = SpeechExportContext.live
        speech.environment.freeSpace = { _ in 1_000 }
        speech.environment.sameVolume = { _, _ in true }
        for delivery in [BookExportDelivery.moving, .coordinatedCopy] {
            let outcome = BookExportService.export(
                [BookExportService.offer(for: book)], kinds: [.audio], conversions: conversions(.wav), to: destination,
                chapters: { _ in XCTFail("Encoding started without room for the file") },
                speech: speech, delivery: delivery
            )
            let reason = SpeechExportError.notEnoughSpace(needed: delivery.copies ? 64_000 : 32_000).localizedDescription
            XCTAssertTrue(reason.contains("needs about"), reason)
            XCTAssertEqual(outcome.failures.map(\.reason), [reason])
            XCTAssertEqual(outcome.exported, [])
            XCTAssertEqual(try names(in: destination), [])
            XCTAssertEqual(try contents(of: book.bookFileURL), before)
        }
    }

    /// The disk can also fill after a successful render. Let the regular
    /// exclusive copy create the final name and write into it, then fail.
    /// What it wrote and the scratch copy must both disappear.
    func testADiskThatFillsDuringDeliveryKeepsOnlyTheEarlierFile() throws {
        let world = try makeIntegrationWorld("Audio Delivery Full")
        let book = try world.makeSilentAudioBook(title: "Port Fees", trackDurations: [1, 1])
        let before = try contents(of: book.bookFileURL)
        let destination = try makeSandboxDirectory("Audio Delivery Full Folder")
        let old = Data("earlier export".utf8)
        try old.write(to: destination.appendingPathComponent("Port Fees.flac"))
        let staging = try makeSandboxDirectory("Audio Delivery Staging")
        let bytesWritten = OSAllocatedUnfairLock(initialState: 0)
        let delivery = BookExportDelivery(copies: true, makeScratchFolder: { _ in
            let folder = staging.appendingPathComponent("partial", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            return folder
        }, deliver: { scratch, target, _ in
            try BookExportService.copyExclusively(scratch, to: target, copyContents: { _, target, copy in
                try copy()
                let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                bytesWritten.withLock { $0 = size }
                throw CocoaError(.fileWriteOutOfSpace)
            })
        })

        let outcome = BookExportService.export(
            [BookExportService.offer(for: book)], kinds: [.audio], conversions: conversions(.flac), to: destination,
            delivery: delivery
        )

        XCTAssertGreaterThan(bytesWritten.withLock { $0 }, 0)
        XCTAssertEqual(outcome.failures.map(\.reason), [CocoaError(.fileWriteOutOfSpace).localizedDescription])
        XCTAssertEqual(outcome.exported, [])
        XCTAssertEqual(try names(in: staging), [])
        XCTAssertEqual(try contents(of: destination), ["Port Fees.flac": old])
        XCTAssertEqual(try contents(of: book.bookFileURL), before)
    }

    /// A Mac left idle is kept awake while audio is converted, once for each
    /// file, and let go when the conversion fails too.
    func testTheMacStaysAwakeWhileAudioIsConverted() throws {
        let world = try makeIntegrationWorld("Audio Awake")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1])
        let held = ["hold \(AudioExportJob.powerAssertionReason)", "release 7"]
        for (joined, room) in [(true, Int64.max), (false, .max), (true, 1_000)] {
            let power = RecordedPower()
            var speech = SpeechExportContext.live
            speech.environment.power = power.assertion
            speech.environment.freeSpace = { _ in room }

            let outcome = BookExportService.export(
                [BookExportService.offer(for: book)], kinds: [.audio], conversions: conversions(.m4b, joined: joined),
                to: try makeSandboxDirectory("Audio Awake Folder \(joined) \(room)"), speech: speech
            )

            XCTAssertEqual(outcome.failures.isEmpty, room == .max)
            XCTAssertEqual(power.entries, joined ? held : held + held)
        }
    }

    /// A WAVE file holds 4 GB and an AIFF file 2 GB, which a long book passes:
    /// it is refused before it is begun, with both sizes. The others hold any.
    func testAFileLargerThanItsFormatHoldsIsRefused() throws {
        let fiveGigabytes: Int64 = 5_000_000_000
        for format in AudioExportFormat.allCases {
            let limit = format.renderFormat.largestFile
            XCTAssertEqual(limit != nil, [.wav, .aiff].contains(format), format.title)
            guard limit != nil else {
                XCTAssertNoThrow(try AudioExportJob.checkSize(fiveGigabytes, of: format))
                continue
            }
            XCTAssertNoThrow(try AudioExportJob.checkSize(1_000_000_000, of: format))
            XCTAssertThrowsError(try AudioExportJob.checkSize(fiveGigabytes, of: format)) { error in
                XCTAssertEqual(error as? AudioExportError, .tooLarge(format: format, needed: fiveGigabytes))
                XCTAssertTrue(error.localizedDescription.contains(format.title))
            }
        }
    }

    /// A book whose track is only in the cloud is named as one in the cloud,
    /// and nothing is downloaded or written.
    func testABookInTheCloudIsNamed() throws {
        let world = try makeIntegrationWorld("Audio Cloud")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1])
        let destination = try makeSandboxDirectory("Audio Cloud Folder")
        let access = MaintenanceFileAccess(isDataless: { $0.lastPathComponent == "02.wav" })
        let package = book.tmbDirectory
        let indexAway = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { $0 == package })
        let late = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { $0.lastPathComponent == "02.wav" })
        let before = try contents(of: book.bookFileURL)
        // A visible placeholder, a refused index, and a refused track read
        // after a fully local offer must all keep the book in the cloud.
        for (listing, writing) in [(access, access), (indexAway, indexAway), (MaintenanceFileAccess.live, late)] {
            let outcome = BookExportService.export(
                [BookExportService.offer(for: book, access: listing)], kinds: [.audio], conversions: conversions(.m4b),
                to: destination, access: writing
            )
            XCTAssertEqual(outcome.booksInCloud.count, 1)
            XCTAssertEqual(outcome.failures, [])
            XCTAssertEqual(outcome.exported, [])
            XCTAssertEqual(try names(in: destination), [])
            XCTAssertEqual(try contents(of: book.bookFileURL), before)
        }
    }

    /// An MP3 holds 255 chapters: of a book of 300 headings it keeps the first
    /// 255, and the end says so.
    func testChaptersPastTheFormatsLimitAreToldOf() async throws {
        let world = try makeIntegrationWorld("Audio Chapters")
        let book = try world.makeSegmentedAudioBook(
            title: "Buoy List",
            files: ["buoys.wav": 30],
            sections: (0..<300).map {
                AudioSegment(title: "Buoy \($0 + 1)", file: "buoys.wav", startTime: Double($0) / 10, endTime: Double($0 + 1) / 10)
            }
        )
        let destination = try makeSandboxDirectory("Audio Chapters Folder")

        let outcome = export(book, as: .mp3, to: destination)

        XCTAssertEqual(outcome.chapterLosses, [BookExportChapterLoss(fileName: "Buoy List.mp3", kept: 255, total: 300)])
        XCTAssertEqual(
            BookExportWording.chaptersLeftOut(outcome.chapterLosses),
            ["Buoy List.mp3 has only the first 255 of 300 chapters, the most its format holds."]
        )
        let read = try await AudioEditBase.load(destination.appendingPathComponent("Buoy List.mp3"), name: "Buoy List.mp3")
        XCTAssertEqual(read.chapters.count, 255)
    }

    // MARK: - A List Beside It

    /// A new file arriving after the dialog opened is outside the chosen
    /// audio. A CUE made from a fresh listing would describe a different
    /// book. Refuse the list while keeping the two offered tracks.
    func testACueCannotDescribeADifferentSetOfTracks() async throws {
        let world = try makeIntegrationWorld("Audio List Changed")
        let book = try world.makeSilentAudioBook(title: "Port Fees", trackDurations: [1, 1])
        let offer = BookExportService.offer(for: book)
        let destination = try makeSandboxDirectory("Audio List Changed Result")
        try ToneWriting.writeWAVE([.silence(3)], to: book.bookFileURL.appendingPathComponent("03.wav"), sampleRate: 8_000)
        let before = try contents(of: book.bookFileURL)
        var chosen = conversions(.flac)
        chosen[.headings] = .chapterList(.cueSheet, of: .headings)

        let outcome = BookExportService.export([offer], kinds: [.audio, .headings], conversions: chosen, to: destination)

        XCTAssertEqual(outcome.failures.map(\.reason), [AudioExportError.changedSource("Port Fees").localizedDescription])
        XCTAssertEqual(try names(in: destination), ["Port Fees.flac"])
        let read = try await AudioEditBase.load(destination.appendingPathComponent("Port Fees.flac"), name: "Port Fees.flac")
        XCTAssertEqual(Double(read.frames) / read.sampleRate, 2, accuracy: Self.tolerance)
        XCTAssertEqual(read.chapters.count, 2)
        XCTAssertEqual(try contents(of: book.bookFileURL), before)
    }

    /// A CUE sheet exported together with the joined file names that file and
    /// gives each heading its time there; beside tracks converted each on its
    /// own, it names them in their new format.
    func testACUESheetNamesTheConvertedAudio() throws {
        let world = try makeIntegrationWorld("Audio Sheet")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 2, 1])
        for joined in [true, false] {
            let destination = try makeSandboxDirectory("Audio Sheet Folder \(joined)")
            var chosen = conversions(.m4b, joined: joined)
            chosen[.headings] = .chapterList(.cueSheet, of: .headings)

            let outcome = BookExportService.export(
                [BookExportService.offer(for: book)], kinds: [.audio, .headings], conversions: chosen, to: destination
            )

            XCTAssertEqual(outcome.failures, [])
            let sheet = try CueSheet.read(at: destination.appendingPathComponent("Tide Clock Recordings.cue"))
            XCTAssertEqual(sheet.tracks.map(\.startFrame), joined ? [0, 75, 225] : [0, 0, 0])
            XCTAssertEqual(sheet.files.count, joined ? 1 : 3)
            for file in sheet.files {
                XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent(file).path), file)
            }
        }
    }

    /// Audacity labels mark one audio file, so a book of tracks has them only
    /// beside its joined file, each heading at its time there.
    func testAudacityLabelsMarkTheJoinedFile() throws {
        let world = try makeIntegrationWorld("Audio Labels")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 2, 1])
        for joined in [true, false] {
            let destination = try makeSandboxDirectory("Audio Labels Folder \(joined)")
            var chosen = conversions(.m4b, joined: joined)
            chosen[.headings] = .chapterList(.audacityLabels, of: .headings)

            let outcome = BookExportService.export(
                [BookExportService.offer(for: book)], kinds: [.audio, .headings], conversions: chosen, to: destination
            )

            XCTAssertEqual(outcome.failures.count, joined ? 0 : 1)
            guard joined else { continue }
            let labels = try String(contentsOf: destination.appendingPathComponent("Tide Clock Recordings.txt"), encoding: .utf8)
            let starts = labels.split(whereSeparator: \.isNewline).compactMap { $0.split(separator: "\t").first.flatMap { Double($0) } }
            XCTAssertEqual(starts, [0, 1, 3], labels)
        }
    }

    // MARK: - The Dialog

    /// The Audio checkbox's picker offers the audio unchanged, which it starts
    /// at, then every format, each with what becomes of the chapters; the
    /// tracks' option shows only once a format is chosen for a book of several
    /// tracks, and the checkbox then says what it writes.
    func testTheDialogOffersEveryFormatAndJoining() async throws {
        let world = try makeIntegrationWorld("Audio Dialog")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1])
        let model = BookExportModel(books: [book], destination: try makeSandboxDirectory("Audio Dialog Folder"))
        await model.load()
        model.setChecked(true, for: .audio)
        let audio = try XCTUnwrap(model.choices.first { $0.kind == .audio })

        let choices = model.conversionChoices(for: .audio)
        XCTAssertEqual(choices.map(\.name), ["Unchanged"] + AudioExportFormat.allCases.map(\.title))
        XCTAssertEqual(Set(choices.map(\.id)).count, choices.count)
        XCTAssertTrue(choices.dropFirst().allSatisfy { $0.hint.localizedCaseInsensitiveContains("chapters") }, "\(choices)")
        XCTAssertEqual(choices.first { $0.id == AudioExportFormat.flac.choiceID }?.hint, "Large files with at most 999 chapters each.")
        XCTAssertEqual(BookExportWording.convertToLabel(for: .audio), "Convert audio to")
        XCTAssertEqual(AudioExportError.changedSource("02.wav").localizedDescription, "“02.wav” changed. Close this dialog and try again.")
        XCTAssertEqual(model.conversionID(for: .audio), AudioExportFormat.unchangedChoiceID)
        XCTAssertNil(model.conversions[.audio])
        XCTAssertFalse(model.offersJoiningTracks)

        model.setConversionID(AudioExportFormat.mp3.choiceID, for: .audio)
        XCTAssertTrue(model.offersJoiningTracks)
        XCTAssertEqual(model.conversions[.audio], .audio(AudioExportConversion(format: .mp3, joinsTracks: true)))
        XCTAssertEqual(model.label(for: audio), "Audio as MP3")

        model.joinsTracks = false
        XCTAssertEqual(model.conversions[.audio], .audio(AudioExportConversion(format: .mp3, joinsTracks: false)))
        XCTAssertEqual(model.label(for: audio), "Audio as MP3, 2 files")
    }

    /// The progress says that the audio is converted, and how far one file is.
    func testTheProgressFollowsTheFileUnderWay() {
        XCTAssertEqual(BookExportProgress.part(of: nil, audio: 0.25), 0.25)
        XCTAssertEqual(BookExportProgress.part(of: nil), 0)
        XCTAssertEqual(PhoneExportTaskMirror.fraction(done: 1, total: 2, speech: nil, audio: 0.5), 0.75)
        XCTAssertEqual(AudioExportWording.converting, "Converting the audio…")
    }

    // MARK: - Helpers

    /// The number of decoded frames, the loudness and pitch of each track
    /// away from encoder transitions, and the sound near the end. Allow
    /// lossy codecs a small change in level, never a lost track or tail.
    private func check(_ samples: [Float], against tones: [ToneWriting.Tone], format: AudioExportFormat, in name: String) throws {
        let rate = 44_100.0
        let lossy = Self.lossyFormats.contains(format)
        let seconds = tones.reduce(0) { $0 + $1.seconds }
        XCTAssertEqual(Double(samples.count) / rate, seconds, accuracy: Self.tolerance, name)
        var start = 0
        for tone in tones {
            let end = start + Int((tone.seconds * rate).rounded())
            let inset = min((end - start) / 4, lossy ? Int(0.1 * rate) : 2_000)
            let middle = try XCTUnwrap(samples[checked: (start + inset)..<(end - inset)], name)
            let level = tone.amplitude / Float(2).squareRoot()
            if tone.frequency > 0 {
                XCTAssertEqual(AudioTestFixtures.rms(middle), level, accuracy: lossy ? level * 0.12 : 0.001, name)
                XCTAssertEqual(ToneMeasurement.toneFrequency(middle, sampleRate: rate), tone.frequency, accuracy: 4, name)
                let tail = try XCTUnwrap(samples[checked: (end - inset)..<(end - inset / 5)], name)
                XCTAssertEqual(AudioTestFixtures.rms(tail), level, accuracy: lossy ? level * 0.15 : 0.01, name)
            } else {
                XCTAssertLessThan(AudioTestFixtures.rms(middle), 0.001, name)
            }
            start = end
        }
    }

    /// What an export of the audio as `format` is asked for, its tracks joined
    /// or not.
    private func conversions(_ format: AudioExportFormat, joined: Bool = true) -> [BookExportKind: BookExportConversion] {
        [.audio: .audio(AudioExportConversion(format: format, joinsTracks: joined))]
    }

    /// Exports the audio of `book` as `format` to `destination`.
    private func export(_ book: Book, as format: AudioExportFormat, joined: Bool = true, to destination: URL) -> BookExportOutcome {
        BookExportService.export(
            [BookExportService.offer(for: book)], kinds: [.audio], conversions: conversions(format, joined: joined), to: destination
        )
    }

    /// The names of everything in `folder`, hidden files too, in order.
    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// The bytes of every file in `folder`, by name.
    private func contents(of folder: URL) throws -> [String: Data] {
        try names(in: folder).reduce(into: [:]) { $0[$1] = try Data(contentsOf: folder.appendingPathComponent($1)) }
    }
}
