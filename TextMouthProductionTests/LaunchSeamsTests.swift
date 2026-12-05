import Foundation
import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The seams of the modules below the app (FR76, R108): the diagnostic log's
/// policy lives in TextMouthBase and writes through the sink each app installs
/// at launch, holding every line that passes before then so none is lost; the
/// interface language tells the app's `ObservableObject` through a hook the
/// app sets; and the parsers' braille readers, audiobook parser, and
/// document reader ask the braille translator, the audio metadata reader,
/// and the textutil converter the app installs, and are safe without them.
/// The gates here are a test's own, with no
/// sink until the test installs one, so the app's own log is never touched.
final class LaunchSeamsTests: XCTestCase {

    /// The data directory the recording sink writes against: a made-up one.
    private static let dataDirectory = URL(fileURLWithPath: "/Users/reader/.TextMouth", isDirectory: true)

    // MARK: - Lines Before the Sink

    /// Lines that pass before a sink is installed wait, and arrive through
    /// it in the order they came: the trace line with its mark, every line
    /// with the sink's data directory left out of its paths and its line
    /// breaks made spaces, each in its own log, and the events shown in the
    /// console only once they are written.
    func testLinesBeforeTheSinkWaitAndArriveInOrder() {
        let echoed = OSAllocatedUnfairLock<[String]>(initialState: [])
        let gate = DiagnosticLog.Gate(isTracing: { true }, now: { 0 }, echo: { line in echoed.withLock { $0.append(line) } })
        let root = Self.dataDirectory.path

        gate.record(.event, .storage, "FIRST_TAG: \(root)/Library/Fiction/Dune.tmb/content.md", in: .debug)
        gate.record(.trace, .playback, "a skip in \(root)/Library/Notes.tmb", in: .debug)
        gate.record(.event, .import, "SECOND_TAG: one line\nand another", in: .sleepTimer)

        XCTAssertNil(gate.installedSink, "a gate given no writer has no sink until one is installed")
        XCTAssertEqual(echoed.withLock { $0 }, [], "a held event is shown in the console only once it is written")

        let sink = RecordingSink(dataDirectory: Self.dataDirectory)
        gate.install(sink)

        XCTAssertEqual(
            sink.lines,
            [
                SinkLine("FIRST_TAG: Library/Fiction/Dune.tmb/content.md", .debug),
                SinkLine("TRACE playback: a skip in Library/Notes.tmb", .debug),
                SinkLine("SECOND_TAG: one line and another", .sleepTimer),
            ],
            "the held lines, in the order they came, policed against the sink's data directory"
        )
        XCTAssertEqual(
            echoed.withLock { $0 },
            ["FIRST_TAG: Library/Fiction/Dune.tmb/content.md", "SECOND_TAG: one line and another"],
            "the held events, shown in the console as they are written"
        )
        XCTAssertNotNil(gate.installedSink, "the sink is in place once the held lines are written")
    }

    /// Once a sink is installed, a line goes straight through it.
    func testLinesAfterTheSinkGoStraightThrough() {
        let gate = DiagnosticLog.Gate(isTracing: { false }, now: { 0 }, echo: { _ in })
        let sink = RecordingSink(dataDirectory: Self.dataDirectory)
        gate.install(sink)

        gate.record(.event, .app, "THIRD_TAG: \(Self.dataDirectory.path)/config.json", in: .debug)

        XCTAssertEqual(sink.lines, [SinkLine("THIRD_TAG: config.json", .debug)])
    }

    /// A process that never installs a sink, such as a test bundle without
    /// the app, holds no more than `heldLineLimit` lines: the first ones,
    /// which a late sink still receives, in order.
    func testHeldLinesStopAtTheLimit() {
        let gate = DiagnosticLog.Gate(isTracing: { false }, now: { 0 }, echo: { _ in })
        let limit = DiagnosticLog.heldLineLimit
        for index in 0..<(limit + 3) {
            gate.record(.event, .storage, "HELD_TAG: \(index)", in: .debug)
        }

        let sink = RecordingSink(dataDirectory: Self.dataDirectory)
        gate.install(sink)

        let lines = sink.lines
        XCTAssertEqual(lines.count, limit, "the lines held before the sink came, at most the limit")
        XCTAssertEqual(lines.first, SinkLine("HELD_TAG: 0", .debug))
        XCTAssertEqual(lines.last, SinkLine("HELD_TAG: \(limit - 1)", .debug))
    }

