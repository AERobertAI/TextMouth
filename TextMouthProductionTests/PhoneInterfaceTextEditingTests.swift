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

    /// Adding Spanish to a full file should neither rewrite the original
    /// on open nor lose edits in another language on Save. Exercise the
    /// same path with an existing file already too large for the editor.
    func testAddingALanguageAtTheLimitKeepsBothLanguagesAccessible() async throws {
        let (service, file, _) = try makeService()
        let limit = PhoneFileEditorLimits.largestTextBytes
        let header = #"{"version":1,"languages":{"en":{"lines":{"common.sleepTimer":{"text":"First"}}}},"extra":""#
        let suffix = #""}"#
        let full = header + String(repeating: "x", count: limit - header.utf8.count - suffix.utf8.count) + suffix
        try Data(full.utf8).write(to: file)
        let document = try await open(service)
        XCTAssertEqual(document.kind, .interfaceLanguage("es"))
        XCTAssertTrue(document.text.contains("Temporizador de apagado"))
        XCTAssertFalse(document.text.contains("First"))
        XCTAssertEqual(document.notice, PhoneFileEditorWording.oneLanguage)
        XCTAssertEqual(try Data(contentsOf: file), Data(full.utf8), "Opening wrote an oversized file")

        // A later edit to an invisible language must survive.
        let later = full.replacingOccurrences(of: "First", with: "Later")
        try Data(later.utf8).write(to: file)
        let saved = await document.save(Self.oneLine)
        XCTAssertEqual(saved, .saved(announcement: InterfaceTextOverridesWording.inUse(2)))
        let stored = try Data(contentsOf: file)
        XCTAssertGreaterThan(stored.count, limit)
        let reopened = try await open(service)
        XCTAssertTrue(reopened.text.contains("Reloj de sueño"))
        let english = try await PhoneInterfaceTextEditing.open(service: service, language: "en").get()
        XCTAssertTrue(english.text.contains("Later"))
        XCTAssertFalse(english.text.contains("Reloj de sueño"))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: stored) as? [String: Any])
        XCTAssertEqual((object["extra"] as? String)?.utf8.count, limit - header.utf8.count - suffix.utf8.count)

        // Even a syntactically valid paste cannot change a hidden language.
        let wrong = await reopened.save(#"{"languages":{"en":{"lines":{}}}}"#)
        XCTAssertEqual(wrong, .refused(InterfaceTextOverridesWording.fileProblemLine(reason: PhoneFileEditorWording.oneLanguage)))
        XCTAssertEqual(try Data(contentsOf: file), stored)

        // Nor is the text blamed for a file that has changed to one TextMouth can't add to.
        for (changed, problem) in [(#"{"version":2,"languages":{}}"#, InterfaceTextFileProblem.unknownVersion), ("{", .notJSON)] {
            try Data(changed.utf8).write(to: file)
            let refused = await reopened.save(Self.oneLine)
            XCTAssertEqual(refused, .refused(InterfaceTextOverridesWording.fileProblemLine(reason: InterfaceTextOverridesWording.reason(problem))))
            XCTAssertEqual(try Data(contentsOf: file), Data(changed.utf8))
        }
    }

    /// The draft of one language can outlive the file, as when the data
    /// directory is made anew, or find it empty. It still opens in its own
    /// editor, and only its Save makes the file again.
    func testALanguagesDraftCanBeSavedWithoutTheFile() async throws {
        for left in [nil, "", " \n"] as [String?] {
            let (service, file, _) = try makeService()
            if let left { try Data(left.utf8).write(to: file) }
            let document = try await PhoneInterfaceTextEditing.open(service: service, language: "es", scope: .languageOnly).get()
            XCTAssertEqual(document.kind, .interfaceLanguage("es"))
            XCTAssertTrue(document.text.contains("Temporizador de apagado"))
            XCTAssertEqual(try? String(contentsOf: file, encoding: .utf8), left)
            let saved = await document.save(Self.oneLine)
            XCTAssertEqual(saved, .saved(announcement: InterfaceTextOverridesWording.inUse(1)))
            let reopened = try await open(service)
            XCTAssertEqual(reopened.kind, .interfaceText)
            XCTAssertTrue(reopened.text.contains("Reloj de sueño"))
        }
    }

    /// A file that is too large, and has no languages to show one by one,
    /// since it isn't JSON or a later TextMouth wrote it, still says its
    /// size, and stays as it is.
    func testAnOversizedFileThatCannotBeSplitSaysItsSize() async throws {
        let limit = PhoneFileEditorLimits.largestTextBytes
        for start in ["{ not JSON", #"{"version":2,"languages":{}}"#] {
            let (service, file, _) = try makeService()
            let data = Data((start + String(repeating: " ", count: limit + 1 - start.utf8.count)).utf8)
            try data.write(to: file)
            guard case .failure(let refusal) = await PhoneInterfaceTextEditing.open(service: service, language: "es") else {
                return XCTFail("Opened \(start)")
            }
            XCTAssertEqual(refusal.message, SentenceWording.joined([
                InterfaceTextOverridesWording.editOpenFailed, PhoneFileEditorWording.tooLarge(bytes: limit + 1, limit: limit)
            ]))
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
    }

    /// A valid whole file one UTF-8 byte too large must be refused before
    /// the service, which accepts larger files, can replace the original.
    func testDirectSaveCannotStrandAnOversizedText() async throws {
        let (service, file, _) = try makeService()
        try Data(Self.oneLine.utf8).write(to: file)
        let limit = PhoneFileEditorLimits.largestTextBytes
        let text = Self.oneLine + String(repeating: " ", count: limit + 1 - Self.oneLine.utf8.count)
        let outcome = await PhoneInterfaceTextEditing.save(text, to: service)
        XCTAssertEqual(outcome, .refused(PhoneFileEditorWording.tooLarge(bytes: limit + 1, limit: limit)))
        XCTAssertEqual(try Data(contentsOf: file), Data(Self.oneLine.utf8))
    }

    /// A file can shrink between sessions. Even then a pending Spanish
    /// draft cannot become a whole-file replacement or use a French draft.
    func testRelaunchRespectsTheScopeOfEachDraft() async throws {
        let (service, file, _) = try makeService()
        let directory = file.deletingLastPathComponent().appendingPathComponent("drafts")
        let drafts = PhoneFileEditorDrafts(folder: { directory })
        let hub = PhoneFileEditorHub()
        hub.drafts = drafts
        hub.announce = { _ in }
        hub.announceAfterClosing = { _ in }
        let saved = #"{"languages":{"en":{"lines":{"common.sleepTimer":{"text":"Alarm"}}}}}"#
        try Data(saved.utf8).write(to: file)
        XCTAssertNil(drafts.keepNow(Self.oneLine, openedDigest: "prior", for: .interfaceLanguage("es")))
        XCTAssertNil(drafts.keepNow("French", openedDigest: "prior", for: .interfaceLanguage("fr")))
        XCTAssertNil(drafts.keepNow("Whole file", openedDigest: "prior", for: .interfaceText))

        await hub.editInterfaceText(service: service, language: "es")
        let whole = try XCTUnwrap(hub.screen)
        XCTAssertEqual(whole.document.kind, .interfaceText)
        XCTAssertEqual(whole.openingText, "Whole file")
        XCTAssertEqual(whole.document.text, saved)
        await whole.discard()
        await hub.editInterfaceText(service: service, language: "es")
        let spanish = try XCTUnwrap(hub.screen)
        XCTAssertEqual(spanish.document.kind, .interfaceLanguage("es"))
        XCTAssertEqual(spanish.openingText, Self.oneLine)
        XCTAssertTrue(spanish.notice?.contains(PhoneFileEditorWording.oneLanguage) == true)
        await spanish.save(spanish.openingText)
        XCTAssertNil(hub.screen)
        let result = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(result.contains("Alarm"))
        XCTAssertTrue(result.contains("Reloj de sueño"))
        let french = await drafts.draft(for: .interfaceLanguage("fr"))
        XCTAssertEqual(french?.text, "French")
    }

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

    // MARK: - Orders of Events

    /// A file's languages, and its top-level keys besides them and the
    /// version: none of either when it is missing or blank, and nil when
    /// TextMouth can't read it.
    private func parts(of data: Data?) -> (languages: [String: NSObject], others: NSDictionary)? {
        guard let data, !InterfaceTextOverridesFile.isBlank(data) else { return ([:], [:]) }
        guard var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: NSObject],
              root.removeValue(forKey: "version") == 1 as NSNumber,
              let languages = root.removeValue(forKey: "languages") as? [String: NSObject] else { return nil }
        return (languages, root as NSDictionary)
    }

    /// Two languages are opened and saved in any order, while something
    /// else makes the file larger than the limit, smaller, broken, or gone.
    /// What a page doesn't show always stays, and no readable file is
    /// refused for its size.
    func testNoOrderOfOpeningsAndSavesChangesWhatThePageDoesNotShow() async throws {
        let (service, file, _) = try makeService()
        let limit = 1_500
        var random = SeededGenerator(state: 451)
        func json(_ languages: [String], _ text: String, _ others: [String: Any] = ["version": 1]) throws -> Data {
            let lines: [String: Any] = ["lines": ["common.sleepTimer": ["text": text, "mine": [1, true]] as [String: Any]]]
            var root = others
            root["languages"] = Dictionary(uniqueKeysWithValues: languages.map { ($0, lines) })
            return try JSONSerialization.data(withJSONObject: root)
        }
        /// Now and then, the file as something else leaves it. es-MX is another name for es.
        func change(_ step: Int) throws {
            switch random.next() % 24 {
            case 0: try? FileManager.default.removeItem(at: file)
            case 1: try Data(" \n".utf8).write(to: file)
            case 2: try Data("{".utf8).write(to: file)
            case 3: try json(["es"], "Later", ["version": 2]).write(to: file)
            case 4...9:
                let text = random.next() % 2 == 0 ? "Line \(step)" : String(repeating: "á\"\n", count: 300)
                let languages = ["es", "es-MX", "en", "de"].filter { _ in random.next() % 2 == 0 }
                try json(languages, text, ["version": 1, "later": ["deep": [1, "x"]]]).write(to: file)
            default: break
            }
        }
        var seen: Set<String> = []
        for step in 0..<600 {
            let place = "Step \(step)"
            let language = random.next() % 2 == 0 ? "es" : "en"
            let isShown = { (part: (key: String, value: NSObject)) in InterfaceLanguage.carriedLanguage(part.key) == language }
            try change(step)
            let before = try? Data(contentsOf: file)
            let scope: InterfaceTextOverrides.EditScope = random.next() % 3 == 0 ? .languageOnly : .automatic
            let filled = await service.fillFileForEditing(language: language, limit: limit, scope: scope)
            let after = try? Data(contentsOf: file)
            var page = after, only: String?
            switch filled {
            case .written:
                seen.insert("filled")
                let (old, new) = (try XCTUnwrap(parts(of: before), place), try XCTUnwrap(parts(of: after), place))
                XCTAssertLessThanOrEqual(try XCTUnwrap(after).count, limit, place)
                XCTAssertEqual(new.others, old.others, place)
                XCTAssertEqual(new.languages.filter { $0.key != language }, old.languages, place)
            case .languageOnly(let data):
                seen.insert("one language")
                (page, only) = (data, language)
                XCTAssertEqual(after, before, place)
                let (whole, shown) = (try XCTUnwrap(parts(of: before), place), try XCTUnwrap(parts(of: data), place))
                let own = whole.languages.filter(isShown)
                XCTAssertEqual(shown.others, [:], place)
                XCTAssertEqual(own.isEmpty ? Array(shown.languages.keys) : [], own.isEmpty ? [language] : [], place)
                if !own.isEmpty { XCTAssertEqual(shown.languages, own, place) }
            default:
                seen.insert("left alone")
                XCTAssertEqual(after, before, place)
                XCTAssertTrue(parts(of: before) == nil || scope == .automatic && (before?.count ?? 0) <= limit, place)
                if scope == .languageOnly { continue }
            }

            try change(step)
            let current = try? Data(contentsOf: file)
            let edits = [page ?? Data(), Data(), try json([language], "Mine \(step)"), try json(["de"], "Hers")]
            let edit = try XCTUnwrap(edits.randomElement(using: &random))
            let result = await service.saveEdited(edit, replacingLanguage: only, limit: limit)
            let end = try? Data(contentsOf: file)
            guard case .saved = result else {
                seen.insert("refused")
                XCTAssertEqual(end, current, place)
                continue
            }
            guard only != nil else {
                seen.insert("saved whole")
                XCTAssertEqual(end, edit, place)
                continue
            }
            seen.insert("saved one language")
            let (old, new) = (try XCTUnwrap(parts(of: current), place), try XCTUnwrap(parts(of: end), place))
            XCTAssertEqual(new.others, old.others, place)
            XCTAssertEqual(new.languages.filter { !isShown($0) }, old.languages.filter { !isShown($0) }, place)
            XCTAssertEqual(new.languages.filter(isShown), try XCTUnwrap(parts(of: edit), place).languages, place)
        }
        XCTAssertEqual(seen.count, 6, "\(seen)")
    }
}
