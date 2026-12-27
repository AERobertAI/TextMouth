import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

extension XCTestCase {
    /// Waits until the stand-in conversion has begun. Cancelling a job still
    /// in line skips its body entirely, including the check at cleanup.
    @MainActor
    func startConversionUntilCancelled(of book: Book, in library: LibraryViewModel, _ cleared: @escaping @MainActor () -> Void) async {
        let started = expectation(description: "The conversion began")
        started.assertForOverFulfill = false
        library.oggConversion.enqueue(bookID: book.id) {
            started.fulfill()
            try? await Task.sleep(for: .seconds(60))
            await Task.detached { try? await Task.sleep(for: .milliseconds(100)) }.value
            cleared()
            return .cancelled
        }
        await fulfillment(of: [started], timeout: 10)
    }
}

/// What the tests of a library's conversions share: books whose files say
/// they hold Opus, and a converter that copies silent AAC in their place.
///
/// Nothing here hands Opus to one of Apple's frameworks, in this process or in
/// a child (B06): the "Opus" is a made header without sound, a stand-in for
/// afinfo says what it holds, and what converts it copies silent AAC.
@MainActor
class OpusConversionTestCase: XCTestCase {
    /// Room for a second of sound, and none in it: the size a file must have
    /// for the length the stand-in for afinfo states.
    static let sound = Data(MPEG4TestFile.box("mdat", [UInt8](repeating: 0, count: 65_536)))
    /// A movie whose one sound track says it holds Opus.
    static let opus = Data(MPEG4TestFile.header(MPEG4TestFile.opus())) + sound
    /// An Ogg file that says it holds a second of Opus.
    static let ogg = Data(OggStreamBuilder.opusStream(granule: 48_312))

    // MARK: - Fixtures

    /// A library whose conversions write a second of silent AAC, and that
    /// AAC.
    func makeWorld(_ label: String) throws -> (world: IntegrationWorld, aac: Data) {
        let world = try makeIntegrationWorld(label)
        let aac = try makeSandboxDirectory("\(label) Converter").appendingPathComponent("silence.m4a")
        world.library.oggConversion.tool = try .writingSilence(at: aac)
        return (world, try Data(contentsOf: aac))
    }

    /// A book of one file, `name`, holding `aac`, indexed, listed, and read
    /// up to its fifth character; a test then writes over the file, as though
    /// it had held that all along.
    func makeBook(_ name: String, from aac: Data, in world: IntegrationWorld) throws -> (book: Book, file: URL) {
        let book = try world.makeOneFileAudioBook(
            title: (name as NSString).deletingPathExtension,
            fileName: name,
            savedPosition: ReadingPosition(chapterIndex: 0, characterOffset: 5)
        ) { file in
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try aac.write(to: file)
        }
        return (book, URL(fileURLWithPath: book.filePath))
    }

    /// "Harbor Dramas", a book of three tracks in the reverse of their names'
    /// order: silence that needs no conversion, a file of Opus, and `last`,
    /// which holds `sound`. Its folder of tracks comes with it.
    func makeBookOfTracks(
        endingWith last: String,
        holding sound: Data,
        in world: IntegrationWorld
    ) throws -> (book: Book, tracks: URL) {
        let packageName = "\(UUID().uuidString).tmb"
        let tracks = TextMouthPaths.tmbPath(folderPath: world.folder.path, tmbName: packageName)
            .appendingPathComponent("Tracks", isDirectory: true)
        try AudioTestFixtures.writeSilence(to: tracks.appendingPathComponent("01.wav"))
        try Self.opus.write(to: tracks.appendingPathComponent("02.m4a"))
        try sound.write(to: tracks.appendingPathComponent(last))
        try Data(#"{"order": ["\#(last)", "02.m4a", "01.wav"]}"#.utf8).write(to: tracks.appendingPathComponent(AudioManifest.fileName))
        let book = try world.indexAndList(Book(
            title: "Harbor Dramas", format: .audio, filePath: tracks.path, md5Hash: UUID().uuidString,
            folderPath: world.folder.path, tmbDirectoryName: packageName
        ), lasting: 1)
        return (book, tracks)
    }

    /// Has each conversion in `world` run the shell's `command` once the
    /// stand-in has made its copy, "$2", of the file it reads, "$3".
    func afterEachCopy(in world: IntegrationWorld, run command: String) {
        let copy = world.library.oggConversion.tool.command
        world.library.oggConversion.tool.command = { source, output, info, target in
            let arguments = copy(source, output, info, target).arguments
            return (URL(fileURLWithPath: "/bin/sh"), ["-c", #"cp "$1" "$2" && "# + command, "sh"] + arguments + [source.path])
        }
    }

    /// Has each conversion in `world` wait, once it has written its file, for
    /// the file this returns, about thirty seconds at most.
    func holdConversions(in world: IntegrationWorld) throws -> URL {
        let gate = try makeSandboxDirectory("Conversion Gate").appendingPathComponent("Finish")
        afterEachCopy(in: world, run: #"i=0; while [ ! -e '\#(gate.path)' ] && [ $i -lt 600 ]; do sleep 0.05; i=$((i + 1)); done"#)
        return gate
    }

    /// Waits until VoiceOver has heard `words`, said after the first `mark`
    /// announcements; `name` tells one case of a loop from the others. Every
    /// test that has a conversion cancelled ends with this: what came of the
    /// Cancel is said a moment after the conversion has gone, and would
    /// otherwise be heard in the next test.
    func waitUntilHeard(_ words: String, after mark: Int, _ name: String = "", line: UInt = #line) async {
        let isHeard = await eventually(timeout: 10) {
            VoiceOverAnnouncer.recordedAnnouncements.dropFirst(mark).contains { $0.message == words }
        }
        XCTAssertTrue(isHeard, "VoiceOver never heard “\(words)” \(name)", line: line)
    }

    /// Waits until the conversion of `book` is under way and has begun its
    /// hidden file, beside the book's one file or among its tracks.
    ///
    /// Only then may a test cancel it. The stand-in is a shell that starts
    /// `cp`. A Cancel before the file exists ends the shell alone, and `cp`
    /// goes on and leaves its file after TextMouth has cleared up. ffmpeg is
    /// one process, so nothing of it goes on.
    func waitUntilConverting(_ book: Book, in world: IntegrationWorld, line: UInt = #line) async {
        let hasBegun = await eventually(timeout: 30) {
            let file = URL(fileURLWithPath: book.filePath)
            let hidden = file.isFolder ? self.hiddenFiles(in: file) : self.hiddenFiles(beside: file)
            return world.library.oggConversion.underWay?.id == book.id && !hidden.isEmpty
        }
        XCTAssertTrue(hasBegun, "The conversion of \(book.title) never began", line: line)
    }

    /// Waits for the conversion of `book` that something asked for.
    func waitForConversion(of book: Book, in world: IntegrationWorld, line: UInt = #line) async {
        let ended = await eventually(timeout: 30) { !world.library.oggConversion.isConverting(book.id) }
        XCTAssertTrue(ended, "The conversion of \(book.title) never ended", line: line)
    }

    /// The hidden files beside `file`, which a conversion must not leave.
    func hiddenFiles(beside file: URL) -> [String] {
        hiddenFiles(in: file.deletingLastPathComponent())
    }

    /// The hidden files in `folder`.
    private func hiddenFiles(in folder: URL) -> [String] {
        OggTestFixtures.names(in: folder).filter { $0.hasPrefix(".") }
    }
}