    /// With no data directory known, as before a sink is installed, a log
    /// line names a file by its name alone, never by its whole path.
    func testWithNoDataDirectoryAPathIsNamedByItsNameAlone() {
        let path = "/Users/reader/.TextMouth/Library/Fiction/Dune.tmb/content.md"
        XCTAssertEqual(DiagnosticLog.loggablePath(path, dataDirectory: DiagnosticLog.noDataDirectory), "content.md")
        XCTAssertEqual(DiagnosticLog.policed("ROOT_TAG: \(path)", dataDirectory: DiagnosticLog.noDataDirectory), "ROOT_TAG: \(path)")
    }

    // MARK: - The Braille Translation

    /// With no translator, as before the app installs one or in a process
    /// without the app, a braille translation fails as a missing helper does,
    /// so a braille book is refused with the import's own sentence, and
    /// nothing traps.
    func testABrailleTranslationWithNoTranslatorFailsAsAMissingHelperDoes() {
        XCTAssertThrowsError(
            try BrailleTranslation.translate(
                [EmphasizedText("⠓⠊")], table: "en-ueb-g2.ctb", direction: .brailleToPrint,
                workingIn: FileManager.default.temporaryDirectory, by: nil
            )
        ) { error in
            XCTAssertEqual(error as? BrailleTranslation.Failure, .failed)
        }
    }

    /// A translation goes to the translator it is given, with its texts in
    /// order, its table, and its direction, and comes back as that
    /// translator returns it; the words-alone form drops nothing but the
    /// emphasis.
    func testABrailleTranslationGoesThroughItsTranslator() throws {
        let folder = FileManager.default.temporaryDirectory
        let translated = try BrailleTranslation.translate(
            [EmphasizedText("⠓⠊"), EmphasizedText("⠃⠽⠑")], table: "en-ueb-g1.ctb", direction: .brailleToPrint,
            workingIn: folder, by: LabellingTranslator()
        )
        XCTAssertEqual(translated.map(\.text), ["back en-ueb-g1.ctb: ⠓⠊", "back en-ueb-g1.ctb: ⠃⠽⠑"])
    }

    // MARK: - An Audio File's Metadata

    /// With no reader, as before the app installs one, an audio file has no
    /// title, artist, or chapter markers, so the audiobook parser titles a
    /// book by its file's name and reads it as one chapter.
    func testAnAudioFileWithNoReaderHasNoMetadataOrChapters() async {
        let file = URL(fileURLWithPath: "/Users/reader/Audiobooks/Dune.m4b")
        let metadata = await AudioFileMetadata.metadata(of: file, by: nil)
        XCTAssertNil(metadata.title)
        XCTAssertNil(metadata.artist)
        let chapters = await AudioFileMetadata.chapters(of: file, by: nil)
        XCTAssertTrue(chapters.isEmpty, "\(chapters)")
    }

    /// The parser's questions go to the reader it is given, and its answers
    /// come back as that reader gives them.
    func testAnAudioFilesQuestionsGoToItsReader() async {
        let file = URL(fileURLWithPath: "/Users/reader/Audiobooks/Dune.m4b")
        let reader = NamingReader()
        let metadata = await AudioFileMetadata.metadata(of: file, by: reader)
        XCTAssertEqual(metadata.title, "Dune.m4b")
        XCTAssertEqual(metadata.artist, "Audiobooks")
        let chapters = await AudioFileMetadata.chapters(of: file, by: reader)
        XCTAssertEqual(chapters.map(\.title), ["Dune.m4b"])
        XCTAssertEqual(chapters.map(\.startTime), [0])
        XCTAssertEqual(chapters.map(\.duration), [60])
    }

    // MARK: - The Textutil Conversion

    /// With no converter, as before the app installs one, a textutil
    /// conversion fails as one of a file textutil cannot read does, so the
    /// document is refused with the import's own sentence, and nothing
    /// traps.
    func testATextutilConversionWithNoConverterFailsAsAnUnreadableDocument() {
        let file = URL(fileURLWithPath: "/Users/reader/Documents/Letters.rtf")
        XCTAssertThrowsError(
            try TextutilConversion.convert(
                file, as: .rtf, to: .html, workingIn: FileManager.default.temporaryDirectory, by: nil
            )
        ) { error in
            XCTAssertEqual(error as? TextutilConverter.Failure, .unreadable(.rtf))
        }
    }

    /// A conversion goes to the converter it is given, with its file, its
    /// format, and what it asks textutil to write, and comes back as that
    /// converter returns it.
    func testATextutilConversionGoesThroughItsConverter() throws {
        let file = URL(fileURLWithPath: "/Users/reader/Documents/Letters.odt")
        let folder = FileManager.default.temporaryDirectory
        let converter = LabellingConverter()
        XCTAssertEqual(
            try TextutilConversion.convert(file, as: .odt, to: .html, workingIn: folder, by: converter),
            "odt to html: Letters.odt"
        )
        XCTAssertEqual(
            try TextutilConversion.convert(file, as: .odt, to: .plainText, workingIn: folder, by: converter),
            "odt to txt: Letters.odt"
        )
    }

