import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// `QuickTimeChapterTrack` reads the chapters of an MPEG-4 file's chapter
/// track from the file's own bytes, so that a conversion keeps them (FU81).
/// The files are a real sample's bytes, and ones built box by box whose sound
/// track says it is Opus and holds none: nothing here opens an Apple framework.
final class QuickTimeChapterTrackTests: XCTestCase {
    /// A folder of the test's own, removed when the test ends.
    private var folder: URL! // lint-ok: set in setUp, guarded in tearDown, as the other audio tests do

    override func setUpWithError() throws {
        folder = try AudioTestFixtures.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed.
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    // MARK: - Building a File

    /// One chapter of a built file: the bytes of its title, the boxes that
    /// follow the title in its sample, and its length in the track's ticks.
    private struct Sample {
        var title: [UInt8]
        var after: [UInt8] = []
        var ticks: UInt32 = 1_000

        /// The sample as the file holds it: the title's length comes first.
        var bytes: [UInt8] { [UInt8(title.count >> 8), UInt8(title.count & 0xFF)] + title + after }
    }

    /// A chapter called `title`, `ticks` long.
    private func sample(_ title: String, ticks: UInt32 = 1_000) -> Sample {
        Sample(title: Array(title.utf8), ticks: ticks)
    }

    /// The bytes of a file whose sound track names track `named` as its
    /// chapters, and whose track 2, of the kind `kind`, holds `samples`, a
    /// thousand ticks to the second.
    /// - Parameters:
    ///   - chunks: How many samples each chunk holds; one chunk of all when nil.
    ///   - index: Whether the chunks' places take four bytes or eight.
    ///   - edits: Track 2's `edts` box.
    ///   - table: Track 2's sample table in place of the right one.
    ///   - rest: What ends the movie box.
    private func file(
        _ samples: [Sample], chunks: [Int]? = nil, index: MPEG4TestFile.ChunkIndex = .fourBytes, kind: String = "text",
        named: UInt32 = 2, rate: UInt32 = 1_000, longTimes: Bool = false, edits: [UInt8] = [], table: [UInt8]? = nil, rest: [UInt8] = []
    ) -> [UInt8] {
        typealias File = MPEG4TestFile
        let sizes = samples.map(\.bytes.count)
        let counts = chunks ?? [samples.count]
        let start = File.fileType().count + 8
        // Each chunk starts where the samples before it end.
        let places = counts.indices.map { start + sizes.prefix(counts[..<$0].reduce(0, +)).reduce(0, +) }
        let right = joinedBytes(
            File.box("stts", File.words(0, UInt32(samples.count)), samples.flatMap { File.words(1, $0.ticks) }),
            File.box("stsc", File.words(0, UInt32(counts.count)), counts.enumerated().flatMap { File.words(UInt32($0.offset + 1), UInt32($0.element), 1) }),
            File.box("stsz", File.words(0, 0, UInt32(sizes.count)), sizes.flatMap { File.words(UInt32($0)) }),
            File.box(index.rawValue, File.words(0, UInt32(places.count)), places.flatMap {
                index == .fourBytes ? File.words(UInt32($0)) : File.words(0, UInt32($0))
            })
        )
        let sound = File.track(id: 1, media: File.box("tref", File.box("chap", File.words(named))) + File.media(File.opus()))
        let titles = File.track(id: 2, media: edits + File.media(kind: kind, rate: rate, table: table ?? right), longTimes: longTimes)
        return File.fileType() + File.box("mdat", samples.flatMap(\.bytes))
            + File.box("moov", File.movieHeader(nextTrack: 3), sound, titles, rest)
    }

    /// A file of `bytes` in the test's folder.
    private func write(_ bytes: [UInt8]) throws -> URL {
        let url = folder.appendingPathComponent("Harbor Dramas.m4b")
        try Data(bytes).write(to: url)
        return url
    }

    /// Checks that the reader finds `titles` at `starts` in a file of `bytes`.
    private func check(_ bytes: [UInt8], _ titles: [String], at starts: [TimeInterval], line: UInt = #line) throws {
        let chapters = QuickTimeChapterTrack.read(at: try write(bytes))
        XCTAssertEqual(chapters.map(\.title), titles, line: line)
        XCTAssertEqual(chapters.map(\.start), starts, line: line)
    }

    // MARK: - What a Conversion Keeps

    /// The fault: a file whose chapters only its chapter track names lost
    /// them in a conversion. Both of the iPhone's containers, and the Mac's
    /// `chaptersToKeep`, now have them, the first from the file's start.
    func testAConversionKeepsAChapterTracksChapters() throws {
        let edits = MPEG4TestFile.box("edts", MPEG4TestFile.box("elst", MPEG4TestFile.words(0, 1, 500, 0xFFFF_FFFF, 0x0001_0000)))
        let url = try write(file([sample("Slipway"), sample("Breakwater", ticks: 2_500), sample("Towpath")], edits: edits))
        XCTAssertEqual(NeroChapterReader.read(at: url), [], "the file has no Nero list")
        let kept = [
            NeroChapterReader.Chapter(title: "Slipway", start: 0), NeroChapterReader.Chapter(title: "Breakwater", start: 1.5),
            NeroChapterReader.Chapter(title: "Towpath", start: 4),
        ]
        XCTAssertEqual(NeroChapterReader.chaptersToKeep(of: url), kept)
        XCTAssertEqual(ImportAudioConverter.convertedMetadata(of: url, as: .mpeg4).chapters, kept)
        XCTAssertEqual(ImportAudioConverter.convertedMetadata(of: url, as: .threeGPP).chapters, kept)
    }

    /// A file with both lists keeps its chapter track's, which is the one the
    /// book shows; without a track that has any, its Nero list's.
    func testTheChapterTrackComesBeforeTheNeroList() throws {
        let nero = MPEG4TestFile.userData(chapters: [("From the Nero list", 0)])
        let both = try write(file([sample("From the track")], rest: nero))
        XCTAssertEqual(NeroChapterReader.chaptersToKeep(of: both).map(\.title), ["From the track"])
        let neroAlone = try write(file([], rest: nero))
        XCTAssertEqual(NeroChapterReader.chaptersToKeep(of: neroAlone).map(\.title), ["From the Nero list"])
    }

    /// A real writer's file: the sample's chapter track says what its Nero
    /// list says.
    func testTheRealSample() throws {
        let sample = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("TestData/format-samples/m4b-chapters/three-tones.m4b")
        let chapters = QuickTimeChapterTrack.read(at: sample)
        XCTAssertEqual(chapters, NeroChapterReader.read(at: sample))
        XCTAssertEqual(chapters.map(\.start), [0, 1.5, 3])
    }

    // MARK: - The Forms a Track Takes

    /// Chunks of different sizes, places of eight bytes, samples of one size,
    /// dates of eight bytes, and a subtitle track all read the same.
    func testEveryLayoutOfTheTables() throws {
        let titles = ["Prologue", "One", "Two and a half", "Three"]
        let samples = titles.map { sample($0) }
        let starts: [TimeInterval] = [0, 1, 2, 3]
        try check(file(samples), titles, at: starts)
        try check(file(samples, chunks: [1, 2, 1]), titles, at: starts)
        try check(file(samples, chunks: [1, 1, 1, 1], index: .eightBytes), titles, at: starts)
        try check(file(samples, longTimes: true), titles, at: starts)
        try check(file(samples, kind: "sbtl"), titles, at: starts)

        // One size for every sample, one length, and one run of chunks for all of them.
        let even = [sample("Part A"), sample("Part B"), sample("Part C")]
        let place = UInt32(MPEG4TestFile.fileType().count + 8)
        let words = MPEG4TestFile.words
        let table = joinedBytes(
            MPEG4TestFile.box("stts", words(0, 1, 3, 1_000)), MPEG4TestFile.box("stsc", words(0, 1, 1, 1, 1)),
            MPEG4TestFile.box("stsz", words(0, 8, 3)), MPEG4TestFile.box("stco", words(0, 3, place, place + 8, place + 16))
        )
        try check(file(even, table: table), ["Part A", "Part B", "Part C"], at: [0, 1, 2])
    }

    /// A title is UTF-8, UTF-16 in either order after its mark, or a Windows
    /// tool's text; what follows it in the sample is no part of it.
    func testTheTextOfATitle() throws {
        let encoding = MPEG4TestFile.box("encd", MPEG4TestFile.words(0x0000_0100))
        let bigEndian = "Café".utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
        let littleEndian = "Café".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        let samples = [
            Sample(title: Array("Café".utf8), after: encoding), Sample(title: [0xFE, 0xFF] + bigEndian, after: encoding),
            Sample(title: [0xFF, 0xFE] + littleEndian), Sample(title: [0x43, 0x61, 0x66, 0xE9]), Sample(title: []),
        ]
        try check(file(samples), ["Café", "Café", "Café", "Café", ""], at: [0, 1, 2, 3, 4])
    }

    /// An edit list moves the chapters: later by the empty edits at its
    /// start, in either version, and earlier by what it cuts off the track's
    /// start, whose chapters are gone.
    func testAnEditListMovesTheChapters() throws {
        let words = MPEG4TestFile.words
        /// Track 2's edits, of the version and rows `list`.
        func edits(_ list: [UInt8]) -> [UInt8] { MPEG4TestFile.box("edts", MPEG4TestFile.box("elst", list)) }
        let samples = [sample("One"), sample("Two"), sample("Three")]
        let late = words(0, 2, 5_000, 0xFFFF_FFFF, 0x0001_0000, 3_000, 0, 0x0001_0000)
        try check(file(samples, edits: edits(late)), ["One", "Two", "Three"], at: [5, 6, 7])
        let long = words(0x0100_0000, 2, 0, 5_000, 0xFFFF_FFFF, 0xFFFF_FFFF) + words(0x0001_0000, 0, 3_000, 0, 0, 0x0001_0000)
        try check(file(samples, edits: edits(long)), ["One", "Two", "Three"], at: [5, 6, 7])
        let cut = words(0, 1, 1_500, 1_500, 0x0001_0000)
        try check(file(samples, edits: edits(cut)), ["Two", "Three"], at: [0, 0.5])
    }

    // MARK: - No Chapters

    /// A track of pictures, one that isn't there, no ticks to the second, and
    /// a file that is no MPEG-4 file have no chapters.
    func testWhatIsNoChapterTrack() throws {
        let samples = [sample("One"), sample("Two")]
        try check(file(samples, kind: "vide"), [], at: [])
        try check(file(samples, named: 9), [], at: [])
        try check(file(samples, named: 1), [], at: [])
        try check(file(samples, rate: 0), [], at: [])
        try check(Array("No boxes at all".utf8), [], at: [])
        try check([], [], at: [])
        XCTAssertEqual(QuickTimeChapterTrack.read(at: folder.appendingPathComponent("absent.m4b")), [])
    }

    /// Tables that lie about how much they hold give what can be read, and
    /// nothing traps: counts past the table's end, places past the file's,
    /// samples of an impossible size, and a file cut off at any byte.
    func testMalformedTablesAreBounded() throws {
        let samples = [sample("One"), sample("Two")]
        let place = UInt32(MPEG4TestFile.fileType().count + 8)
        let words = MPEG4TestFile.words
        let most = UInt32.max
        /// The four tables, each given by its rows.
        func table(times: [UInt8], runs: [UInt8], sizes: [UInt8], places: [UInt8]) -> [UInt8] {
            joinedBytes(
                MPEG4TestFile.box("stts", times), MPEG4TestFile.box("stsc", runs),
                MPEG4TestFile.box("stsz", sizes), MPEG4TestFile.box("stco", places)
            )
        }
        let times = words(0, 1, 2, 1_000), runs = words(0, 1, 1, 2, 1), sizes = words(0, 5, 2), places = words(0, 1, place)
        try check(file(samples, table: table(times: times, runs: runs, sizes: sizes, places: places)), ["One", "Two"], at: [0, 1])
        let counts = table(times: words(0, most, most, 1_000), runs: words(0, most, 1, most, 1), sizes: sizes, places: words(0, most, place))
        try check(file(samples, table: counts), ["One", "Two"], at: [0, 1])
        try check(file(samples, table: table(times: times, runs: runs, sizes: sizes, places: words(0, 1, most))), [], at: [])
        try check(file(samples, table: table(times: times, runs: runs, sizes: words(0, most, most), places: places)), [], at: [])
        try check(file(samples, table: table(times: times, runs: words(0, 0), sizes: sizes, places: places)), [], at: [])
        try check(file(samples, table: []), [], at: [])

        let whole = file(samples)
        for length in stride(from: 0, to: whole.count, by: 3) {
            _ = QuickTimeChapterTrack.read(at: try write(Array(whole.prefix(length))))
        }
    }
}
