import XCTest

/// What every UI test of the iPhone app shares: a launch with a library of
/// its own, a public-domain book sent to it as another app would send one,
/// waits that each have a limit, what VoiceOver would be given read in order,
/// and Apple's accessibility audit with every finding listed.
///
/// **Sound.** A test may press Play and type, as a person does, but the
/// simulator plays through the Mac's speakers and the keyboard clicks, so such
/// a test runs only where nobody is listening: on a GitHub runner. The runner's
/// script (`Scripts/agents/run-ios-ui-tests.py`) alone sets
/// `TEXTMOUTH_UI_SOUND` to 1 for the test run, and `requireSound` skips a test,
/// saying why, when it isn't. On the development Mac every such test skips. The
/// helpers that make sound (`pressPlay`, `pressPause`, `startSleepTimer`,
/// `type`) ask first themselves, so a test that forgets still cannot make a
/// sound there. Apple's iOS audits only inspect: the audit that weighs an
/// element's actions exists on macOS alone (XCUIAccessibilityAuditTypes.h).
@MainActor
class TextMouthUITestCase: XCTestCase {
    /// The longest any wait lasts: a small book's import and opening take a
    /// few seconds, and a first launch in a fresh simulator takes longer.
    static let patience: TimeInterval = 60

    /// The book every test sends: Alice's Adventures in Wonderland, Project
    /// Gutenberg #11, which the Mac's tests read too.
    static let bookTitle = "Alice's Adventures in Wonderland"
    /// Its author, as its row reads it.
    static let bookAuthor = "Lewis Carroll"

    // MARK: - Sound

    /// The environment variable that lets a test make sound: it is 1 only in a
    /// run the GitHub runner's script made.
    static let soundVariable = "TEXTMOUTH_UI_SOUND"

    /// Whether this run may make sound (play the book, type).
    static var soundIsAllowed: Bool {
        ProcessInfo.processInfo.environment[soundVariable] == "1"
    }

    /// The words every skip for sound has in its reason. The runner's script looks for them, since it sets the
    /// variable: a test that says them there never got it, and the run is judged failed
    /// (`SOUND_SKIP_MARKER` in Scripts/agents/run-ios-ui-tests.py is this text, and a test pins that they agree).
    static let soundSkipMarker = "runs only on a GitHub runner"

    /// Skips the test, saying why, unless this run may make sound. `what` is
    /// what the test does that sounds ("Pressing Play").
    func requireSound(_ what: String) throws {
        try XCTSkipUnless(
            Self.soundIsAllowed,
            "\(what) makes sound, so it \(Self.soundSkipMarker), where \(Self.soundVariable) is 1 "
                + "(Scripts/agents/run-ios-ui-tests.py sets it); on this Mac it is skipped."
        )
    }

    // MARK: - Launching

    /// The largest text size iOS offers, Accessibility Extra Extra Extra Large.
    static let largestText = "UICTContentSizeCategoryAccessibilityXXXL"

    /// Whether the app moves in this class's launches as it does for a person: a sheet slides up, a menu grows and fades.
    ///
    /// XCUITest waits for every animation to end, before each touch and after it. That was a large part of these tests'
    /// time. When an early touch opens a menu the next touch can wait the whole minute XCUITest allows for the app
    /// to settle (TL93). Use `openBookActions` for the reader's menu. A class whose
    /// tests look only at screens that have settled (what they hold, in what order, the audit, what was saved) overrides
    /// this with false. Leave it true for anything about a change of the screen itself: one screen that opens as another
    /// closes, Escape, the keyboard's focus, VoiceOver.
    class var showsAnimations: Bool { true }

    /// For the `environment` of a launch that needs the animations in a class that goes without them.
    static let withAnimations = [stillVariable: "0"]
    /// For the `environment` of a launch whose test looks only at settled screens, in a class that has the animations.
    static let withoutAnimations = [stillVariable: "1"]
    /// The app's variable for a screen without animations (`PhoneLaunchRequest.stillVariable`).
    private static let stillVariable = "TEXTMOUTH_UI_STILL"

    /// Whether the shared tap helper has already sent a touch in this launch. Once it has, even an animated
    /// reader needs no tap on its title before Book Actions.
    private var hasTappedSinceLaunch = false

    /// Only the five tests that saw the minute wait after the title need a held press (TL93).
    /// This belongs to the test case, so a VoiceOver probe using the same setup keeps its own touches.
    var holdFirstBookMenu = false

    /// The `PhoneSettingsSection` case names these tests use. The interface bundle cannot import the app.
    enum SettingsSection: String {
        case text, sleepTimer, reading, braille, documents, feeds, storage, library, interfaceLanguage, sync
    }

    /// The debug app reads this only for a sandboxed launch (`PhoneLaunchRequest.settingsVariable`).
    private static let settingsVariable = "TEXTMOUTH_UI_SETTINGS_SECTION"

    /// Launches the app with an empty library of its own (TEXTMOUTH_UI_TEST),
    /// sending it the book when `sendingTheBook`, as another app would at a
    /// cold launch (TEXTMOUTH_OPEN_AT_LAUNCH). With no book playing, the app
    /// imports the book and opens it, and Play waits unpressed.
    /// With `textSize`, the launch uses that content size category (as in
    /// `Self.largestText`), as the Larger Text setting would.
    func launch(sendingTheBook: Bool, textSize: String? = nil) throws -> XCUIApplication {
        try launch(sendingBookAt: sendingTheBook ? Self.bookPath() : nil, textSize: textSize)
    }