    // MARK: - The App's Launch

    /// The app installed the document reader's textutil converter at launch,
    /// so the reader's conversions run in the app's watched child.
    func testTheAppInstalledItsTextutilConverterAtLaunch() {
        let converter = TextutilConversion.installedConverter
        XCTAssertTrue(
            converter is TextutilConverter.ForParsers,
            "LaunchSeams.install() sets the textutil converter; found \(String(describing: converter))"
        )
    }

    /// The app installed the audiobook parser's reader at launch, so the
    /// parser reads titles, artists, and chapters as the player opens files.
    func testTheAppInstalledItsAudioMetadataReaderAtLaunch() {
        let reader = AudioFileMetadata.installedReader
        XCTAssertTrue(
            reader is AudioPlaybackService.ForParsers,
            "LaunchSeams.install() sets the audio metadata reader; found \(String(describing: reader))"
        )
    }

    /// The app installed the braille readers' translator at launch, so the
    /// parsers' translations run in the app's own (the Mac's helper, the
    /// iPhone's library).
    func testTheAppInstalledItsBrailleTranslatorAtLaunch() {
        let translator = BrailleTranslation.installedTranslator
        XCTAssertTrue(
            translator is BrailleTranslator.ForParsers,
            "LaunchSeams.install() sets the braille translator; found \(String(describing: translator))"
        )
    }

    /// The app installed its file sink first thing at launch, so the shared
    /// gate writes to the app's logs against the data directory in use.
    func testTheAppInstalledItsFileSinkAtLaunch() {
        let sink = DiagnosticLog.Gate.shared.installedSink
        XCTAssertTrue(sink is DiagnosticLogFileSink, "LaunchSeams.install() sets the file sink; found \(String(describing: sink))")
        XCTAssertEqual(DiagnosticLog.Gate.shared.dataDirectory, TextMouthPaths.root)
    }

    /// The app set the interface language's hook at launch, so a switch
    /// tells the menu bar's observer.
    @MainActor
    func testTheAppInstalledTheLanguageObserverAtLaunch() {
        XCTAssertNotNil(InterfaceLanguage.publishHook, "LaunchSeams.install() sets the observer's hook")
    }
}

// MARK: - A Sink of the Test's Own

/// One line a recording sink was given, and the log it was for.
private struct SinkLine: Equatable, CustomStringConvertible {
    let text: String
    let file: DiagnosticLog.File

    init(_ text: String, _ file: DiagnosticLog.File) {
        self.text = text
        self.file = file
    }

    var description: String { "\(file.rawValue): \(text)" }
}

/// A sink that keeps the lines it is given, in order, for a fixed data
/// directory.
private final class RecordingSink: DiagnosticLogSink {
    let dataDirectory: URL
    private let kept = OSAllocatedUnfairLock<[SinkLine]>(initialState: [])

    init(dataDirectory: URL) {
        self.dataDirectory = dataDirectory
    }

    /// The lines given so far.
    var lines: [SinkLine] {
        kept.withLock { $0 }
    }

    func append(_ line: String, to file: DiagnosticLog.File) {
        kept.withLock { $0.append(SinkLine(line, file)) }
    }
}

// MARK: - A Translator of the Test's Own

/// A braille translator that labels each text with the direction and table
/// it was asked for, so a test sees what reached it.
private struct LabellingTranslator: BrailleTranslating {
    func translate(
        _ texts: [EmphasizedText],
        table: String,
        direction: BrailleTranslation.Direction,
        workingIn folder: URL
    ) throws -> [EmphasizedText] {
        texts.map { EmphasizedText("\(direction.rawValue) \(table): \($0.text)") }
    }
}

/// An audio file reader that answers from the file's own path: its name as
/// the title and the only chapter's, a minute long, and its folder's name as
/// the artist, so a test sees which file reached it.
private struct NamingReader: AudioFileMetadataReading {
    func metadata(of url: URL) async -> (title: String?, artist: String?) {
        (title: url.lastPathComponent, artist: url.deletingLastPathComponent().lastPathComponent)
    }

    func chapters(of url: URL) async -> [AudioFileMetadata.Chapter] {
        [(title: url.lastPathComponent, startTime: 0, duration: 60)]
    }
}

/// A textutil converter that answers with the format, what it was asked to
/// write, and the file's name, so a test sees what reached it.
private struct LabellingConverter: TextutilConverting {
    func convert(
        _ source: URL,
        as format: TextutilInputFormat,
        to kind: TextutilConverter.Output,
        workingIn folder: URL
    ) throws -> String {
        "\(format.rawValue) to \(kind.conversionName): \(source.lastPathComponent)"
    }
}
