import Foundation
import os
import XCTest
@testable import TextMouth

/// The seams of the modules below the app (FR76, R108): the diagnostic log's
/// policy lives in TextMouthBase and writes through the sink each app installs
/// at launch, holding every line that passes before then so none is lost; and
/// the interface language tells the app's `ObservableObject` through a hook the
/// app sets. The gates here are a test's own, with no sink until the test
/// installs one, so the app's own log is never touched.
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

    // MARK: - The App's Launch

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
