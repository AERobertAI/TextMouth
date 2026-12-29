import PDFKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

// `PhoneLaunchRequest` exists in debug builds only, and so do these tests of it.
#if DEBUG

/// `PhoneLaunchRequest`: what a UI test, or a run in the iOS simulator, asks
/// of the iPhone app through its environment. The words are read here, on the
/// Mac; the places that act on them are iOS's alone and debug builds'
/// alone, which is pinned by reading their source.
final class PhoneLaunchRequestTests: XCTestCase {

    // MARK: - The Sandbox

    /// Only the exact value "1" asks for a sandbox: an empty, mistyped, or
    /// missing value leaves the app's own library in use.
    func testOnlyOneAsksForASandbox() {
        XCTAssertTrue(PhoneLaunchRequest.runsInSandbox(["TEXTMOUTH_UI_TEST": "1"]))
        for value in ["", "0", "true", "yes", " 1"] {
            XCTAssertFalse(PhoneLaunchRequest.runsInSandbox(["TEXTMOUTH_UI_TEST": value]), value)
        }
        XCTAssertFalse(PhoneLaunchRequest.runsInSandbox([:]))
        XCTAssertFalse(PhoneLaunchRequest.runsInSandbox(["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]))
    }

    /// An ordinary launch and a sandbox without a file name must never
    /// interrupt the library with a test import question.
    func testOnlyASandboxWithAnArchiveNameAsksTheLargeArchiveQuestion() {
        let key = "TEXTMOUTH_UI_LARGE_ARCHIVE"
        XCTAssertNil(PhoneLaunchRequest.largeArchiveName([key: "Talks.rar"]))
        XCTAssertNil(PhoneLaunchRequest.largeArchiveName(["TEXTMOUTH_UI_TEST": "1"]))
        XCTAssertNil(PhoneLaunchRequest.largeArchiveName(["TEXTMOUTH_UI_TEST": "1", key: ""]))
        XCTAssertEqual(PhoneLaunchRequest.largeArchiveName(["TEXTMOUTH_UI_TEST": "1", key: "Talks.rar"]), "Talks.rar")
    }

    /// A book is shown being converted only to a launch that asked for a sandbox and named it (B146), and only by the
    /// iPhone's debug build.
    func testOnlyASandboxedLaunchShowsABookBeingConverted() throws {
        let key = "TEXTMOUTH_UI_CONVERSION"
        XCTAssertEqual(PhoneLaunchRequest.bookBeingConverted(["TEXTMOUTH_UI_TEST": "1", key: "Harbor Dramas"]), "Harbor Dramas")
        XCTAssertNil(PhoneLaunchRequest.bookBeingConverted([key: "Harbor Dramas"]), "no sandbox")
        XCTAssertNil(PhoneLaunchRequest.bookBeingConverted(["TEXTMOUTH_UI_TEST": "1", key: ""]))

        let model = try Self.source("Phone/PhoneAppModel.swift")
        let debug = try Self.text(from: "#if os(iOS) && DEBUG", upTo: "#endif", in: model)
        XCTAssertTrue(debug.contains("PhoneLaunchRequest.bookBeingConverted(ProcessInfo.processInfo.environment)"))
    }

    /// An invented save failure can appear only for a named book in a test sandbox.
    func testOnlyASandboxedLaunchCanReportAnUnsavedBook() {
        let key = "TEXTMOUTH_UI_UNSAVED_BOOK"
        XCTAssertEqual(PhoneLaunchRequest.unsavedBook(["TEXTMOUTH_UI_TEST": "1", key: "Invoices"]), "Invoices")
        XCTAssertNil(PhoneLaunchRequest.unsavedBook([key: "Invoices"]))
        XCTAssertNil(PhoneLaunchRequest.unsavedBook(["TEXTMOUTH_UI_TEST": "1", key: ""]))
    }

    /// Only the test sandbox accepts a replacement for the Files picker,
    /// and it must name an absolute path.
    func testOPMLFileNeedsTheSandboxAndAnAbsolutePath() {
        let key = "TEXTMOUTH_UI_OPML"
        let path = "/tmp/Feeds.opml"
        XCTAssertEqual(PhoneLaunchRequest.opmlFile(["TEXTMOUTH_UI_TEST": "1", key: path])?.path, path)
        XCTAssertNil(PhoneLaunchRequest.opmlFile([key: path]))
        XCTAssertNil(PhoneLaunchRequest.opmlFile(["TEXTMOUTH_UI_TEST": "1", key: "Feeds.opml"]))
        XCTAssertNil(PhoneLaunchRequest.opmlFile(["TEXTMOUTH_UI_TEST": "1", key: ""]))
    }

    /// Paste in a test without an address must never ask for the real clipboard.
    func testTheSandboxAlwaysGetsItsOwnClipboard() {
        let key = "TEXTMOUTH_UI_WEB_CLIPBOARD"
        let address = "books.example/issues"
        XCTAssertNil(PhoneLaunchRequest.webClipboard([key: address]))
        XCTAssertEqual(PhoneLaunchRequest.webClipboard(["TEXTMOUTH_UI_TEST": "1"]), "")
        XCTAssertEqual(PhoneLaunchRequest.webClipboard(["TEXTMOUTH_UI_TEST": "1", key: address]), address)
    }

    /// A missing speech model is scripted only for a launch that asked for a sandbox and set the variable to exactly
    /// "missing" (DR27): no launch of a person's ever meets the stand-in.
    func testOnlyASandboxedLaunchScriptsAMissingSpeechModel() {
        XCTAssertEqual(PhoneLaunchRequest.speechModelVariable, "TEXTMOUTH_UI_SPEECH_MODEL")
        XCTAssertTrue(PhoneLaunchRequest.scriptsAMissingSpeechModel(["TEXTMOUTH_UI_TEST": "1", "TEXTMOUTH_UI_SPEECH_MODEL": "missing"]))
        XCTAssertFalse(PhoneLaunchRequest.scriptsAMissingSpeechModel(["TEXTMOUTH_UI_SPEECH_MODEL": "missing"]), "no sandbox")
        for value in ["", "1", "installed", "Missing"] {
            XCTAssertFalse(PhoneLaunchRequest.scriptsAMissingSpeechModel(["TEXTMOUTH_UI_TEST": "1", "TEXTMOUTH_UI_SPEECH_MODEL": value]), value)
        }
        XCTAssertFalse(PhoneLaunchRequest.scriptsAMissingSpeechModel(["TEXTMOUTH_UI_TEST": "1"]))
    }

    /// The audit can substitute its three plain rows only on a sandboxed
    /// phone with a scripted speech model. The release sheet never asks.
    func testTheSizeSampleRequiresASandboxAndAStandInSpeechModel() throws {
        let key = "TEXTMOUTH_UI_SIZE_SAMPLE"
        let model = "TEXTMOUTH_UI_SPEECH_MODEL"
        let sandbox = "TEXTMOUTH_UI_TEST"
        XCTAssertNil(PhoneLaunchRequest.sampleDownloadTitle([model: "missing", key: "Download"]))
        XCTAssertNil(PhoneLaunchRequest.sampleDownloadTitle([sandbox: "1", key: "Download"]))
        XCTAssertNil(PhoneLaunchRequest.sampleDownloadTitle([sandbox: "1", model: "missing", key: ""]))
        XCTAssertNil(PhoneLaunchRequest.sampleDownloadTitle([sandbox: "1", model: "missing"]))
        XCTAssertEqual(PhoneLaunchRequest.sampleDownloadTitle([sandbox: "1", model: "missing", key: "Download"]), "Download")

        let sheet = try Self.source("Platform/iOS/Views/Transcription/PhoneTranscribeSheet.swift")
        let debug = try Self.text(from: "#if DEBUG", upTo: "#else", in: sheet)
        XCTAssertTrue(debug.contains("PhoneLaunchRequest.sampleDownloadTitle(ProcessInfo.processInfo.environment)"))
    }

    /// A hardware keyboard is taken to be connected only for a launch that asked for a sandbox and set the variable to
    /// exactly "1" (FR22), so no person hears a key named that they have none to press; and the app reads it only in its
    /// debug build.
    func testOnlyASandboxedLaunchTakesAKeyboardToBeConnected() throws {
        XCTAssertEqual(PhoneLaunchRequest.keyboardVariable, "TEXTMOUTH_UI_KEYBOARD")
        XCTAssertTrue(PhoneLaunchRequest.hasAKeyboard(["TEXTMOUTH_UI_TEST": "1", "TEXTMOUTH_UI_KEYBOARD": "1"]))
        XCTAssertFalse(PhoneLaunchRequest.hasAKeyboard(["TEXTMOUTH_UI_KEYBOARD": "1"]), "no sandbox")
        XCTAssertFalse(PhoneLaunchRequest.hasAKeyboard(["TEXTMOUTH_UI_TEST": "1"]))
        for value in ["", "0", "true"] {
            XCTAssertFalse(PhoneLaunchRequest.hasAKeyboard(["TEXTMOUTH_UI_TEST": "1", "TEXTMOUTH_UI_KEYBOARD": value]), value)
        }

        let keyboard = try Self.source("Platform/iOS/App/PhoneShortcutKeys.swift")
        let debug = try Self.text(from: "#if DEBUG", upTo: "#endif", in: keyboard)
        XCTAssertTrue(debug.contains("PhoneLaunchRequest.hasAKeyboard(ProcessInfo.processInfo.environment)"))
        XCTAssertEqual(keyboard.components(separatedBy: "PhoneLaunchRequest.hasAKeyboard(").count - 1, 1, "PhoneLaunchRequest is read outside #if DEBUG")
    }

    /// A search goes on until it is stopped only for a launch that asked for a sandbox and set the variable to exactly "1"
    /// (FR123), and only in the iPhone's debug build.
    func testOnlyASandboxedLaunchHoldsItsSearches() throws {
        let key = "TEXTMOUTH_UI_HELD_SEARCH"
        XCTAssertTrue(PhoneLaunchRequest.holdsSearches(["TEXTMOUTH_UI_TEST": "1", key: "1"]))
        XCTAssertFalse(PhoneLaunchRequest.holdsSearches([key: "1"]), "no sandbox")
        for value in ["", "0", "true"] {
            XCTAssertFalse(PhoneLaunchRequest.holdsSearches(["TEXTMOUTH_UI_TEST": "1", key: value]), value)
        }
        let search = try Self.source("Phone/PhoneLibrarySearch.swift")
        let debug = try Self.text(from: "#if os(iOS) && DEBUG", upTo: "#endif", in: search)
        XCTAssertTrue(debug.contains("PhoneLaunchRequest.holdsSearches(ProcessInfo.processInfo.environment)"))
    }

    /// The screen goes without animations only for a launch that asked for a sandbox and set the variable to exactly "1"
    /// (TL93), and only in the iPhone's debug build: a person's app always has them.
    func testOnlyASandboxedLaunchKeepsTheScreenStill() throws {
        let key = "TEXTMOUTH_UI_STILL"
        XCTAssertTrue(PhoneLaunchRequest.keepsTheScreenStill(["TEXTMOUTH_UI_TEST": "1", key: "1"]))
        XCTAssertFalse(PhoneLaunchRequest.keepsTheScreenStill([key: "1"]), "no sandbox")
        XCTAssertFalse(PhoneLaunchRequest.keepsTheScreenStill(["TEXTMOUTH_UI_TEST": "1"]))
        for value in ["", "0", "true"] {
            XCTAssertFalse(PhoneLaunchRequest.keepsTheScreenStill(["TEXTMOUTH_UI_TEST": "1", key: value]), value)
        }
        let scene = try Self.source("Platform/iOS/App/TextMouthSceneDelegate.swift")
        let active = try Self.text(from: "func sceneDidBecomeActive(_ scene: UIScene) {\n        #if DEBUG\n", upTo: "#endif", in: scene)
        XCTAssertTrue(active.contains("PhoneLaunchRequest.keepsTheScreenStill(ProcessInfo.processInfo.environment)"))
        XCTAssertEqual(scene.components(separatedBy: "setAnimationsEnabled(").count - 1, 1, "Animations are switched outside #if DEBUG")
    }

    /// Every section is reachable by its case name, independently of the current language. No other value
    /// can move Settings, and the view reads the request only in a debug build (TL93).
    func testOnlyASandboxedLaunchCanStartSettingsAtASection() throws {
        let key = "TEXTMOUTH_UI_SETTINGS_SECTION"
        for section in PhoneSettingsSection.allCases {
            let name = String(describing: section)
            XCTAssertEqual(PhoneLaunchRequest.settingsSection(["TEXTMOUTH_UI_TEST": "1", key: name]), section, name)
            XCTAssertNil(PhoneLaunchRequest.settingsSection([key: name]), "Outside the sandbox: \(name)")
        }
        XCTAssertEqual(PhoneLaunchRequest.settingsSection(["TEXTMOUTH_UI_TEST": "1", key: "interfaceLanguage"]), .interfaceLanguage)
        XCTAssertNil(PhoneLaunchRequest.settingsSection(["TEXTMOUTH_UI_TEST": "0", key: "storage"]))
        XCTAssertNil(PhoneLaunchRequest.settingsSection(["TEXTMOUTH_UI_TEST": "1"]))
        for name in ["", "Storage", "sync ", "unknown"] {
            XCTAssertNil(PhoneLaunchRequest.settingsSection(["TEXTMOUTH_UI_TEST": "1", key: name]), name)
        }
        let view = try Self.source("Platform/iOS/Views/Settings/PhoneSettingsView.swift")
        let debug = try Self.text(from: "#if DEBUG", upTo: "#endif", in: view)
        XCTAssertTrue(debug.contains("PhoneLaunchRequest.settingsSection(ProcessInfo.processInfo.environment)"))
        XCTAssertEqual(view.components(separatedBy: "PhoneLaunchRequest.settingsSection(").count - 1, 1)
    }

    /// Only a launch that asked for a sandbox takes another folder for its Inbox, whose files it removes, and only in the
    /// iPhone's debug build (B274).
    func testOnlyASandboxedLaunchHasAnInboxOfItsOwn() throws {
        let key = "TEXTMOUTH_UI_INBOX"
        XCTAssertEqual(PhoneLaunchRequest.inbox(["TEXTMOUTH_UI_TEST": "1", key: "/tmp/sent"])?.path, "/tmp/sent")
        XCTAssertNil(PhoneLaunchRequest.inbox([key: "/tmp/sent"]), "no sandbox")
        for value in ["", "sent"] {
            XCTAssertNil(PhoneLaunchRequest.inbox(["TEXTMOUTH_UI_TEST": "1", key: value]), value)
        }
        let copier = try Self.source("Platform/iOS/Services/PhoneImportCopier.swift")
        let folder = try Self.text(from: "private static var inboxFolder: URL? {", upTo: "#endif", in: copier)
        XCTAssertTrue(folder.contains("#if DEBUG\n        if let folder = PhoneLaunchRequest.inbox("))
    }

    /// The formatted text's page is made longer only for a launch that asked for a sandbox and gave a length (FR95), and
    /// only by the iPhone's debug build.
    func testOnlyASandboxedLaunchShowsALongerFormattedPage() throws {
        let key = "TEXTMOUTH_UI_FORMATTED_WINDOW"
        XCTAssertEqual(PhoneLaunchRequest.formattedWindow(["TEXTMOUTH_UI_TEST": "1", key: "20000000"]), 20_000_000)
        XCTAssertNil(PhoneLaunchRequest.formattedWindow([key: "20000000"]), "no sandbox")
        for value in ["", "0", "-5", "long"] {
            XCTAssertNil(PhoneLaunchRequest.formattedWindow(["TEXTMOUTH_UI_TEST": "1", key: value]), value)
        }
        let policy = try Self.source("Services/FormattedText/FormattedTextFollowPolicy.swift")
        let debug = try Self.text(from: "#if os(iOS)\n        #if DEBUG", upTo: "#endif", in: policy)
        XCTAssertTrue(debug.contains("PhoneLaunchRequest.formattedWindow(ProcessInfo.processInfo.environment)"))
    }

    /// A scan's pages are read as a text only for a launch that asked for a sandbox and gave one (FU98), and only by the
    /// iPhone's debug build. A page read again has less of it, which the second question asks about (B225).
    func testOnlyASandboxedLaunchReadsAScanAsAText() throws {
        let key = "TEXTMOUTH_UI_SCAN"
        XCTAssertEqual(PhoneLaunchRequest.scanText(["TEXTMOUTH_UI_TEST": "1", key: "The ferry is late."]), "The ferry is late.")
        XCTAssertNil(PhoneLaunchRequest.scanText([key: "The ferry is late."]), "no sandbox")
        XCTAssertNil(PhoneLaunchRequest.scanText(["TEXTMOUTH_UI_TEST": "1", key: ""]))
        for (file, start) in [("Phone/PhoneAppModel.swift", "#if os(iOS) && DEBUG"), ("Models/PageReaderVersions.swift", "#if os(iOS)\n        #if DEBUG")] {
            let debug = try Self.text(from: start, upTo: "#endif", in: Self.source(file))
            XCTAssertTrue(debug.contains("PhoneLaunchRequest.scanText(ProcessInfo.processInfo.environment)"), file)
        }

        let scan = try twoPageScan()
        let recognizer = PhoneUITestRecognizer(words: "The ferry is late.")
        let texts = try (1...2).map { _ in PageImageText.pageTexts(in: try PDFTextParser.extract(from: scan, recognizer: recognizer).markdown) }
        XCTAssertEqual(texts, [["The ferry is late.", "The ferry is late."], ["The", "The"]])
    }

    /// Two empty pages, drawn here since the iPhone's tests have no PDFFixtures.
    private func twoPageScan() throws -> URL {
        let scan = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        addTeardownBlock { try FileManager.default.removeItem(at: scan) }
        var page = CGRect(x: 0, y: 0, width: 300, height: 400)
        let drawing = try XCTUnwrap(CGContext(scan as CFURL, mediaBox: &page, nil))
        for _ in 1...2 {
            drawing.beginPDFPage(nil)
            drawing.endPDFPage()
        }
        drawing.closePDF()
        return scan
    }

    /// Only the last page fails. The first remains readable even after that.
    private struct LastPageFailure: PDFPageTextRecognizer {
        /// A real page number from the two-page PDF, without running Vision.
        func recognizeLines(in region: CGRect, of page: PDFPage) throws -> [PDFRecognizedLine] {
            guard page.document?.index(for: page) == 0 else { throw PDFTextRecognitionError.stopped("stopped") }
            return [PDFRecognizedLine(text: "Open at noon.", bounds: region)]
        }
    }

    /// A stop just on the last page must not schedule every launch for the
    /// same two pages. No extra text from the check belongs in the book.
    func testTheRetryTellsALastPageFailureFromLostRecognition() throws {
        let scan = try twoPageScan()
        let first = try PDFTextParser.extract(from: scan, recognizer: LastPageFailure())
        let retry = try PDFTextParser.extract(from: scan, recognizer: LastPageFailure(), keeping: first.markdown)
        let previous = PageReaderVersions.stamp(
            for: .pdf, pageRunFailed: true, previous: nil, stop: first.report.pdf?.recognitionStop, leavesPagesUnread: true
        )
        var book = Book(title: "Hours", format: .pdf, filePath: scan.path, md5Hash: "hours")
        book.pageReaderVersion = previous
        XCTAssertTrue(PageReaderVersions.isDueForPages(book))
        book.pageReaderVersion = PageReaderVersions.stamp(
            for: .pdf, pageRunFailed: true, previous: previous, stop: retry.report.pdf?.recognitionStop, leavesPagesUnread: true
        )
        XCTAssertEqual(retry.markdown, first.markdown)
        XCTAssertEqual(retry.report.pdf?.pagesWhereOCRCouldNotRun, [2])
        XCTAssertEqual(retry.report.pdf?.recognitionStop?.worksAgain, true)
        XCTAssertFalse(PageReaderVersions.isDueForPages(book))
        XCTAssertEqual(MissingBookFiles.pageNote(for: book), .pagesNeedRedo)
    }

    /// A text is left behind only for a launch that asked for a sandbox (B106), so none is ever offered to a person, and
    /// the drafts read it only in the iPhone's debug build.
    func testOnlyASandboxedLaunchFindsATextLeftBehind() throws {
        let left = PhoneLaunchRequest.textLeftBehind(["TEXTMOUTH_UI_TEST": "1", "TEXTMOUTH_UI_TEXT_DRAFT": "Coil the line."])
        XCTAssertEqual(left?.text, "Coil the line.")
        XCTAssertEqual(left?.title, "Left Behind")
        XCTAssertNil(PhoneLaunchRequest.textLeftBehind(["TEXTMOUTH_UI_TEXT_DRAFT": "Coil the line."]), "no sandbox")
        XCTAssertNil(PhoneLaunchRequest.textLeftBehind(["TEXTMOUTH_UI_TEST": "1", "TEXTMOUTH_UI_TEXT_DRAFT": ""]))
        XCTAssertNil(PhoneLaunchRequest.textLeftBehind(["TEXTMOUTH_UI_TEST": "1"]))

        let drafts = try Self.source("Phone/PhoneNewFromText.swift")
        let debug = try Self.text(from: "#if os(iOS) && DEBUG", upTo: "#endif", in: drafts)
        XCTAssertTrue(debug.contains("PhoneLaunchRequest.textLeftBehind(ProcessInfo.processInfo.environment)"))
        XCTAssertEqual(drafts.components(separatedBy: "PhoneLaunchRequest.").count - 1, 1, "PhoneLaunchRequest is read outside #if DEBUG")
    }

    // Mac only: TextMouthRuntime.detect on iOS reads the launch request, which is what this test says the Mac never does.
    #if os(macOS)
    /// The Mac's process never asks: its detection is the one it was, keyed on
    /// XCTest's own variable, whatever the environment holds.
    func testTheMacsRuntimeIgnoresTheRequest() {
        let runtime = TextMouthRuntime.detect(
            environment: ["TEXTMOUTH_UI_TEST": "1"],
            processIdentifier: 4242,
            temporaryDirectory: FileManager.default.temporaryDirectory
        )
        XCTAssertFalse(runtime.isHostedTest, "Only the iPhone app's debug build reads the request")
        XCTAssertFalse(runtime.hostsTestBundle)
    }
    #endif

    // MARK: - The File Sent

    /// An absolute path is sent as a file URL; anything else sends nothing.
    func testOnlyAnAbsolutePathIsSent() {
        XCTAssertEqual(
            PhoneLaunchRequest.filesToOpen(["TEXTMOUTH_OPEN_AT_LAUNCH": "/tmp/books/Persuasion.epub"]),
            [URL(fileURLWithPath: "/tmp/books/Persuasion.epub")]
        )
        XCTAssertEqual(PhoneLaunchRequest.filesToOpen(["TEXTMOUTH_OPEN_AT_LAUNCH": "books/Persuasion.epub"]), [])
        XCTAssertEqual(PhoneLaunchRequest.filesToOpen(["TEXTMOUTH_OPEN_AT_LAUNCH": ""]), [])
        XCTAssertEqual(PhoneLaunchRequest.filesToOpen([:]), [])
        XCTAssertEqual(PhoneLaunchRequest.filesToOpen(["TEXTMOUTH_OPEN_AT_LAUNCH": "/tmp/a.epub"]).first?.isFileURL, true)
    }

    // MARK: - The Export Folder

    /// An absolute path names the folder exports go to, as a folder; anything
    /// else names none.
    func testOnlyAnAbsolutePathNamesTheExportFolder() {
        let folder = PhoneLaunchRequest.exportFolder(["TEXTMOUTH_EXPORT_TO": "/tmp/exports/Harbour"])
        XCTAssertEqual(folder, URL(fileURLWithPath: "/tmp/exports/Harbour", isDirectory: true))
        XCTAssertEqual(folder?.hasDirectoryPath, true)
        XCTAssertNil(PhoneLaunchRequest.exportFolder(["TEXTMOUTH_EXPORT_TO": "exports/Harbour"]))
        XCTAssertNil(PhoneLaunchRequest.exportFolder(["TEXTMOUTH_EXPORT_TO": ""]))
        XCTAssertNil(PhoneLaunchRequest.exportFolder([:]))
    }

    /// The Export sheet reads the folder in a debug build only: its one use is
    /// inside `#if DEBUG`, so a release build holds no way to steer an export.
    func testTheExportFolderIsReadOnlyInDebugBuilds() throws {
        let sheet = try Self.source("Platform/iOS/Views/Export/PhoneExportSheet.swift")
        let debug = try Self.text(from: "#if DEBUG", upTo: "#endif", in: sheet)
        XCTAssertTrue(debug.contains("PhoneLaunchRequest.exportFolder(ProcessInfo.processInfo.environment)"))
        XCTAssertEqual(sheet.components(separatedBy: "PhoneLaunchRequest.").count - 1, 1, "PhoneLaunchRequest is read outside #if DEBUG")
    }

    // MARK: - The Feed's Episode File (FR53)

    /// An absolute path names the audio file the stand-in feed server serves; anything else names none, so the stand-in
    /// is off.
    func testOnlyAnAbsolutePathNamesTheFeedEpisodeFile() {
        XCTAssertEqual(
            PhoneLaunchRequest.feedEpisodeFile(["TEXTMOUTH_UI_FEED_EPISODE": "/tmp/episode.wav"]),
            URL(fileURLWithPath: "/tmp/episode.wav")
        )
        XCTAssertNil(PhoneLaunchRequest.feedEpisodeFile(["TEXTMOUTH_UI_FEED_EPISODE": "episode.wav"]))
        XCTAssertNil(PhoneLaunchRequest.feedEpisodeFile(["TEXTMOUTH_UI_FEED_EPISODE": ""]))
        XCTAssertNil(PhoneLaunchRequest.feedEpisodeFile([:]))
    }

    /// The app's feed sessions try the stand-in feed server only in the iPhone's debug build, inside `#if os(iOS)` and
    /// `#if DEBUG` (the Mac's boundary test reads the first, so the shared file may name the iPhone's type), and the
    /// server's own file is compiled into debug builds alone, so no release build holds the host it answers.
    func testTheStandInFeedServerIsTheIPhonesDebugBuildsAlone() throws {
        let network = try Self.source("Services/Feeds/FeedNetwork+App.swift")
        let guarded = try Self.text(from: "#if os(iOS)\n        #if DEBUG\n", upTo: "#endif", in: network)
        XCTAssertTrue(guarded.contains("PhoneUITestFeedStub.isOn()"))
        XCTAssertEqual(network.components(separatedBy: "PhoneUITestFeedStub").count - 1, 2, "The stand-in is named outside #if DEBUG")

        let stub = try Self.source("Platform/iOS/Services/PhoneUITestFeedStub.swift")
        XCTAssertEqual(stub.split(separator: "\n").filter { $0 == "#if DEBUG" }.count, 1, "Not exactly one #if DEBUG line")
        XCTAssertTrue(stub.hasSuffix("}\n\n#endif\n"), "The stand-in is not the last thing inside the #if DEBUG")
    }

    // MARK: - A Damaged Index (B98)

    /// Only a launch that asked for a sandbox and set the variable to exactly "1" starts with an index that can't be
    /// read: no launch of a person's ever comes near their library.
    func testOnlyASandboxedLaunchStartsWithADamagedIndex() throws {
        let index = try makeSandboxDirectory("Damaged index").appendingPathComponent("data/library.json")
        let asked = ["TEXTMOUTH_UI_TEST": "1", "TEXTMOUTH_UI_DAMAGED_INDEX": "1"]
        let others = [
            ["TEXTMOUTH_UI_DAMAGED_INDEX": "1"], ["TEXTMOUTH_UI_TEST": "1"],
            ["TEXTMOUTH_UI_TEST": "1", "TEXTMOUTH_UI_DAMAGED_INDEX": "yes"],
        ]
        for environment in others {
            PhoneLaunchRequest.damageIndex(at: index, environment)
            XCTAssertFalse(FileManager.default.fileExists(atPath: index.path), "\(environment)")
        }
        PhoneLaunchRequest.damageIndex(at: index, asked)
        XCTAssertThrowsError(try JSONSerialization.jsonObject(with: Data(contentsOf: index)))
    }

    // MARK: - Where It Is Read

    /// Each place that reads the request does so in a debug build of the
    /// iPhone app only: the runtime's sandbox inside `#if os(iOS)` and
    /// `#if DEBUG`, and the app's and the scene's delegates, iOS files, inside
    /// `#if DEBUG`. The runtime, in Base below the app (FR76), reads the
    /// sandbox request by its own debug-only members, which
    /// `PhoneLaunchRequest` names, and names nothing of the iPhone's. The
    /// Search in Book sheet reads nothing of it: a UI test types its search
    /// into the field, as a person does (it used to fill the field from a
    /// launch variable, `TEXTMOUTH_SEARCH_IN_BOOK`, which is gone).
    func testTheRequestIsReadOnlyInTheIPhonesDebugBuild() throws {
        let runtime = try Self.source("Base/TextMouthRuntime.swift")
        let detect = try Self.text(from: "static func detect(", upTo: "guard environment[testConfigurationVariable]", in: runtime)
        XCTAssertTrue(detect.contains("#if os(iOS)\n        #if DEBUG\n"), "The sandbox switch is not iOS's and debug's alone")
        XCTAssertTrue(detect.contains("if asksForUITestSandbox(environment) {"))
        XCTAssertEqual(runtime.components(separatedBy: "asksForUITestSandbox(").count - 1, 2, "The sandbox request is read elsewhere")
        XCTAssertFalse(runtime.contains("PhoneLaunchRequest."), "The runtime names the iPhone's launch request")
        let request = try Self.text(from: "    #if DEBUG\n", upTo: "    #endif\n", in: runtime)
        XCTAssertTrue(request.contains("static let uiTestSandboxVariable = \"TEXTMOUTH_UI_TEST\""), "The sandbox variable is not debug builds' alone")
        XCTAssertTrue(request.contains("static func asksForUITestSandbox("), "The sandbox request is not debug builds' alone")
        XCTAssertEqual(PhoneLaunchRequest.sandboxVariable, TextMouthRuntime.uiTestSandboxVariable)

        let scene = try Self.source("Platform/iOS/App/TextMouthSceneDelegate.swift")
        let opening = try Self.text(from: "#if DEBUG", upTo: "#endif", in: scene)
        XCTAssertTrue(opening.contains("PhoneLaunchRequest.filesToOpen(ProcessInfo.processInfo.environment)"))
        // The other use is the still screen's (`testOnlyASandboxedLaunchKeepsTheScreenStill`).
        XCTAssertEqual(scene.components(separatedBy: "PhoneLaunchRequest.").count - 1, 2, "PhoneLaunchRequest is read outside #if DEBUG")

        let delegate = try Self.source("Platform/iOS/App/TextMouthAppDelegate.swift")
        // Its window's own debug code comes first, for the simulator only (B168).
        let launching = try Self.text(from: "#if DEBUG\n", upTo: "#endif", in: delegate)
        XCTAssertTrue(launching.contains("PhoneLaunchRequest.damageIndex("))
        XCTAssertEqual(delegate.components(separatedBy: "PhoneLaunchRequest.").count - 1, 1, "PhoneLaunchRequest is read outside #if DEBUG")

        let sheet = try Self.source("Platform/iOS/Views/Reader/PhoneSearchSheet.swift")
        XCTAssertFalse(sheet.contains("PhoneLaunchRequest"), "The Search in Book sheet reads the launch request")
        XCTAssertFalse(sheet.contains("TEXTMOUTH_"), "The Search in Book sheet reads an environment variable")
    }

    /// The type itself is compiled into debug builds only: its file opens
    /// `#if DEBUG` before the enum and closes it after the enum's last brace,
    /// so a release build holds neither the type nor its variable names.
    func testTheTypeIsCompiledIntoDebugBuildsOnly() throws {
        let type = try Self.source("Phone/PhoneLaunchRequest.swift")
        let guardStart = try XCTUnwrap(type.range(of: "\n#if DEBUG\n"), "PhoneLaunchRequest.swift has no #if DEBUG line")
        let enumStart = try XCTUnwrap(type.range(of: "enum PhoneLaunchRequest {"), "The enum moved")
        XCTAssertLessThan(guardStart.lowerBound, enumStart.lowerBound, "#if DEBUG comes after the enum")
        // Counted as whole lines: the file's comment names the condition too.
        XCTAssertEqual(type.split(separator: "\n").filter { $0 == "#if DEBUG" }.count, 1, "Not exactly one #if DEBUG line in PhoneLaunchRequest.swift")
        XCTAssertTrue(type.hasSuffix("}\n\n#endif\n"), "The enum is not the last thing inside the #if DEBUG")
    }

    // MARK: - Reading the Source

    /// The text of the source file at `path` in the app's source folder.
    private static func source(_ path: String) throws -> String {
        try String(contentsOf: AppSourceFile.folder.appendingPathComponent(path), encoding: .utf8)
    }

    /// The part of `source` from `start` to the next `end`.
    private static func text(from start: String, upTo end: String, in source: String) throws -> String {
        let first = try XCTUnwrap(source.range(of: start), "\(start) moved")
        let last = try XCTUnwrap(source.range(of: end, range: first.upperBound..<source.endIndex), "No \(end)")
        return String(source[first.lowerBound..<last.lowerBound])
    }
}

#endif
