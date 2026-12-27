import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Edit Interface Text… on the iPhone (FR84): the person's file is filled
/// as the Mac fills it, shown in the editor, and saved through the service,
/// which checks the text first. A line of the person's own takes effect as
/// the save returns; a text with a problem of the whole file is not
/// written, and says its problem in the words Settings shows.
///
/// The editing is shared code, so these run in the Mac's test host. Every
/// file is in a folder of the test's own, and the engine is the test's own.
@MainActor
final class PhoneInterfaceTextEditingTests: XCTestCase {
    /// A service over a pack in memory and a file in a folder of this
    /// test's own, with the engine whose lines it sets.
    private func makeService() throws -> (service: InterfaceTextOverrides, file: URL, engine: InterfaceTextEngine) {
        let directory = TextMouthPaths.root.appendingPathComponent("PhoneInterfaceTextEditingTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent(TextMouthPaths.interfaceTextFileName)
        let engine = makeInterfaceTextEngine([
            "common.sleepTimer": ["en": "Sleep Timer", "es": "Temporizador de apagado"],
        ], log: InterfaceTextReportLog())
        let service = InterfaceTextOverrides(
            engine: engine,
            fileURL: { file },
            isUnavailable: { false },
            linesDidChange: {},
            log: { _ in }
        )
        addTeardownBlock { service.stop() }
        return (service, file, engine)
    }

    /// The document the editor would show for `service`'s file, in Spanish.
    private func open(_ service: InterfaceTextOverrides) async throws -> PhoneFileEditorDocument {
        switch await PhoneInterfaceTextEditing.open(service: service, language: "es") {
        case .success(let document):
            return document
        case .failure(let refusal):
            // Thrown, so the test fails with why the editor did not open.
            throw refusal
        }
    }

    /// A file of the person's own with one Spanish line.
    private static let oneLine = #"{"version": 1, "languages": {"es": {"lines": {"common.sleepTimer": {"text": "Reloj de sueño"}}}}}"#

    // MARK: - Opening

    /// A missing file is filled with the language's lines, as the Mac fills
    /// it, and the editor shows what was written, under its title.
    func testAMissingFileIsFilledAndShown() async throws {
        let (service, file, _) = try makeService()

        let document = try await open(service)

        XCTAssertEqual(document.kind, .interfaceText)
        XCTAssertEqual(document.title, "Interface Text")
        XCTAssertNil(document.notice)
        XCTAssertEqual(document.text, try String(contentsOf: file, encoding: .utf8))
        XCTAssertTrue(document.text.contains("common.sleepTimer"), document.text)
        XCTAssertTrue(document.text.contains("Temporizador de apagado"), document.text)
    }

    /// A file of a version this TextMouth does not know opens as it is, and
    /// the screen says it was left alone, in the Mac's words.
    func testAFileOfAnUnknownVersionOpensAsItIsAndSaysSo() async throws {
        let (service, file, _) = try makeService()
        let text = #"{"version": 2, "languages": {"fr": {"lines": {}}}}"#
        try Data(text.utf8).write(to: file)

        let document = try await open(service)

        XCTAssertEqual(document.text, text)
        XCTAssertEqual(document.notice, InterfaceTextOverridesWording.editVersionUnknown)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), text)
    }

    // MARK: - Saving

    /// A save with a line of the person's own writes the file and puts the
    /// line in force, as a save in the Mac's editor does, and says how many
    /// lines are in use.
    func testASavePutsThePersonsLineInForce() async throws {
        let (service, file, engine) = try makeService()
        service.start(observing: NotificationCenter())
        let document = try await open(service)

        let outcome = await document.save(Self.oneLine)

        XCTAssertEqual(outcome, .saved(announcement: InterfaceTextOverridesWording.inUse(1)))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), Self.oneLine)
        let inForce = await eventually(timeout: 10) { engine.ownLines["es"]?["common.sleepTimer"] == .plain("Reloj de sueño") }
        XCTAssertTrue(inForce, "the person's line never took effect")
        XCTAssertEqual(service.outcome.inUse.count, 1)
    }

    /// A line ignored for a reason of its own is saved with the rest, and
    /// the count of ignored lines is said after the count in use.
    func testALineIgnoredOneByOneIsSavedAndCounted() async throws {
        let (service, file, _) = try makeService()
        let document = try await open(service)
        let text = #"{"version": 1, "languages": {"es": {"lines": {"common.noSuchLine": {"text": "Nada"}}}}}"#

        let outcome = await document.save(text)

        XCTAssertEqual(outcome, .saved(announcement: SentenceWording.joined([
            InterfaceTextOverridesWording.inUse(0),
            InterfaceTextOverridesWording.ignored(1),
        ]), includesNotice: true))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), text)
    }

    /// A text that is not JSON, or of a version not known, is refused in
    /// the words Settings shows for the file's problem, and nothing is
    /// written: the file stays as it was.
    func testATextWithAProblemOfTheWholeFileIsRefusedAndNotWritten() async throws {
        let (service, file, _) = try makeService()
        try Data(Self.oneLine.utf8).write(to: file)
        let document = try await open(service)

        let notJSON = await document.save(#"{"version": 1, "languages": {"#)
        let unknownVersion = await document.save(#"{"version": 7, "languages": {}}"#)

        XCTAssertEqual(notJSON, .refused(InterfaceTextOverridesWording.fileProblemLine(
            reason: InterfaceTextOverridesWording.reason(InterfaceTextFileProblem.notJSON)
        )))
        XCTAssertEqual(unknownVersion, .refused(InterfaceTextOverridesWording.fileProblemLine(
            reason: InterfaceTextOverridesWording.reason(InterfaceTextFileProblem.unknownVersion)
        )))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), Self.oneLine)
    }

    /// The service's save says what the text comes to, and refuses to write
    /// while the data directory is unavailable.
    func testTheServiceSavesOnlyWhatItCanCheckAndWrite() async throws {
        let (service, file, _) = try makeService()

        let saved = await service.saveEdited(Data(Self.oneLine.utf8))

        guard case .saved(let outcome) = saved else {
            return XCTFail("a good file was not saved: \(saved)")
        }
        XCTAssertEqual(outcome.inUse.map(\.id), ["common.sleepTimer"])
        XCTAssertNil(outcome.fileProblem)
        let bytes = await service.fileDataForEditing()
        XCTAssertEqual(bytes, Data(Self.oneLine.utf8))
        XCTAssertEqual(try Data(contentsOf: file), Data(Self.oneLine.utf8))

        let unavailable = InterfaceTextOverrides(
            engine: makeInterfaceTextEngine(["common.sleepTimer": ["en": "Sleep Timer"]], log: InterfaceTextReportLog()),
            fileURL: { file },
            isUnavailable: { true },
            linesDidChange: {},
            log: { _ in }
        )
        let refused = await unavailable.saveEdited(Data("{}".utf8))
        guard case .failed = refused else {
            return XCTFail("a save was written while the data directory was unavailable: \(refused)")
        }
        XCTAssertEqual(try Data(contentsOf: file), Data(Self.oneLine.utf8))
    }
}