    /// Launches as `launch(sendingTheBook:textSize:)` does, sending the book
    /// at `path`, a file of this test bundle, when it is not nil: another
    /// book than Alice, such as a braille one (BrailleUITests). `arguments`
    /// are added to the launch's, as `-AppleLanguages (es)` starts the app in
    /// Spanish (SpanishUITests). `environment` is added to the launch's
    /// environment, as `TEXTMOUTH_EXPORT_TO` names the folder the Export sheet
    /// exports to (ExportUITests). `settingsAt` starts Settings near a section. Always keep the search
    /// for the row too, since a lazy form may not have laid it out on entry.
    func launch(
        sendingBookAt path: String?,
        textSize: String? = nil,
        arguments: [String] = [],
        environment: [String: String] = [:],
        settingsAt section: SettingsSection? = nil
    ) throws -> XCUIApplication {
        continueAfterFailure = false
        // This launch ends the app that a test before it handed back.
        Self.handedBack = nil
        hasTappedSinceLaunch = false
        let app = XCUIApplication()
        app.launchEnvironment["TEXTMOUTH_UI_TEST"] = "1"
        app.launchEnvironment[Self.stillVariable] = Self.showsAnimations ? "0" : "1"
        app.launchEnvironment.merge(environment) { _, new in new }
        if let section {
            app.launchEnvironment[Self.settingsVariable] = section.rawValue
        }
        if let textSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize]
        }
        app.launchArguments += arguments
        if let path {
            app.launchEnvironment["TEXTMOUTH_OPEN_AT_LAUNCH"] = path
        }
        app.launch()
        return app
    }

    /// Writes `data` as a file named `name` to a folder of its own in the test's temporary folder, and returns its
    /// path: a book to send the app (`launch(sendingBookAt:)`). The folder is removed as the test ends.
    func writeFileToSend(named name: String, data: Data) throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try data.write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return file.path
    }

    /// Writes what `folder` holds as a ZIP named `name` to send the app, and returns its path. Foundation gives the
    /// accessor a temporary ZIP of the folder for .forUploading, whose bytes are kept before the accessor returns.
    func writeZipToSend(ofFolder folder: URL, named name: String) throws -> String {
        var archive: Result<Data, Error>?
        var problem: NSError?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: folder, options: .forUploading, error: &problem) { zip in
            archive = Result { try Data(contentsOf: zip) }
        }
        if let problem { throw problem }
        return try writeFileToSend(named: name, data: XCTUnwrap(archive).get())
    }

    /// Writes a silent 16-bit mono WAV file of `seconds` seconds, named `name`, to a folder of its own in the test's
    /// temporary folder, and returns its path: an audiobook to send the app, or a feed's episode, which makes no
    /// sound when it plays. The folder is removed as the test ends.
    func writeSilentWAV(named name: String, seconds: Int) throws -> String {
        let sampleRate = 8_000
        let bytesPerSecond = sampleRate * 2
        let dataSize = seconds * bytesPerSecond
        var header = Data()
        /// Appends `value` as `bytes` little-endian bytes.
        func append(_ value: Int, bytes: Int) {
            for index in 0..<bytes {
                header.append(UInt8((value >> (8 * index)) & 0xFF))
            }
        }
        header.append(contentsOf: Array("RIFF".utf8))
        append(36 + dataSize, bytes: 4)
        header.append(contentsOf: Array("WAVEfmt ".utf8))
        append(16, bytes: 4)
        append(1, bytes: 2)
        append(1, bytes: 2)
        append(sampleRate, bytes: 4)
        append(bytesPerSecond, bytes: 4)
        append(2, bytes: 2)
        append(16, bytes: 2)
        header.append(contentsOf: Array("data".utf8))
        append(dataSize, bytes: 4)
        return try writeFileToSend(named: name, data: header + Data(count: dataSize))
    }

    /// Writes an audiobook of silent tracks, "01.wav" and so on, one for each number of `seconds`, and returns its folder's
    /// path. That folder's parent holds nothing else, and is removed as the test ends.
    func writeBookOfSilentTracks(lasting seconds: [Int]) throws -> String {
        let tracks = try seconds.enumerated().map { index, length in
            URL(fileURLWithPath: try writeSilentWAV(named: "0\(index + 1).wav", seconds: length))
        }
        let book = tracks[0].deletingLastPathComponent().appendingPathComponent(Self.audiobookTitle, isDirectory: true)
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: false)
        for track in tracks {
            try FileManager.default.moveItem(at: track, to: book.appendingPathComponent(track.lastPathComponent))
        }
        return book.path
    }

    /// The book's path in this test bundle, where project.yml copies it.
    static func bookPath() throws -> String {
        let bundle = Bundle(for: TextMouthUITestCase.self)
        return try XCTUnwrap(bundle.url(forResource: "alice", withExtension: "epub"), "alice.epub is not in the bundle").path
    }

    /// Launches with the book (Alice, or the book at `path` when it is not
    /// nil) and waits for the reader it opens, with the book loaded: Play is
    /// there, and its value no longer says "Loading". `arguments` are added to
    /// the launch's (`launch(sendingBookAt:textSize:arguments:)`). An app
    /// started in another language names its Play button and that value in
    /// it, so a test that starts one passes the language's `playLabel` and
    /// `loadingValue` (Q17).
    func launchIntoTheReader(
        sendingBookAt path: String? = nil,
        textSize: String? = nil,
        arguments: [String] = [],
        environment: [String: String] = [:],
        settingsAt section: SettingsSection? = nil,
        playLabel: String = "Play",
        loadingValue: String = "Loading"
    ) throws -> XCUIApplication {
        let app = try launch(
            sendingBookAt: path ?? Self.bookPath(), textSize: textSize, arguments: arguments, environment: environment,
            settingsAt: section
        )
        waitForTheReader(in: app, playLabel: playLabel, loadingValue: loadingValue)
        return app
    }

    /// Waits for the reader with its book loaded: Play is there, and its value no longer says "Loading".
    func waitForTheReader(in app: XCUIApplication, playLabel: String = "Play", loadingValue: String = "Loading") {
        let play = app.buttons[playLabel]
        XCTAssertTrue(play.appears(within: Self.patience), "The reader never opened:\n\(app.debugDescription)")
        // Not the test case's own expectation, so nothing is left unwaited.
        let loaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == nil OR value != %@", loadingValue), object: play
        )
        XCTAssertEqual(XCTWaiter().wait(for: [loaded], timeout: Self.patience), .completed, "The book never finished loading")
    }

    // MARK: - One Launch for Tests That Only Read (TL93)

    /// What a plain launch shows first, and where a test that only read leaves the app for the next.
    enum FirstScreen {
        /// The reader with Alice open in the language this class tests.
        case reader
        /// The Library with no book, as `launch(sendingTheBook: false)` shows it.
        case emptyLibrary
    }

    /// A touch belongs to the launch too. An animated menu needs no preliminary tap if the previous
    /// test already touched the screen.
    private static var handedBack: (testClass: ObjectIdentifier, screen: FirstScreen, app: XCUIApplication, tapped: Bool)?

    /// The first reader for this class. A class that always reads it in another language also supplies
    /// its own `readersOwnButton(in:)` to recognize the reader after closing a sheet.
    func launchReaderToRead(settingsAt section: SettingsSection?) throws -> XCUIApplication {
        try launchIntoTheReader(settingsAt: section)
    }

    /// The app on `screen`, for a test that only reads: the one that the test before it handed back, or a new launch, which
    /// takes 11 to 16 seconds on GitHub's simulator.
    ///
    /// Only a test may use this that changes nothing the app keeps (no setting, no bookmark, no place in the book, no book)
    /// and that doesn't need a fresh launch to mean what it says. It ends by closing what it opened and calling
    /// `handBack(_:on:)`. It declines an app after a recorded test failure,
    /// and any fresh launch clears the previous handoff.
    func appToRead(on screen: FirstScreen, settingsAt section: SettingsSection? = nil) throws -> XCUIApplication {
        // Taken, not borrowed: this test has to hand it back itself.
        let waiting = Self.handedBack
        Self.handedBack = nil
        // The running app keeps its launch environment. A test that needs the top must never inherit
        // one that starts farther down, and the same section can serve several tests of its rows.
        guard let waiting, waiting.testClass == ObjectIdentifier(Self.self), waiting.screen == screen,
              waiting.app.launchEnvironment[Self.settingsVariable] == section?.rawValue else {
            switch screen {
            case .reader: return try launchReaderToRead(settingsAt: section)
            case .emptyLibrary: return try launch(sendingBookAt: nil, settingsAt: section)
            }
        }
        continueAfterFailure = false
        hasTappedSinceLaunch = waiting.tapped
        // An app that ended by itself is a fault to report, not a reason for a quiet new launch.
        XCTAssertEqual(waiting.app.state, .runningForeground, "The app ended after the test before this one had left it on its first screen")
        return waiting.app
    }

    /// The last line of a test that only read: checks that `app` shows `screen` again, free to touch, and keeps it for the
    /// next test of the class (`appToRead(on:)`).
    func handBack(_ app: XCUIApplication, on screen: FirstScreen) {
        let first = screen == .reader ? readersOwnButton(in: app) : app.buttons["Add to Library"]
        guard first.becomesHittable(within: Self.patience) else {
            return XCTFail("The app is not back on its first screen:\n\(app.debugDescription)")
        }
        // Never pass on the app if XCTest continued after recording a failure.
        guard testRun?.totalFailureCount == 0 else { return }
        Self.handedBack = (ObjectIdentifier(Self.self), screen, app, hasTappedSinceLaunch)
    }

    /// Closes the sheet titled `title` with `button`, one of its bar's, and waits until it is gone.
    func closeSheet(titled title: String, with button: String, in app: XCUIApplication) {
        let bar = app.navigationBars[title]
        bar.buttons[button].tap()
        XCTAssertTrue(bar.disappears(within: Self.patience), "\(button) left \(title) open:\n\(app.debugDescription)")
    }

    /// Close both the question and the editor. The text can disappear
    /// behind the alert and return as it closes if Discard does nothing.
    /// Require an accessible control on the screen underneath before judging absence.
    func discardChanges(
        answering question: XCUIElement, closing editor: XCUIElement, returningTo control: XCUIElement, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        question.buttons["Discard"].tap()
        XCTAssertTrue(question.disappears(within: Self.patience), "Discard left the question open", file: file, line: line)
        XCTAssertTrue(
            control.becomesHittable(within: Self.patience),
            "Discard did not return to the screen underneath:\n\(app.debugDescription)", file: file, line: line
        )
        XCTAssertTrue(
            editor.waitForNonExistence(timeout: Self.patience),
            "Discard left the editor open:\n\(app.debugDescription)", file: file, line: line
        )
    }

    /// Launches into the reader of a silent audiobook that must be converted before it plays, as one does that was added
    /// before TextMouth looked for such audio (B88). No import brings that about, so the book's file in the app's library
    /// is written over with the start of an Ogg file. Another book's conversion, a stand-in, is under way until it is
    /// cancelled, so this book's waits its turn for as long as the test likes: nothing is converted, and nothing is heard.
    func launchIntoABookThatMustBeConverted() throws -> XCUIApplication {
        let name = "\(Self.audiobookTitle).wav"
        let app = try launchIntoTheReader(
            sendingBookAt: writeSilentWAV(named: name, seconds: 6), environment: ["TEXTMOUTH_UI_CONVERSION": "Harbor Dramas"]
        )
        let imported = try Self.importedFiles(named: name)
        XCTAssertFalse(imported.isEmpty, "The book's file is not in the app's library")
        for file in imported {
            // A new file in its place, so that nothing the app has open grows short under it.
            try (Data("OggS".utf8) + Data(count: 4_096)).write(to: file, options: .atomic)
        }
        return app
    }

    /// The files named `name` in the packages the app imported them into. On a simulator the app's container lies beside
    /// this runner's, and a test's launch keeps its library in a folder of its own in there, "TextMouthTests-" and the
    /// process's number (`TextMouthRuntime`). Skips the test anywhere else.
    static func importedFiles(named name: String) throws -> [URL] {
        #if targetEnvironment(simulator)
        let files = FileManager.default
        /// What `folder` holds, or nothing when it can't be read.
        func contents(of folder: URL) -> [URL] {
            (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        }
        let launches = contents(of: URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent())
            .flatMap { contents(of: $0.appendingPathComponent("tmp")) }
            .filter { $0.lastPathComponent.hasPrefix("TextMouthTests-") }
        var imported: [URL] = []
        for launch in launches {
            for case let file as URL in files.enumerator(at: launch, includingPropertiesForKeys: nil) ?? FileManager.DirectoryEnumerator()
            where file.lastPathComponent == name && file.deletingLastPathComponent().pathExtension == "tmb" {
                imported.append(file)
            }
        }
        return imported
        #else
        throw XCTSkip("Only on a simulator can a test reach the app's files")
        #endif
    }

    // MARK: - Show Text As (FR78)

    /// The reader's Show text as button, which must be there. The choice it
    /// makes is kept between launches, so Plain text is put back when the
    /// test ends, whatever happens: no later test then opens a reader
    /// without its plain text.
    func showTextAsButton(in app: XCUIApplication) throws -> XCUIElement {
        let button = app.buttons["Show text as"]
        XCTAssertTrue(button.appears(within: Self.patience), "No Show text as on the reader:\n\(app.debugDescription)")
        addTeardownBlock { @MainActor in
            Self.repeatUntil(!(button.exists && (button.value as? String) != "Plain text"), atMost: 3) {
                button.tap()
                _ = Self.waitForChange(of: button)
            }
        }
        return button
    }

    /// Shows the reader's text as formatted text, one page at a time with
    /// `byPage` (Show text by, FR95), and waits for its words.
    func showFormattedText(byPage: Bool = false, in app: XCUIApplication) throws {
        try press(try showTextAsButton(in: app), expecting: "Formatted text", in: app)
        if byPage {
            let amount = app.buttons["Show text by"]
            XCTAssertTrue(amount.appears(within: Self.patience), "No Show text by for a book of pages:\n\(app.debugDescription)")
            XCTAssertEqual(amount.value as? String, "Chapter")
            try press(amount, expecting: "Page", in: app)
        }
        XCTAssertTrue(
            app.webViews.firstMatch.staticTexts.firstMatch.waitForExistence(timeout: Self.patience),
            "The formatted text holds no words:\n\(app.debugDescription)"
        )
    }

    /// Taps `button`, the reader's Show text as or Show text by, and waits for
    /// its value to become `value`.
    func press(_ button: XCUIElement, expecting value: String, in app: XCUIApplication) throws {
        button.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: button)
        XCTAssertEqual(
            XCTWaiter().wait(for: [changed], timeout: Self.patience), .completed,
            "\(button) never said \(value); it says \(String(describing: button.value)):\n\(app.debugDescription)"
        )
    }

    /// Waits up to five seconds for `button`'s value to change from what it
    /// is now; returns whether it did.
    @MainActor
    static func waitForChange(of button: XCUIElement) -> Bool {
        let before = button.value as? String ?? ""
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before), object: button)
        return XCTWaiter().wait(for: [changed], timeout: 5) == .completed
    }

    // MARK: - Searching Until Something Shows (Q64)

    /// The button whose label begins with `start`: a row says more than its title.
    func button(beginning start: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    /// Does `step` until `holds`, at most `turns` times, and returns whether `holds` held at the end. `holds` is asked
    /// before each step and once after the last, and never again once it has held. Use it for every search that swipes,
    /// scrolls or taps until an element shows, and never `for _ in 0..<n where !holds() { step() }`: that loop skips its
    /// body once `holds()` is true but still asks `holds()` on every turn left, and in an interface test each ask is a
    /// query of the app (0.2 to 1.5 seconds on GitHub's simulator). Gate B1b's Arabic language test spent about 100 of its
    /// seconds on such asks, past its 5 minutes (Q64). `holds` is an autoclosure, so the call reads like the loop's `where`.
    /// `static`, so a teardown block can use it without holding the test case.
    @discardableResult
    static func repeatUntil(_ holds: @autoclosure () -> Bool, atMost turns: Int, step: () throws -> Void) rethrows -> Bool {
        try repeatUntilOrStopped(holds(), atMost: turns) {
            try step()
            return true
        }
    }

    /// `repeatUntil`, for a step that can find it has nothing left to do: it returns false, before acting, to give up at
    /// once (the sheet it was swiping is gone), and the search then returns false without asking `holds` again.
    @discardableResult
    static func repeatUntilOrStopped(_ holds: @autoclosure () -> Bool, atMost turns: Int, step: () throws -> Bool) rethrows -> Bool {
        for _ in 0..<turns {
            if holds() { return true }
            // The step's turn is not spent when it says to stop: nothing it could do would change `holds`.
            if try !step() { return false }
        }
        return holds()
    }

    // MARK: - Playing and Typing

    /// Presses Play and waits for the control to read "Pause". Skips the test
    /// where sound isn't allowed.
    func pressPlay(in app: XCUIApplication) throws {
        try requireSound("Pressing Play")
        let play = app.buttons["Play"]
        XCTAssertTrue(play.appears(within: Self.patience), "No Play to press:\n\(app.debugDescription)")
        play.tap()
        XCTAssertTrue(
            app.buttons["Pause"].appears(within: Self.patience),
            "Play was pressed and the control never read Pause:\n\(app.debugDescription)"
        )
    }

    /// Presses Pause and waits for the control to read "Play". Skips the test
    /// where sound isn't allowed.
    func pressPause(in app: XCUIApplication) throws {
        try requireSound("Pressing Pause")
        let pause = app.buttons["Pause"]
        XCTAssertTrue(pause.appears(within: Self.patience), "No Pause to press:\n\(app.debugDescription)")
        pause.tap()
        XCTAssertTrue(
            app.buttons["Play"].appears(within: Self.patience),
            "Pause was pressed and the control never read Play:\n\(app.debugDescription)"
        )
    }

    /// Opens the Sleep Timer sheet, presses the button labeled `button` (a
    /// preset or a Stop At choice, each of which starts the book playing), and
    /// waits for the sheet to close, as the Mac's "Close sheet after setting
    /// timer" has it. Skips the test where sound isn't allowed.
    func startSleepTimer(_ button: String, in app: XCUIApplication) throws {
        try requireSound("Setting a sleep timer, which starts the book playing")
        _ = try openReaderSheet("Sleep Timer", titled: "Sleep Timer", waitingFor: "Close", in: app)
        let choice = app.buttons[button]
        XCTAssertTrue(choice.appears(within: Self.patience), "No \"\(button)\" in the sheet:\n\(app.debugDescription)")
        choice.tap()
        XCTAssertTrue(
            app.navigationBars["Sleep Timer"].waitForNonExistence(timeout: Self.patience),
            "The Sleep Timer sheet stayed open after \"\(button)\":\n\(app.debugDescription)"
        )
    }

    /// Types `text` into `field`, any element that takes the keyboard (a text
    /// field, a text area, or the editor's text view), `name` being what a failure calls
    /// it, as a person does: the field is tapped to hold the keyboard if it
    /// does not hold it yet, then the keys are pressed. A second call finds
    /// the keyboard up and does not tap again, which could move the insertion
    /// point (at large text sizes the tap lands inside the text). Skips the
    /// test where sound isn't allowed (the keyboard clicks).
    func type(_ text: String, into field: XCUIElement, named name: String, in app: XCUIApplication) throws {
        try requireSound("Typing")
        XCTAssertTrue(field.appears(within: Self.patience), "No \(name):\n\(app.debugDescription)")
        if !app.keyboards.firstMatch.exists {
            field.tap()
        }
        dismissKeyboardIntroduction(in: app)
        field.typeText(text)
    }

    /// Types `text` into the text field labeled `label`
    /// (`type(_:into:named:in:)`). With `isTextArea`, the field is a text
    /// area of several lines (New Book from Text's), which XCUITest lists
    /// among the text views.
    func type(_ text: String, intoFieldLabeled label: String, isTextArea: Bool = false, in app: XCUIApplication) throws {
        let field = isTextArea ? app.textViews[label] : app.textFields[label]
        try type(text, into: field, named: "field labeled \"\(label)\"", in: app)
    }

    /// Types `text` in the place of everything the text view `field` holds, `name` being what a failure calls it
    /// (`emptyText(of:named:until:in:)`). `type(_:into:named:in:)` is no use here: it taps the field again when a hardware key
    /// has put the keyboard on the screen away. Skips the test where sound isn't allowed.
    func replaceText(of field: XCUIElement, named name: String, with text: String, in app: XCUIApplication) throws {
        try requireSound("Typing")
        try emptyText(of: field, named: name, until: (field.value as? String ?? "").isEmpty, in: app)
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text, "The \(name) does not hold what was typed, and that alone")
    }

    /// Empties the text view or text field `field`, `name` being what a failure calls it: a tap gives it the keyboard, and
    /// Command-A and Delete are pressed until `isEmpty` holds. The caller says how it shows, since an empty text field's
    /// value is its placeholder. Skips the test where sound isn't allowed.
    ///
    /// iOS puts its own keyboard away at a hardware key, and can lose that key as it does: in run 50968448763 the keyboard
    /// went, no frame of the recording shows a selection, and the typing landed in front of the old text, a minute after the
    /// same keys had worked. The app has no part in it: its shortcuts take no key while a text is edited
    /// (`PhoneShortcutHost.acceptsKeys`). So a Command-A that emptied nothing is pressed again, and the log tells of it.
    func emptyText(of field: XCUIElement, named name: String, until isEmpty: @autoclosure () -> Bool, in app: XCUIApplication) throws {
        try requireSound("Typing")
        XCTAssertTrue(field.appears(within: Self.patience), "No \(name):\n\(app.debugDescription)")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.appears(within: Self.patience), "The tap raised no keyboard")
        dismissKeyboardIntroduction(in: app)
        var presses = 0
        let isEmptied = Self.repeatUntil(isEmpty(), atMost: 5) {
            app.typeKey("a", modifierFlags: .command)
            field.typeText(XCUIKeyboardKey.delete.rawValue)
            presses += 1
        }
        print("Command-A and Delete in the \(name), pressed \(presses) time(s): \(isEmptied ? "empty" : "not empty")")
        XCTAssertTrue(isEmptied, "Command-A and Delete, pressed \(presses) times, left text in the \(name):\n\(app.debugDescription)")
    }

    /// Presses a launch's first Command key: Command-Y, which neither the app nor the system uses. A test that will press
    /// a key the system has too, as it has Command-B (Bold), calls this right after its launch and opens its screens then.
    ///
    /// UIKit may tell the system an app's key commands only when Command first goes down. Until then a key that is also a
    /// command of the system's own goes there, and the app never hears of it: in merged-iphone-1 (December 25, 2026) the
    /// simulator's log shows two tests' Command-B go to SpringBoard. It mostly takes 5 to 20 ms, but one launch of night2's
    /// w16b-iphone-1 took 828 ms, and Command-B, pressed 479 ms after Command-Y, was lost again. Launches before the
    /// simulator's first Command key had told theirs at once, so whether such a test passed hung on the tests before it.
    func pressFirstCommandKey(in app: XCUIApplication) {
        app.typeKey("y", modifierFlags: .command)
    }

    /// Presses `key` with Command, where it may be the launch's first Command key. Only for a key that the system doesn't
    /// have: one that it has needs `pressFirstCommandKey(in:)` some seconds earlier.
    func typeCommandKey(_ key: String, in app: XCUIApplication) {
        pressFirstCommandKey(in: app)
        app.typeKey(key, modifierFlags: .command)
    }

    /// Makes an empty folder named `name` through the New Folder sheet, and
    /// returns its row once the sheet has closed. It types the name, so the
    /// caller first asks whether sound is allowed (`requireSound`).
    func makeFolder(named name: String, in app: XCUIApplication) throws -> XCUIElement {
        let row = app.buttons["\(name), 0 books"]
        tap(app.buttons["Create new folder"], until: app.textFields["Folder name"], in: app, what: "New Folder")
        try type(name, intoFieldLabeled: "Folder name", in: app)
        tap(app.buttons["Create"], until: row, in: app, what: "Create")
        XCTAssertTrue(app.navigationBars["New Folder"].waitForNonExistence(timeout: Self.patience), "New Folder never closed")
        return row
    }

    /// How long a switch is held when it is pressed: a quarter of a second, about a finger's tap, where XCUITest's own
    /// tap lasts 66 ms.
    ///
    /// iOS 26's switch ends a touch without toggling, and without sending any event, when the touch's end comes before
    /// UIKit has finished taking its start. In GitHub's simulator UIKit took 72 and 79 ms over the start of the Export
    /// sheet's switch in two of nineteen traced taps, past the tap's end, and those two switches stayed off; every tap
    /// whose start took 61 ms or less turned its switch on (Q19, trains 1126-2145 and 1126-2222). The sheet had one model
    /// throughout and drew nothing around the taps, so the tap was lost in the switch, not reset by the app. A held press
    /// ends long after its start has been taken: held this long, all 27 presses of the same probes turned their switch
    /// on, nine of them with a start UIKit took 69 to 95 ms over (train 1126-2301).
    static let switchPress: TimeInterval = 0.25

    /// Presses `control`, a switch's row, held for `switchPress` on the switch itself, which is an element inside the row.
    /// The row's middle is its words, and where a caption stands under them the switch is above the middle (New Recording's
    /// level announcements, train 1220-0559). A row without such an element is pressed at 0.88 of its width. Waits until
    /// it reads on when `isOn`, or off otherwise, and fails with the screen's tree when it never does.
    func press(
        switch control: XCUIElement,
        expecting isOn: Bool,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let inner = control.switches.firstMatch
        let (pressed, across) = inner.exists ? (inner, 0.5) : (control, 0.88)
        pressed.coordinate(withNormalizedOffset: CGVector(dx: across, dy: 0.5)).press(forDuration: Self.switchPress)
        let read = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", isOn ? "1" : "0"), object: control)
        XCTAssertEqual(
            XCTWaiter().wait(for: [read], timeout: Self.patience), .completed,
            "\(control.label) did not turn \(isOn ? "on" : "off") when held:\n\(app.debugDescription)", file: file, line: line
        )
    }

    /// Presses Continue on the keyboard's one-time page about sliding a finger
    /// across the letters, if it covers the keyboard: a fresh simulator shows
    /// it, and it would otherwise keep every key from the field. The runner's
    /// script writes no preference to turn it off, so this is what dismisses it.
    /// It is looked for once, with `exists`: a wait for a page that is not
    /// there always ran out its 2 seconds (2.8 with the debug capture, about 25
    /// seconds a run), and a late page is not waited for.
    func dismissKeyboardIntroduction(in app: XCUIApplication) {
        let page = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Speed up your typing")).firstMatch
        if page.exists {
            app.buttons["Continue"].tap()
        }
    }

    /// The text of the "Book content" element, or empty when it holds none. Play says from the book itself that it has loaded, and
    /// the screen draws the text a moment later: until then this waits while the element says "Loading" and the title.
    func bookContent(in app: XCUIApplication) throws -> String {
        /// What the element says now.
        func read() throws -> String {
            try elementsInOrder(of: app).first { $0.label == "Book content" }?.value ?? ""
        }
        var text = try read()
        try Self.repeatUntil(!text.hasPrefix("Loading "), atMost: 40) {
            Thread.sleep(forTimeInterval: 0.5)
            text = try read()
        }
        return text
    }

    /// The frames of every labeled element of `app`, read from one snapshot, as one list of lines to compare.
    private func frames(of app: XCUIApplication) throws -> [String] {
        try elementsInOrder(of: app).map { "\($0.label)@\($0.frame)" }
    }

    /// Closes the menu that a long press opened, with a tap beside it, which presses nothing under it. The keyboard's Escape
    /// leaves such a menu open on iOS 27.2's simulator.
    func tapBesideMenu(in app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.9)).tap()
    }

    /// Waits until the screen has stopped moving: the frames of every labeled element are the same on two reads half a
    /// second apart. A list lays its rows out lazily and a swipe's momentum carries it on after the swipe returns, so an
    /// audit made at once can read rows still being laid out or scrolled (the clipped-text finding of train 1123-0905, on a
    /// label whose frame was the same, whole, in every other run). Waits by that condition and for at most `Self.patience`,
    /// then fails with the screen's tree. Returns the frames last read, the still screen's when it stopped.
    @discardableResult
    func waitUntilStill(_ app: XCUIApplication) throws -> [String] {
        let deadline = Date().addingTimeInterval(Self.patience)
        var previous = try frames(of: app)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            let current = try frames(of: app)
            if current == previous { return current }
            previous = current
        }
        XCTFail("The screen never stopped moving:\n\(app.debugDescription)")
        return previous
    }

    /// Scrolls the list to its end and back to its start, checking for stillness at each end before the audit.
    /// The swipes let the list lay out rows as they come into view (`swipeThroughTheList`). The way back is a tap on
    /// the clock, which brings a list to its top in about 3 seconds where twenty swipes took 55 (TL93). The swipes after it
    /// find the list there, one of them moving nothing, or go on to the top themselves.
    func scrollThroughTheList(of app: XCUIApplication) throws {
        try swipeThroughTheList(of: app, towardTheEnd: true)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.025)).tap()
        try waitUntilStill(app)
        try swipeThroughTheList(of: app, towardTheEnd: false)
    }

    /// Swipes the list on screen toward its end (or its start) until `isDone` says so or a swipe moves nothing, which is the
    /// list's end, and at most twenty swipes. Returns how many it made. After a swipe that might end the search,
    /// check the frames again once the screen is still (`waitUntilStill`). Between other swipes one look usually
    /// suffices. Of 307 swipes in one run, 305 left a screen that the first look already found still (TL93).
    ///
    /// A row the list makes lazily waits at a depth that grows with every row above it and with the text size, and
    /// a swipe's momentum carries the list a little farther or shorter from run to run, so no fixed count of swipes
    /// reaches a row for good: ten stopped one row short of the sleep timer switch at the largest text once the Default
    /// audio speed and pitch rows sat above it (Q62, train 1211-2340), and reached it in the train before.
    @discardableResult
    func swipeThroughTheList(of app: XCUIApplication, towardTheEnd: Bool, until isDone: () -> Bool = { false }) throws -> Int {
        if isDone() { return 0 }
        let limit = 20
        var last = try frames(of: app)
        for swipes in 1...limit {
            if towardTheEnd { app.swipeUp() } else { app.swipeDown() }
            var now = try frames(of: app)
            if swipes == limit || now == last || isDone() {
                now = try waitUntilStill(app)
                if now == last || isDone() { return swipes }
            }
            last = now
        }
        return limit
    }

    /// Moves the list on screen on by a quarter of the screen, toward its end or back, with no momentum: the press before the
    /// drag keeps it from flinging the list on. The finger goes along the margin beside the rows. A row under it could keep the
    /// drag for itself, as a slider does, and the list would stand still as if it had ended (Book Settings, once its Pause between
    /// headings came to lie at that height).
    func dragTheList(in app: XCUIApplication, towardTheEnd: Bool = true, from lower: CGFloat = 0.70, to higher: CGFloat = 0.45) {
        let (start, end) = towardTheEnd ? (lower, higher) : (higher, lower)
        func margin(at height: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: height)) }
        margin(at: start).press(forDuration: 0.1, thenDragTo: margin(at: end))
    }

    /// Swipes the list on screen to `row`, toward its end or its start, and on until the whole row stands below the screen's bar, for
    /// a press or a look at it. Fails, with the tree, when the list has no such row (`scrollToTheRun`).
    func swipe(to row: XCUIElement, towardTheEnd: Bool, in app: XCUIApplication) throws {
        try swipeThroughTheList(of: app, towardTheEnd: towardTheEnd) { row.exists && row.isHittable }
        try scrollToTheRun(from: row, through: row, in: app)
    }

    /// Scrolls the list on screen until the run of rows from `first` through `last` shows whole below its bar, so that one snapshot
    /// (`elementsInOrder`) holds every row between them. A list makes its rows lazily: one swipe stopped as soon as `first`
    /// could be touched could leave the rows under it unmade, because where a swipe's momentum ends moves with anything
    /// above that changes height (train 1128-2138, where Join Sync Folder… and the braille guess switch were missing).
    /// So the screen swipes up until `first` can be touched, then moves on a quarter of the screen at a time, by drags
    /// that carry no momentum, until all of `last` is on the screen too. It waits for a still screen after the swipes
    /// and after each drag and fails with the tree if the run never shows whole. The limit is twenty swipes and ten drags.
    /// The failure names both queries, since reading a missing element's label fails on its own.
    ///
    /// For one row to tap, give it as both. A swipe can leave a row's middle under the bar, where XCUITest still calls the row
    /// hittable and a tap does nothing (run 50984201056: Feed Settings' folder row, tapped three times).
    func scrollToTheRun(from first: XCUIElement, through last: XCUIElement, in app: XCUIApplication) throws {
        /// Where the room for the rows begins: at the bottom of the front screen's bar, the last one in the tree, or at the top
        /// of the window when no screen has one.
        func top() -> CGFloat {
            app.navigationBars.allElementsBoundByIndex.last?.frame.maxY ?? app.windows.firstMatch.frame.minY
        }
        /// Whether `element` is on the screen and can be touched.
        func showing(_ element: XCUIElement) -> Bool { element.exists && element.isHittable }
        /// Whether `element` can be touched and its whole height is inside that room. A row whose top edge alone shows
        /// can be touched, since XCUITest touches the middle of the part that shows, but a press at the row's own middle,
        /// as `press(switch:expecting:in:)` makes, then lands below the screen (train 1221-0246: 12 of the restart
        /// gesture row's 52 points showed, and its switch stayed off). Only the height counts: the list scrolls up and
        /// down, and a section's header is wider than the window.
        func showingWhole(_ element: XCUIElement) -> Bool {
            guard showing(element) else { return false }
            let frame = element.frame
            return frame.minY >= top() && frame.maxY <= app.windows.firstMatch.frame.maxY
        }
        try swipeThroughTheList(of: app, towardTheEnd: true) { showing(first) }
        let showsLast = try Self.repeatUntil(showingWhole(last), atMost: 10) {
            // On to the rows below, or back when `last` stands partly above that room, where a swipe's momentum can leave it.
            dragTheList(in: app, towardTheEnd: !(last.exists && last.frame.minY < top()))
            try waitUntilStill(app)
        }
        XCTAssertTrue(
            showsLast && showing(first),
            "The rows from \(first) through \(last) never showed together:\n\(app.debugDescription)"
        )
    }

    /// The part of the window above the keyboard, once it is up, without its one-time page, and the screen is still. The bar
    /// of suggestions counts as the keyboard's where XCUITest lists it.
    func roomAboveTheKeyboard(in app: XCUIApplication) throws -> CGRect {
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.appears(within: Self.patience), "No keyboard came up:\n\(app.debugDescription)")
        dismissKeyboardIntroduction(in: app)
        try waitUntilStill(app)
        var room = app.windows.firstMatch.frame
        for part in [keyboard, app.otherElements["SystemInputAssistantView"]] where part.exists {
            room.size.height = min(room.height, part.frame.minY - room.minY)
        }
        return room
    }

    /// Fails unless all of `field` shows above the keyboard it brought up, where a person who looks at what they type finds it.
    func assertShowsAboveTheKeyboard(_ field: XCUIElement, in app: XCUIApplication) throws {
        let room = try roomAboveTheKeyboard(in: app)
        XCTAssertTrue(
            field.exists && field.isHittable && room.contains(field.frame),
            "\(field) is not in view above the keyboard, in \(room):\n\(app.debugDescription)"
        )
    }

    /// Scrolls down until each of `controls`, in turn, can be pressed above the keyboard, and fails if one never can. It drags
    /// by a quarter of the screen, with no momentum, so that none is passed by unseen.
    func assertReachedAboveTheKeyboard(_ controls: [XCUIElement], in app: XCUIApplication) throws {
        let room = try roomAboveTheKeyboard(in: app)
        for control in controls {
            /// Whether the control's middle, where a touch lands, is in the room.
            func isReached() -> Bool {
                control.exists && control.isHittable && room.contains(CGPoint(x: control.frame.midX, y: control.frame.midY))
            }
            let wasReached = try Self.repeatUntil(isReached(), atMost: 12) {
                dragTheList(in: app, from: 0.45, to: 0.2)
                try waitUntilStill(app)
            }
            XCTAssertTrue(wasReached, "\(control) can't be reached above the keyboard, in \(room):\n\(app.debugDescription)")
        }
    }

    /// Taps `element` until `expected` shows, at most three times, five
    /// seconds apart: at the largest text size the first tap after a launch
    /// was seen to do nothing (a Back, an Add to Library; November 9, 2026), so
    /// one tap is not trusted there. `what` names the tap in the failure,
    /// which carries the screen's tree.
    func tap(_ element: XCUIElement, until expected: XCUIElement, in app: XCUIApplication, what: String) {
        touch(element, until: expected, in: app, what: what, hold: false)
    }

    /// Retry a held menu press under the same conditions as a tap.
    private func touch(_ element: XCUIElement, until expected: XCUIElement, in app: XCUIApplication, what: String, hold: Bool) {
        for _ in 0..<3 {
            // A touch whose screen took longer than the wait to come has worked.
            if expected.exists { return }
            guard element.appears(within: Self.patience) else {
                XCTFail("No \(what) to press:\n\(app.debugDescription)")
                return
            }
            hasTappedSinceLaunch = true
            if hold { element.press(forDuration: 1.5) } else { element.tap() }
            if expected.appears(within: 5) { return }
        }
        XCTFail("Pressing \(what) three times did not bring up what it should:\n\(app.debugDescription)")
    }

    /// Checks that the list showing starts on `current`, the choice in force, or marks none when that is nil (FR109).
    /// TextMouth marks the choice it sends VoiceOver to, by the app's `voiceOverFocusID`. Without VoiceOver only the mark
    /// shows; that VoiceOver follows it is `PhoneChoicesVoiceOverUITests`'s. `row` names the list in the failure.
    func assertListStarts(
        on current: String?, of row: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        let start = app.buttons["vo-focus-target"]
        XCTAssertEqual(start.exists ? start.label : nil, current, "The start of \(row)'s list", file: file, line: line)
    }

    // MARK: - What VoiceOver Is Given, in Order

    /// One element of the screen as XCUITest reads it.
    struct Element {
        let type: XCUIElement.ElementType
        let label: String
        let value: String?
        let frame: CGRect
        /// The accessibility identifier, which iOS sometimes gives a control
        /// that its label does not name (a toolbar button, for one).
        let identifier: String
    }

    /// Every element of `app` with a label, in the order of the accessibility
    /// tree, depth first: the order VoiceOver moves through with a flick,
    /// unless a container orders its own. Read from one snapshot, so the
    /// screen can't change halfway through. Walked with a stack of its own.
    func elementsInOrder(of app: XCUIApplication) throws -> [Element] {
        var found: [Element] = []
        var stack: [any XCUIElementSnapshot] = [try app.snapshot()]
        while let snapshot = stack.popLast() {
            if !snapshot.label.isEmpty {
                let value = snapshot.value.map { "\($0)" }
                found.append(Element(
                    type: snapshot.elementType, label: snapshot.label, value: value,
                    frame: snapshot.frame, identifier: snapshot.identifier
                ))
            }
            // Pushed last child first, so the first child is read next.
            stack.append(contentsOf: snapshot.children.reversed())
        }
        return found
    }

    /// Every element of a screen longer than the display: the screen as it
    /// stands, then scrolled a page at a time (a swipe up, which is silent)
    /// until a page adds nothing new, at most `limit` times. Each new element
    /// joins at the end, so the whole is in the order the screen was met.
    func elementsScrolling(in app: XCUIApplication, limit: Int = 15) throws -> [Element] {
        var all = try elementsInOrder(of: app)
        // What has been met, by kind and label (a scrolled screen shows the
        // same row twice at the edges).
        var met = Set(all.map { "\($0.type.rawValue)|\($0.label)" })
        for _ in 0..<limit {
            app.swipeUp()
            let fresh = try elementsInOrder(of: app).filter { met.insert("\($0.type.rawValue)|\($0.label)").inserted }
            if fresh.isEmpty { break }
            all.append(contentsOf: fresh)
        }
        return all
    }

    /// The elements as one line: each one's label, with its identifier where
    /// that is not the label (a button iOS names by an identifier alone shows
    /// here), and "(button)" after a button.
    static func describe(_ elements: [Element]) -> String {
        elements.map { element in
            var text = element.label
            if !element.identifier.isEmpty, element.identifier != element.label { text += " [id \(element.identifier)]" }
            return element.type == .button ? "\(text) (button)" : text
        }.joined(separator: " | ")
    }

    /// The buttons of every navigation bar showing, by label and identifier:
    /// what to print when a button the test expects is missing.
    func barButtons(of app: XCUIApplication) -> String {
        app.navigationBars.buttons.allElementsBoundByIndex.map {
            "label \"\($0.label)\" id \"\($0.identifier)\""
        }.joined(separator: "; ")
    }

    /// Fails unless each of `expected` is the label of an element of
    /// `elements` (one ending in "…" only begins it), each after the last.
    func assertOrder(_ expected: [String], in elements: [Element], file: StaticString = #filePath, line: UInt = #line) {
        var from = elements.startIndex
        for label in expected {
            let matches: (Element) -> Bool = label.hasSuffix("…")
                ? { $0.label.hasPrefix(String(label.dropLast())) }
                : { $0.label == label }
            guard let index = elements[from...].firstIndex(where: matches) else {
                let order = Self.describe(elements)
                XCTFail("\"\(label)\" is not after \"\(expected.first ?? "")\"… in the order: \(order)", file: file, line: line)
                return
            }
            from = elements.index(after: index)
        }
    }

    /// Fails unless `label` is the label of the last element of `elements`: the element VoiceOver's four-finger tap near
    /// the bottom of the screen lands on, as the spec puts the Library's Add to Library. Nothing may come after it, such as
    /// the overflow button ("More") iOS 27 adds to a bar whose buttons do not fit, where it had moved Add to Library (B41).
    func assertLast(_ label: String, in elements: [Element], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(
            elements.last?.label, label,
            "\"\(label)\" is not the screen's last element. Its last five: \(Self.describe(Array(elements.suffix(5))))",
            file: file, line: line
        )
    }

    // MARK: - The Reader's Sheets

    /// A button that only the reader's screen has, which tells that screen from the Library. Play can't: the Library's
    /// Continue row has one as soon as a book is open. VoiceOver passes over that one, but XCUITest lists it, behind a
    /// sheet too.
    func readersOwnButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons["Where Am I?"]
    }

    /// Opens the reader's menu, whose name a translated test supplies. With animations, give the first tap
    /// to the title, below the status bar where a tap would scroll. Book Actions opens on touch-down,
    /// so a test that needs the transition can hold through the opening animation, as for a row's menu.
    /// Leave VoiceOver's own touches alone, including setup before it starts.
    func openBookActions(_ menu: String = "Book Actions", until item: XCUIElement, in app: XCUIApplication) {
        let tapTitle = !hasTappedSinceLaunch && app.launchEnvironment[Self.stillVariable] == "0"
            && ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] != "1"
        if tapTitle {
            app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        touch(app.buttons[menu], until: item, in: app, what: "the \(menu) menu", hold: tapTitle && holdFirstBookMenu)
    }

    /// Opens the reader's sheet from its control, waits for the sheet's
    /// navigation bar and for the button `element`, and returns the sheet's
    /// elements in order. A control that isn't on the reader is looked for
    /// under the Book Actions menu, `menu` (FR51), which is opened first.
    func openReaderSheet(
        _ control: String,
        titled title: String,
        waitingFor element: String,
        under menu: String = "Book Actions",
        in app: XCUIApplication
    ) throws -> [Element] {
        if !app.buttons[control].exists, app.buttons[menu].exists {
            openBookActions(menu, until: app.buttons[control], in: app)
        }
        // The tap is repeated if the sheet does not come: a first tap was seen
        // to do nothing (Bookmarks, pass 5, November 9, 2026).
        tap(app.buttons[control], until: app.navigationBars[title], in: app, what: "the \(control) control")
        XCTAssertTrue(
            app.buttons[element].appears(within: Self.patience),
            "The \(control) sheet has no \(element). Its bars' buttons: \(barButtons(of: app)). Order: \((try? elementsInOrder(of: app)).map(Self.describe) ?? "unreadable")"
        )
        return try elementsOfSheet(titled: title, in: app)
    }

    /// The elements of the sheet titled `title`, in order: everything from its
    /// title on. A sheet's navigation bar is known by its identifier and
    /// carries no label, so the order holds its title as the text inside it.
    /// The screen under a sheet may still be in the tree before it, and a
    /// control there can share the sheet's name ("Bookmarks", "Navigation
    /// unit"), but that is a button: the last titled element that isn't one
    /// is where the sheet begins. A list makes no row that is far below the
    /// screen: a longer sheet is read to its end by `elementsOfLongSheet`.
    func elementsOfSheet(titled title: String, in app: XCUIApplication) throws -> [Element] {
        let elements = try elementsInOrder(of: app)
        guard let start = elements.lastIndex(where: { $0.label == title && $0.type != .button }) else {
            XCTFail("No navigation bar titled \"\(title)\" in: \(elements.map(\.label).joined(separator: " | "))")
            return []
        }
        return Array(elements[start...])
    }

    /// Every element of a sheet longer than the display, one read of which `read` gives: the sheet as it stands, then moved
    /// on a quarter of the screen at a time until a move moves nothing, which is the sheet's end, at most `limit`
    /// times. A form makes its rows lazily, so one snapshot holds only the rows near the screen. Each new element
    /// joins at the end, so the whole is in the order the sheet was met.
    ///
    /// Each move is a drag that carries no momentum (`dragTheList`), and shorter than the screen, so no row passes
    /// between two reads unread. A swipe's momentum ends in a different place from run to run, and can carry a row
    /// past the screen before it is ever read, which the order would then report as missing. The end is known by the
    /// screen standing still, never by a read that adds nothing: a move across a tall row, the description, adds
    /// nothing and is not the end.
    func elementsOfLongSheet(in app: XCUIApplication, limit: Int = 40, read: () throws -> [Element]) throws -> [Element] {
        /// What tells two elements apart, by kind and label: a moved sheet shows most of its rows in the next read too.
        func key(_ element: Element) -> String { "\(element.type.rawValue)|\(element.label)" }
        var all = try read()
        var met = Set(all.map(key))
        var still = try waitUntilStill(app)
        for _ in 0..<limit {
            dragTheList(in: app)
            let moved = try waitUntilStill(app)
            if moved == still { break }
            still = moved
            all.append(contentsOf: try read().filter { met.insert(key($0)).inserted })
        }
        return all
    }

    // MARK: - The Search in Book Sheet

    /// The search field's label, which the sheet's order reads.
    /// `nonisolated`, since `Accepted.searchTextField` (a nonisolated static) reads it.
    nonisolated static let searchFieldLabel = "Search text"

    /// Launches into the reader (at the text size `textSize`, the default when
    /// none), opens the Search in Book sheet from its button, and types `text`
    /// into its field when it is given, returning the app. A test that types
    /// skips, before it launches anything, where sound isn't allowed. Shared
    /// by `SearchUITests` and by `LargeTextUITests`, which looks at the same
    /// sheet at the largest text size. `environment` is added to the launch's.
    func openSearchSheet(typing text: String?, textSize: String? = nil, environment: [String: String] = [:]) throws -> XCUIApplication {
        if text != nil {
            try requireSound("Typing a search")
        }
        let app = try launchIntoTheReader(textSize: textSize, environment: environment)
        try openSearchSheet(typing: text, in: app)
        return app
    }

    /// Opens the Search in Book sheet over the reader that `app` shows, and types `text` into its field when it is given.
    func openSearchSheet(typing text: String?, in app: XCUIApplication) throws {
        _ = try openReaderSheet("Search in Book", titled: "Search in Book", waitingFor: "Back to Book", in: app)
        if let text {
            try type(text, intoFieldLabeled: Self.searchFieldLabel, in: app)
        }
    }

    /// Waits, for at most `patience`, until a static text of the sheet reads
    /// `ending` (the search's status), and returns the sheet's elements in
    /// order, from the sheet's title on. The status is "Searching…" until the search, which waits a
    /// second for typing to pause, has finished.
    func waitForStatus(ending suffixes: [String], in app: XCUIApplication) throws -> [Element] {
        let predicate = NSPredicate(format: suffixes.map { _ in "label ENDSWITH %@" }.joined(separator: " OR "), argumentArray: suffixes)
        let status = app.staticTexts.matching(predicate).firstMatch
        XCTAssertTrue(
            status.waitForExistence(timeout: Self.patience),
            "No status ending \(suffixes) appeared. The screen:\n\(app.debugDescription)"
        )
        return try elementsOfSheet(titled: "Search in Book", in: app)
    }

    /// Waits for the "Search results" heading, which only a search that found something has, and then for the status
    /// line of a search with matches, and returns the sheet's elements in order. "No matches" also ends with " matches",
    /// so the status alone could be met by a search that found nothing: the heading is what says results came.
    func waitForResults(in app: XCUIApplication) throws -> [Element] {
        XCTAssertTrue(
            app.staticTexts["Search results"].waitForExistence(timeout: Self.patience),
            "No results came. The screen:\n\(app.debugDescription)"
        )
        return try waitForStatus(ending: [" matches", " match"], in: app)
    }

    // MARK: - The Audit and the Record

    /// A finding the audit makes of a part of iOS the app doesn't draw, which
    /// the app can't change, matched by the audit's type and the element's
    /// label (exactly, or by its start when `labelIsPrefix`), and, when
    /// `description` is given, Apple's own short description of it, with the
    /// reason it's accepted.
    struct Accepted {
        let type: XCUIAccessibilityAuditType
        let label: String
        let why: String
        /// Whether `label` need only begin the element's label.
        var labelIsPrefix = false
        /// Apple's `compactDescription` the finding must have, or none.
        var description: String?
        /// The class Apple's `detailedDescription` must name, or none.
        var className: String?

        /// Whether `issue`, on an element labeled `elementLabel` (empty when it names none), is this finding.
        func matches(_ issue: XCUIAccessibilityAuditIssue, label elementLabel: String) -> Bool {
            guard issue.auditType.contains(type) else { return false }
            guard labelIsPrefix ? elementLabel.hasPrefix(label) : elementLabel == label else { return false }
            if let className, !issue.detailedDescription.contains(className) { return false }
            return description.map { $0 == issue.compactDescription } ?? true
        }

        /// A place of the suggestion bar over iOS's keyboard that holds no word, which iOS gives no description. `audit`
        /// accepts it on every screen: a sheet that opens in its field has the keyboard up, and this class is never the app's.
        static let emptySuggestion = Accepted(
            type: .sufficientElementDescription, label: "", why: "an empty place of the suggestion bar over iOS's keyboard",
            className: "TUIPredictionViewCell"
        )

        /// The Library's summary row, "1 book. 2 hours, ... remaining at
        /// current speed", whose Dynamic Type finding ("partially unsupported")
        /// is a plain `Text` in the subheadline style that grows and wraps
        /// (the screenshots of `LargeTextUITests`, 5 lines at the largest
        /// size). Its cause is not known. Matched by the summary's first
        /// words (they begin with the book count, "1 book.") and the Dynamic
        /// Type kind only; the same row's other findings, and every other
        /// row's, still fail.
        static let librarySummary = Accepted(
            type: .dynamicType, label: "1 book.",
            why: "the Library's summary row: a plain Text that grows and wraps, flagged for a cause not known",
            labelIsPrefix: true
        )

        /// The Add to Library sheet's Add Feed… row and its summary (FR53), flagged "partially unsupported" in train
        /// 1127-2052 as the sheet's note below them is, for a cause not known: plain `Text` in the system styles that grows
        /// and wraps. Matched by each one's words, the Dynamic Type kind, and Apple's exact short description.
        static let addFeedRow = Accepted(
            type: .dynamicType, label: "Add Feed…",
            why: "the Add to Library sheet's last row, flagged as the note under it is",
            description: "Dynamic Type font sizes are partially unsupported"
        )

        /// The Add to Library sheet's New Recording… row (FR53, phase R1), the same plain `Text` as the Add Feed… row
        /// after it, accepted as that one is should the audit flag it the same way.
        static let newRecordingRow = Accepted(
            type: .dynamicType, label: "New Recording…",
            why: "a row of the Add to Library sheet, flagged as the Add Feed… row and the note under it are",
            description: "Dynamic Type font sizes are partially unsupported"
        )

        /// The summary line of the New Recording… row, as `newRecordingRow`.
        static let newRecordingSummary = Accepted(
            type: .dynamicType, label: "Records from a microphone into a new audiobook.",
            why: "a row's summary in the Add to Library sheet, flagged as the Add Feed… row's is",
            description: "Dynamic Type font sizes are partially unsupported"
        )

        /// The Add to Library sheet's New from Text… row (FR85), the same plain `Text` as the New Recording… row after
        /// it, accepted as that one is should the audit flag it the same way.
        static let newFromTextRow = Accepted(
            type: .dynamicType, label: "New from Text…",
            why: "a row of the Add to Library sheet, flagged as the Add Feed… row and the note under it are",
            description: "Dynamic Type font sizes are partially unsupported"
        )

        /// The summary line of the New from Text… row, as `newFromTextRow`.
        static let newFromTextSummary = Accepted(
            type: .dynamicType, label: "Makes a book from text you paste or type.",
            why: "a row's summary in the Add to Library sheet, flagged as the Add Feed… row's is",
            description: "Dynamic Type font sizes are partially unsupported"
        )

        /// The Add to Library sheet's Add from URL… row (FR67), the same plain `Text` as the Add Feed… row before it,
        /// accepted as that one is should the audit flag it the same way.
        static let addFromURLRow = Accepted(
            type: .dynamicType, label: "Add from URL…",
            why: "the Add to Library sheet's last row, flagged as the Add Feed… row and the note under it are",
            description: "Dynamic Type font sizes are partially unsupported"
        )

        /// The summary line of the Add from URL… row, as `addFromURLRow`.
        static let addFromURLSummary = Accepted(
            type: .dynamicType, label: "Adds a book or a web page from its web address.",
            why: "the summary of the Add to Library sheet's last row, flagged as the row is",
            description: "Dynamic Type font sizes are partially unsupported"
        )

        /// The summary line of the Add Feed… row, as `addFeedRow`.
        static let addFeedSummary = Accepted(
            type: .dynamicType, label: "Opens a sheet to type a feed's address and choose its folder",
            why: "the Add to Library sheet's last row's summary, flagged as the note under it is",
            description: "Dynamic Type font sizes are partially unsupported"
        )

        /// A button of the Add Feed sheet that is dimmed while nothing is typed (Subscribe, Search): iOS dims it, and the
        /// audit weighs the dimmed words against the contrast it holds an enabled control to. The iPhone's disabled
        /// color is the system's gray on purpose (`PhoneTextColor.disabled`); the buttons are drawn in full contrast
        /// the moment they work.
        static func dimmedButton(_ label: String) -> Accepted {
            Accepted(type: .contrast, label: label, why: "a dimmed button, in the system's gray for a control that does nothing now")
        }

        /// The Add Feed sheet's Search section heading, which iOS draws in its own header style: the audit finds its
        /// contrast "nearly" enough and its Dynamic Type "partially unsupported", as it found Settings' first header.
        static func sectionHeader(_ label: String) -> [Accepted] {
            [
                Accepted(type: .contrast, label: label, why: "a section header in iOS's own style"),
                Accepted(type: .dynamicType, label: label, why: "a section header in iOS's own style"),
            ]
        }

        /// A text field's placeholder that iOS clips at the larger text sizes, read whole by VoiceOver and braille.
        static func clippedField(_ label: String) -> Accepted {
            Accepted(type: .textClipped, label: label, why: "a text field's placeholder, read whole by VoiceOver and braille")
        }

        /// A Dynamic Type finding that names no element, in Apple's exact
        /// words `description`. Every Dynamic Type finding that names an
        /// element (audited alone) is matched by that element, so one that
        /// names none can only be matched by its words. Two wordings were seen
        /// at the largest size, on the scrolled screens: "...are unsupported"
        /// on Settings (pass 1 to 5; probably the system stepper's minus and
        /// plus, which iOS does not grow, unproven) and "...are partially
        /// unsupported" on the Library (pass 5, once). Matched by an empty
        /// label, the Dynamic Type kind, and the exact words only.
        static func unnamedDynamicType(_ description: String) -> Accepted {
            Accepted(
                type: .dynamicType, label: "",
                why: "a finding that names no element, which the audit gives no way to find; the words are Apple's",
                description: description
            )
        }

        /// "Dynamic Type font sizes are unsupported", with no element.
        static let unnamedUnsupported = unnamedDynamicType("Dynamic Type font sizes are unsupported")

        /// "Dynamic Type font sizes are partially unsupported", with no element.
        static let unnamedPartlyUnsupported = unnamedDynamicType("Dynamic Type font sizes are partially unsupported")

        /// A SwiftUI `TextField` of the phone, which the audit flags "Dynamic
        /// Type font sizes are partially unsupported. User will not be able to
        /// change the font size of this UITextField" although its text grows.
        /// The audit checks UIKit's `adjustsFontForContentSizeCategory`, which
        /// SwiftUI leaves off on the UITextField it draws; Apple's DTS engineer
        /// says SwiftUI "does not always pass along that specific UIKit-level
        /// flag" and that system fonts are "doing everything right"
        /// (developer.apple.com/forums/thread/828525, June 2026). Matched by
        /// the Dynamic Type kind, the field's label, and Apple's exact short
        /// description, so that a fixed font, which reads "unsupported" and not
        /// "partially unsupported", still fails (`PhoneFontPolicyTests` also
        /// refuses fixed fonts in the sheets' source, and the hosted tests of
        /// `PhoneTextFieldScalingTests` measure that each field's font grows,
        /// and fail when SwiftUI turns the switch on, which ends the need).
        static func swiftUITextField(_ label: String, labelIsPrefix: Bool = false) -> Accepted {
            Accepted(
                type: .dynamicType, label: label,
                why: "a SwiftUI TextField whose font grows; the audit reads UIKit's adjustsFontForContentSizeCategory, which SwiftUI leaves off (Apple DTS, developer.apple.com/forums/thread/828525)",
                labelIsPrefix: labelIsPrefix,
                description: "Dynamic Type font sizes are partially unsupported"
            )
        }

        /// The Go To sheet's three fields: Page, Percent through the book, and
        /// Time (its label goes on, "Time at 500 words a minute" or "Time in
        /// the recording").
        static let goToFields = [
            swiftUITextField("Page"),
            swiftUITextField("Percent through the book"),
            swiftUITextField("Time ", labelIsPrefix: true),
        ]

        /// The Sleep Timer sheet's custom minutes field.
        static let sleepTimerField = swiftUITextField("Custom minutes")

        /// The fields of Edit Details: title, author, series, its number,
        /// publisher, and date (a hand-edited field's label goes on, so each
        /// is matched by its start).
        static let editDetailsFields = ["Book title", "Author", "Series", "Number in Series", "Publisher", "Publication date"]
            .map { swiftUITextField($0, labelIsPrefix: true) }

        /// The Add buttons of Edit Details and the label of its switch for the EPUB file. At the sheet's end the audit called
        /// the four lowest rows clipped, though the sheet stood still before it. They moved down a line between two of its
        /// checks, so the audit itself lays the sheet out again. Why it names these rows isn't known. They are not cut:
        /// `PhoneWholeWordsTests` measures them at the largest size, at least as tall as their wrapped words.
        static let editDetailsLastRows = (["Author", "Narrator", "Translator", "Subject", "Editor", "Contributor"].map { "Add \($0)" }
            + ["Also write to the library's copy of the EPUB file"])
            .map { Accepted(type: .textClipped, label: $0, why: "measured whole at the largest size by PhoneWholeWordsTests") }

        /// The Search in Book sheet's field.
        static let searchTextField = swiftUITextField(TextMouthUITestCase.searchFieldLabel)

        /// The system's search field: iOS clips its placeholder at the
        /// largest text sizes, and VoiceOver and braille read it whole.
        static let searchField = Accepted(
            type: .textClipped, label: "Search books",
            why: "the system's search field, read whole by VoiceOver and braille"
        )

        /// A button in a sheet's top bar (Cancel, Done, Close): iOS doesn't
        /// grow bar items with Dynamic Type, and shows them in the Large
        /// Content Viewer instead. The Library's bottom bar needs none: its
        /// buttons are UIKit's own (B41), which the audit doesn't flag.
        static func barItem(_ label: String) -> Accepted {
            Accepted(type: .dynamicType, label: label, why: "a bar item, which iOS shows in the Large Content Viewer")
        }

        /// The first section header under a navigation bar, which the audit
        /// reports as failing contrast ("Contrast failed for
        /// SwiftUI.AccessibilityNode") on Settings ("Voice") and on Sleep Timer
        /// ("New Timer"). It is a false positive, proven on November 9, 2026
        /// from the screenshots kept with the results: each header's frame
        /// (16, 116 or 132, 370 by 40 points) holds black text, (0, 0, 0), on a
        /// background of (235 to 242, 235 to 242, 240 to 247), whose lowest
        /// contrast is about 17 to 1, and the phone draws every header in the
        /// primary label color (`PhoneTextColor`). Matched by the header's own
        /// words and the contrast kind only: any other contrast finding, on
        /// these screens or any other, still fails.
        static func firstHeader(_ title: String) -> Accepted {
            Accepted(
                type: .contrast, label: title,
                why: "the first section header under the bar: black text on a near-white background, measured from the screenshot, a false positive"
            )
        }

        /// On a screen scrolled part of the way, text cut by the edge of the
        /// screen or by the bar it scrolls under: the audit reports "Text
        /// clipped" for it with no element (once or twice a pass, November 9,
        /// 2026). The screenshot of pass 4 shows exactly that on Settings at
        /// the largest size, scrolled: a line cut at the top under the
        /// navigation bar's glass, and a row cut at the bottom edge. Matched by
        /// an empty label, the clipped-text kind, and Apple's exact words, and
        /// used only by the audits of a scrolled screen.
        static let scrolledPastTheEdge = Accepted(
            type: .textClipped, label: "",
            why: "text cut by the screen's edge or the bar on a scrolled screen, which is what scrolling does",
            description: "Text clipped"
        )

        /// The Braille section's caption in Settings, a long plain `Text` the audit names as clipped text whenever it is on the
        /// screen at the largest size, with a frame well taller than its words: 393.33 points after `phoneWholeWords` gave it
        /// a point of spacing a line, from 387.33, and flagged both times (the full suite of 0a5d1405b, train 1125-0148). It is
        /// accepted by its exact words and the clipped-text kind only, because the words are measured whole: `PhoneWholeWordsTests`
        /// hosts the real caption at the largest size and requires its frame to be a point taller than its words, and the screenshot
        /// kept with train 1125-0148's audit shows all seven of its lines whole, between its row's separators. The other captions,
        /// shorter, are not flagged.
        static let brailleCaption = Accepted(
            type: .textClipped,
            label: "TextMouth reads braille files you add from now on with this code. A book keeps the code it was added with.",
            why: "the Braille caption, whose frame is measured taller than its words (PhoneWholeWordsTests) and read whole by VoiceOver and braille"
        )

        /// The navigation bar's title: iOS truncates a long title at large
        /// sizes, and VoiceOver and braille read it whole.
        static func navigationTitle(_ title: String) -> Accepted {
            Accepted(type: .textClipped, label: title, why: "the navigation bar's title, read whole by VoiceOver and braille")
        }

        /// The line below it, with the book's title (Q91), which iOS draws and truncates alike.
        static func navigationSubtitle(_ title: String) -> Accepted {
            Accepted(type: .textClipped, label: title, why: "the navigation bar's subtitle, read whole by VoiceOver and braille")
        }
    }

    /// The kinds of finding iOS audits (XCUIAccessibilityAuditTypes.h of the
    /// iOS 26.0 SDK has these seven), each with its name: the one table that
    /// `audit` runs from and `name(of:)` reads.
    private static let auditKinds: [(kind: XCUIAccessibilityAuditType, name: String)] = [
        (.contrast, "contrast"), (.elementDetection, "element detection"), (.hitRegion, "hit region"),
        (.sufficientElementDescription, "element description"), (.dynamicType, "Dynamic Type"),
        (.textClipped, "clipped text"), (.trait, "trait"),
    ]

    /// Runs Apple's accessibility audit on the screen showing, every iOS type
    /// of it (or `types`), and fails once with every finding not `accepted`
    /// listed, each with its type, its element, and Apple's words, so one run
    /// shows them all. The accepted ones are kept with the results, with their
    /// reasons. A finding of a kind in `informed` is kept with the results and
    /// does not fail the test: for a kind a test checks another way.
    ///
    /// **Each kind is audited alone**, one `performAccessibilityAudit` per
    /// kind, and not all together (November 9, 2026, iPhone 17, iOS 26.0).
    /// Audited together, a finding names no element ("no element"), so it can't
    /// be matched to an accepted one or found on the screen; audited alone, it
    /// names its element. And Go To's "Potentially inaccessible text" appeared
    /// in both of the runs that audited every kind together, and in none of
    /// five launches that audited that kind alone, so it is a product of the
    /// combined run. Every kind in `auditKinds`, the seven this SDK has, still
    /// runs; a kind a later SDK adds would need a row there.
    ///
    /// With `acceptingTextCutByTheScroll`, a clipped-text finding on a row whose frame crosses the top (the navigation bar's
    /// bottom) or the bottom edge of the screen is accepted, kept with the results: it is what scrolling does to a row.
    ///
    /// With `acceptingMeasuredText`, a clipped-text or Dynamic Type finding on a static text whose frame measures right
    /// against its words, in the font the app draws them in, is accepted, kept with the results (`measuredTextReason`).
    ///
    /// With `attempts` above one, the audit runs again (the screen still first) while it has findings, and only a finding that
    /// every attempt makes fails. Apple's Dynamic Type and clipped-text checks named a different row, or none, in each of the
    /// trains that failed `LargeTextUITests.testSettingsHoldsAtTheLargestText` (1125-0148, 1127-1844, 1128-0147, 1128-1036,
    /// 1128-1206: captions, switch labels, and an unnamed finding), on rows the same screen passed in other trains; a text
    /// that truly clips clips in every attempt, so is still found. A finding is the same in two attempts when its kind, its
    /// element's type and label, and Apple's short description are (`findingKey`): not its frame, which a row may move by a
    /// fraction of a point between attempts, and which would let a real clip escape. Only the audits of that test use it, and
    /// that of the Headings sheet (run 50968448763).
    ///
    /// Each finding names its element with its type, label, value, identifier,
    /// and frame in points (`trace(of:named:)`), so that a finding can be found on
    /// the screenshot kept with the results. When any finding is not accepted,
    /// the screen's whole accessibility tree, every element with its frame, is
    /// kept too ("<screen>: accessibility tree").
    func audit(
        _ app: XCUIApplication,
        screen: String,
        types: XCUIAccessibilityAuditType = .all,
        informing informed: XCUIAccessibilityAuditType = [],
        accepting accepted: [Accepted] = [],
        acceptingTextCutByTheScroll: Bool = false,
        attempts: Int = 1,
        acceptingMeasuredText: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        // Where a scrolled screen's rows are cut: under the navigation bar at the top, and at the screen's bottom edge.
        let topEdge = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame.maxY : app.frame.minY
        let bottomEdge = app.frame.maxY
        var findings: [(key: String, said: String)] = []
        var acceptedFindings: [String] = []
        var informingFindings: [String] = []
        // The failing findings of each attempt, so that those every attempt made can be told from those that came and went.
        var attemptsFindings: [[(key: String, said: String)]] = []
        let attempts = max(1, attempts)
        for attempt in 1...attempts {
            // Each attempt reads the screen afresh: what an earlier one said is dropped, and the last attempt's lists are kept.
            findings = []
            acceptedFindings = []
            informingFindings = []
            for (kind, _) in Self.auditKinds where !types.intersection(kind).isEmpty {
                try app.performAccessibilityAudit(for: kind) { issue in
                    // One snapshot of the element, taken only if it still exists
                    // (reading a missing element's properties fails the test),
                    // serves the match and the trace.
                    let snapshot = Self.snapshot(of: issue.element)
                    let label = snapshot?.label ?? ""
                    let said = "[\(Self.name(of: issue.auditType))] \(Self.trace(of: snapshot, named: issue.element != nil)): \(issue.compactDescription). \(issue.detailedDescription)"
                    let key = Self.findingKey(of: issue, snapshot: snapshot)
                    // The plain runner log otherwise names the attachment
                    // without saying which size finding came back (FU61).
                    if kind == .dynamicType || kind == .textClipped {
                        print("AUDIT_SIZE \(screen) attempt \(attempt) \(key) frame \(String(describing: snapshot?.frame))")
                    }
                    if let match = (accepted + [.emptySuggestion]).first(where: { $0.matches(issue, label: label) }) {
                        acceptedFindings.append("\(said) Accepted: \(match.why).")
                    } else if acceptingTextCutByTheScroll, issue.auditType == .textClipped || issue.auditType == .contrast,
                              let frame = snapshot?.frame, frame.minY < topEdge || frame.maxY > bottomEdge {
                        // The same for contrast: the audit measures what shows of a row, and of a button the screen's bottom
                        // edge cuts at its first two points (the audio editor's "Next Pause" at 872 of 874, train 1128-1429)
                        // that is its border, not its words. The rows wholly on the screen are still measured.
                        // A named row the scroll cuts at an edge (a caption's top 5 points under the bar, in train 1124-2049): the
                        // audit cannot tell a cut by the edge from a cut of the text. The same screen audited as it first
                        // appears, unscrolled, holds every row whole, and each caption wraps to its words (`fixedSize`).
                        acceptedFindings.append("\(said) Accepted: the row crosses the edge of a scrolled screen (top \(topEdge), bottom \(bottomEdge)).")
                    } else if acceptingMeasuredText, let reason = Self.measuredTextReason(for: issue.auditType, snapshot: snapshot) {
                        acceptedFindings.append("\(said) Accepted: \(reason).")
                    } else if !informed.isDisjoint(with: issue.auditType) {
                        // Kept with the results, and not failed.
                        informingFindings.append(said)
                    } else {
                        findings.append((key, said))
                    }
                    // Handled here, listed below.
                    return true
                }
            }
            attemptsFindings.append(findings)
            // A clean attempt ends the audit; so does the last. Otherwise the screen is waited still, and read again.
            if findings.isEmpty || attempt == attempts { break }
            try waitUntilStill(app)
        }
        // With more than one attempt, only a finding that every attempt made fails: one that came and went is Apple's check
        // being unsteady, and is kept with the results, not failed. Matched by key, so a finding whose frame moved still counts.
        if attemptsFindings.count > 1 {
            let keysOfEach = attemptsFindings.map { Set($0.map(\.key)) }
            let always = keysOfEach.dropFirst().reduce(keysOfEach[0]) { $0.intersection($1) }
            // Those that came and went, each once (in the words it was first seen with), in the order they were seen.
            var seen = Set<String>()
            let transient = attemptsFindings.joined().filter { !always.contains($0.key) && seen.insert($0.key).inserted }
            informingFindings.append(contentsOf: transient.map { "\($0.said) (not in every one of \(attemptsFindings.count) attempts)" })
            findings = findings.filter { always.contains($0.key) }
        }
        keepScreenshot(of: app, named: "\(screen) audited")
        if !findings.isEmpty || !informingFindings.isEmpty {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "\(screen): accessibility tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
        if !acceptedFindings.isEmpty {
            let note = XCTAttachment(string: acceptedFindings.joined(separator: "\n"))
            note.name = "\(screen): findings accepted"
            note.lifetime = .keepAlways
            add(note)
        }
        if !informingFindings.isEmpty {
            let note = XCTAttachment(string: informingFindings.joined(separator: "\n"))
            note.name = "\(screen): findings reported, not failed"
            note.lifetime = .keepAlways
            add(note)
        }
        XCTAssertTrue(
            findings.isEmpty,
            "The \(screen)'s audit found \(findings.count):\n" + findings.map(\.said).joined(separator: "\n"),
            file: file, line: line
        )
    }

    /// The accessibility identifier of every caption the phone draws (`PhoneReadableCaption.accessibilityIdentifier` in the
    /// app, which this test bundle cannot import): the texts `measuredTextReason` measures in the caption font.
    static let captionIdentifier = "phoneCaption"

    /// How far a frame in the accessibility tree may be from the laid-out text, in points: frames come rounded to the
    /// screen's pixels (a third of a point on the iPhone the tests run on).
    static let frameRounding: CGFloat = 0.5

    /// The height of the words as drawn, including the font's leading.
    /// Measure a real row at its own width, even when the audit is silent.
    static func wrappedHeight(
        of words: String, style: UIFont.TextStyle, width: CGFloat, at size: UIContentSizeCategory
    ) -> CGFloat {
        let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
        return (words as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
        ).height
    }

    /// Why a clipped-text or Dynamic Type finding on a static text is false, proven by measuring its words, or none. Apple's
    /// two checks named a different caption or switch label in each of the trains that failed
    /// `testSettingsHoldsAtTheLargestText`, and the screenshot of 1128-1339 shows its named caption whole.
    ///
    /// The words are measured in the font the app draws them in, at the frame's width, as `PhoneWholeWordsTests` measures the
    /// same texts hosted: the caption font for a text the app marks a caption (`captionIdentifier`), and the body font for
    /// any other. The body is the largest font of a Settings row, so measuring an unmarked text in it can only ask for more
    /// height than it needs. Measured in the caption font, a body label cut by more than a line would pass ("Guess the braille
    /// code of new books", 4 lines in its 252-point frame, needs about 249 points in the body font and 153 in the caption's),
    /// which is why only marked captions use it.
    /// - **Clipped text** is false when the frame is at least as tall as the words need at the largest size: a cut text has a
    ///   frame shorter than its words. A wrapped `phoneWholeWords` text keeps a point a line over its words.
    /// - **Dynamic Type** ("unsupported" or "partially unsupported") is false when the frame is at least twice as tall as the
    ///   words need at the default size: a font that did not grow gives a frame about as tall as at the default size. A fixed
    ///   font set at twice the default size would also pass; `PhoneFontPolicyTests` refuses fixed fonts in the phone's source.
    /// Any other element type (a switch's or slider's own label can differ from the words drawn), an element with no label,
    /// and any other kind of finding is not accepted here.
    static func measuredTextReason(for kind: XCUIAccessibilityAuditType, snapshot: (any XCUIElementSnapshot)?) -> String? {
        guard let snapshot, snapshot.elementType == .staticText, !snapshot.label.isEmpty else { return nil }
        let isCaption = snapshot.identifier == captionIdentifier
        let style: UIFont.TextStyle = isCaption ? .caption1 : .body
        let fontName = isCaption ? "caption" : "body"
        let height = snapshot.frame.height
        // Wider by the rounding, so that a frame rounded down a fraction of a point does not wrap a line the app did not wrap.
        let width = snapshot.frame.width + frameRounding
        if kind == .textClipped {
            let largest = wrappedHeight(of: snapshot.label, style: style, width: width, at: .accessibilityExtraExtraExtraLarge)
            guard height + frameRounding >= largest else { return nil }
            return "the frame (\(height) points) holds its words measured in the \(fontName) font at the largest size (\(largest) points), so nothing is cut"
        }
        if kind == .dynamicType {
            let normal = wrappedHeight(of: snapshot.label, style: style, width: width, at: .large)
            guard height >= 2 * normal else { return nil }
            return "the frame (\(height) points) is at least twice the words' height in the \(fontName) font at the default size (\(normal) points), so the text grew"
        }
        return nil
    }

    /// What makes an audit finding the same finding in another attempt (`audit`'s `attempts`): its kind, its element's type
    /// and label ("no element" when it names none, "gone" when the element was gone before it was read), and Apple's short
    /// description. The frame is left out: a row may move by a fraction of a point between attempts, and a real clip must
    /// still count as made by every attempt. Two elements of one type and label count as one, which can only fail more.
    static func findingKey(of issue: XCUIAccessibilityAuditIssue, snapshot: (any XCUIElementSnapshot)?) -> String {
        let element: String
        if issue.element == nil {
            element = "no element"
        } else if let snapshot {
            element = "\(snapshot.elementType.rawValue) \"\(snapshot.label)\""
        } else {
            element = "gone"
        }
        return "[\(name(of: issue.auditType))] \(element): \(issue.compactDescription)"
    }

    /// A snapshot of an audit finding's `element`, or none when the finding
    /// names no element or the element is gone (the check is `exists`, which
    /// never fails the test, where reading a missing element's properties
    /// would).
    static func snapshot(of element: XCUIElement?) -> (any XCUIElementSnapshot)? {
        guard let element, element.exists else { return nil }
        return try? element.snapshot()
    }

    /// What an audit finding's element is, to find it on the screenshot: its
    /// type, label, value, identifier, and frame in points, whether it is
    /// enabled, and how many elements it holds. "no element" when the finding
    /// names none (`named` false), and a note when it named one that is gone
    /// by the time it is read.
    static func trace(of snapshot: (any XCUIElementSnapshot)?, named: Bool) -> String {
        guard named else { return "no element" }
        guard let snapshot else { return "an element no longer in the tree" }
        let value = snapshot.value.map { "\($0)" } ?? "none"
        return "\(snapshot.elementType.rawValue) \"\(snapshot.label)\" (value \(value), id \"\(snapshot.identifier)\", "
            + "frame \(snapshot.frame), enabled \(snapshot.isEnabled), \(snapshot.children.count) children)"
    }

    /// The name of an iOS audit type, as XCUIAccessibilityAuditTypes.h has it.
    static func name(of type: XCUIAccessibilityAuditType) -> String {
        let matched = auditKinds.filter { type.contains($0.kind) }.map(\.name)
        return matched.isEmpty ? "type \(type.rawValue)" : matched.joined(separator: ", ")
    }

    /// Keeps a screenshot of the screen with the test's results.
    func keepScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension XCUIElement {
    /// Whether the element exists within `timeout` seconds, looking first without waiting: XCUITest's own wait sleeps a
    /// second before its first look, and 491 of the 535 waits of December 25's suite were met by then (TL93).
    ///
    /// Use it where the test then touches something or waits again. Where it reads the rest of the screen at once,
    /// `waitForExistence` also gives that the second to come.
    func appears(within timeout: TimeInterval) -> Bool {
        exists || waitForExistence(timeout: timeout)
    }

    /// A button under a closing sheet can be in the tree before it can be pressed.
    func becomesHittable(within timeout: TimeInterval) -> Bool {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isHittable == true"), object: self)
        return (exists && isHittable) || XCTWaiter().wait(for: [ready], timeout: timeout) == .completed
    }

    /// Whether the element is gone within `timeout` seconds, looking first without waiting, as `appears(within:)` does. It
    /// must have been in the tree until now: what stood behind a menu, an alert or a sheet that has only just closed may
    /// not be back yet, and would count as gone.
    func disappears(within timeout: TimeInterval) -> Bool {
        !exists || waitForNonExistence(timeout: timeout)
    }
}
