import CryptoKit
import XCTest

/// Kept Copies on the iPhone (B126): the text an edit left behind when its book was read again, listed from Book
/// Settings. Its sheet once closed as it opened, and the one it was listed in with it, since every row of the section
/// presented it.
final class KeptCopiesUITests: TextMouthUITestCase {
    /// The list stays open until Done. Put Back makes the copy the book's text again, and once the last copy is deleted
    /// Book Settings offers none.
    func testACopyIsPutBackAndDeletedFromAListThatStaysOpen() throws {
        try requireSound("Typing the edit")
        holdFirstBookMenu = true
        let (app, copy) = try openKeptCopies()
        let list = app.navigationBars["Kept Copies"]
        assertStaysOpen(list, in: app)
        keepScreenshot(of: app, named: "Kept Copies")

        try choose("Put Back…", of: copy, answering: "Put Back", in: app)
        try deleteEveryCopy(in: app)

        XCTAssertTrue(list.exists, "The list closed with its last copy:\n\(app.debugDescription)")
        list.buttons["Done"].tap()
        let settings = app.navigationBars["Book Settings"]
        XCTAssertTrue(list.disappears(within: Self.patience), "Done left the list open:\n\(app.debugDescription)")
        XCTAssertTrue(settings.appears(within: Self.patience), "Book Settings closed with the list:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons["Kept Copies"].waitForNonExistence(timeout: Self.patience), "The row stayed without a copy:\n\(app.debugDescription)")
        settings.buttons["Done"].tap()
        XCTAssertTrue(settings.waitForNonExistence(timeout: Self.patience), "Done left Book Settings open:\n\(app.debugDescription)")
        var text = try bookContent(in: app)
        try Self.repeatUntil(text.contains("Revised"), atMost: 20) {
            Thread.sleep(forTimeInterval: 0.5)
            text = try bookContent(in: app)
        }
        XCTAssertTrue(text.contains("Revised"), "The edit was not put back: \(text)")
    }

    // MARK: - What Start Over in Edit Audio Put Aside (FR127)

    /// Edits and sounds that were put aside are rows too. Put Back and Delete ask, and Cancel changes nothing. Delete takes just the
    /// sound it asked about. Put Back leaves the edits in the list. While Edit Audio has them, their sound can't be deleted, and its
    /// row says so.
    func testWhatStartOverPutAsideIsPutBackAndDeletedOnlyWhenAnswered() throws {
        let (app, package, used, unused) = try openWhatStartOverPutAside()
        let sounds = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Recorded or pasted sound,"))
        let edits = button(beginning: "Audio edits,", in: app)
        waitForCount(2, of: sounds, in: app)
        keepScreenshot(of: app, named: "Kept Copies of audio edits")
        /// Which of `files` are there.
        func areThere(_ files: URL...) -> [Bool] { files.map { FileManager.default.fileExists(atPath: $0.path) } }

        // The newest is the first.
        for (answer, isGone) in [("Cancel", false), ("Delete", true)] {
            try choose("Delete…", of: sounds.firstMatch, told: "You can't undo this.", answering: answer, in: app)
            XCTAssertEqual(areThere(used, unused), [true, !isGone], "After \(answer)")
            waitForCount(isGone ? 1 : 2, of: sounds, in: app)
        }
        XCTAssertTrue(sounds.firstMatch.label.hasSuffix("It can't be deleted while a kept copy of audio edits may need it."))
        for (answer, isBack) in [("Cancel", false), ("Put Back", true)] {
            try choose("Put Back…", of: edits, told: "Put these edits back in Edit Audio?", answering: answer, in: app)
            XCTAssertEqual(areThere(package.appendingPathComponent("audioEdits/edits.json")), [isBack], "After \(answer)")
            XCTAssertTrue(edits.appears(within: Self.patience), "\(answer) took the edits out of the list:\n\(app.debugDescription)")
        }

        let sound = sounds.firstMatch, reason = "It can't be deleted, because edits in Edit Audio still use it."
        let saysWhy = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label ENDSWITH %@", reason), object: sound)
        XCTAssertEqual(
            XCTWaiter().wait(for: [saysWhy], timeout: Self.patience), .completed, "The sound's row doesn't say why:\n\(app.debugDescription)"
        )
        tap(sound, until: app.buttons["Share…"], in: app, what: "the sound")
        XCTAssertFalse(app.buttons["Delete…"].exists, "A sound that edits use can be deleted:\n\(app.debugDescription)")
        tapBesideMenu(in: app)
        XCTAssertEqual(areThere(used), [true])
    }

    /// A sound that was put aside is heard from the list. While it plays, its command is Stop, which ends it.
    func testASoundThatWasPutAsideIsHeardAndStopped() throws {
        try requireSound("Playing a silent sound")
        let (app, _, _, _) = try openWhatStartOverPutAside(soundsLasting: 60)
        let sound = button(beginning: "Recorded or pasted sound,", in: app)
        /// The buttons called `name` of the sound's menu, which is open. The reader under the list has a Play of its own.
        func commands(_ name: String) -> [XCUIElement] {
            app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.filter(\.isHittable)
        }
        for command in ["Play", "Stop", "Play"] {
            tap(sound, until: app.buttons["Share…"], in: app, what: "the sound")
            let found = commands(command)
            XCTAssertEqual(found.count, 1, "The sound's menu has no \(command):\n\(app.debugDescription)")
            found.first?.tap()
            XCTAssertTrue(app.buttons["Share…"].disappears(within: Self.patience), "\(command) left the menu open:\n\(app.debugDescription)")
            // A sound that can't play is over by then, and says why in an alert.
            Thread.sleep(forTimeInterval: 3)
            XCTAssertFalse(app.alerts.firstMatch.exists, "After \(command):\n\(app.debugDescription)")
        }
    }

    /// Opens Kept Copies of a silent audiobook in whose package lies what Start Over leaves: a copy of the edits, one of which had
    /// inserted a sound, that sound, and a newer one that no edits use. Each lasts `seconds` seconds.
    private func openWhatStartOverPutAside(
        soundsLasting seconds: Int = 1
    ) throws -> (app: XCUIApplication, package: URL, used: URL, unused: URL) {
        // No other launch has a book of this name.
        let name = "\(Self.audiobookTitle) \(UUID().uuidString.prefix(8)).wav"
        let app = try launchIntoTheReader(sendingBookAt: writeSilentWAV(named: name, seconds: 6), environment: Self.withoutAnimations)
        let imported = try Self.importedFiles(named: name)
        let package = try XCTUnwrap(imported.first, "The book's file is not in the app's library").deletingLastPathComponent()
        let folder = package.appendingPathComponent("audioEdits"), sounds = folder.appendingPathComponent("takes-set-aside")
        try FileManager.default.createDirectory(at: sounds, withIntermediateDirectories: true)
        let silence = try writeSilentWAV(named: "Silence.wav", seconds: seconds)
        let (used, unused) = (sounds.appendingPathComponent("\(UUID().uuidString).wav"), sounds.appendingPathComponent("\(UUID().uuidString).wav"))
        for sound in [used, unused] { try FileManager.default.copyItem(atPath: silence, toPath: sound.path) }
        let bytes = try Data(contentsOf: XCTUnwrap(imported.first))
        let checksum = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let edits = #"""
            {"version": 1, "files": [{"audioFile": "\#(name)", "audioChecksum": "\#(checksum)", "cursor": 1, "renderedCursor": 0, "entries": [{
                "id": "\#(UUID().uuidString)", "madeAt": "2026-12-01T12:00:00Z",
                "edit": {"kind": "insert", "at": 1, "take": {"file": "audioEdits/takes/\#(used.lastPathComponent)", "range": {"start": 0, "end": 1}}}
            }]}]}
            """#
        try Data(edits.utf8).write(to: folder.appendingPathComponent("edits.json.set-aside-20261202T120000Z"))

        try openBookSettings(in: app)
        try openTheList(until: button(beginning: "Audio edits,", in: app), in: app)
        return (app, package, used, unused)
    }

    // MARK: - Commands

    /// Waits until `rows` are `count`.
    private func waitForCount(_ count: Int, of rows: XCUIElementQuery, in app: XCUIApplication) {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == %d", count), object: rows)
        XCTAssertEqual(
            XCTWaiter().wait(for: [reached], timeout: Self.patience), .completed, "The list has other than \(count):\n\(app.debugDescription)"
        )
    }

    /// Chooses `command` in the menu of `copy`, and then `answer` in its question, whose message begins with `words`, and waits
    /// until it is done: while the list works, Done is dimmed.
    private func choose(
        _ command: String, of copy: XCUIElement, told words: String = "", answering answer: String, in app: XCUIApplication
    ) throws {
        let question = app.alerts.firstMatch
        tap(copy, until: app.buttons[command], in: app, what: "the copy")
        tap(app.buttons[command], until: question, in: app, what: command)
        let told = question.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(words.isEmpty || told.contains { $0.hasPrefix(words) }, "\(command) says \(told)")
        question.buttons[answer].tap()
        XCTAssertTrue(question.disappears(within: Self.patience), "\(answer) left the question open:\n\(app.debugDescription)")
        let done = app.navigationBars["Kept Copies"].buttons["Done"]
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == 1 AND enabled == 1"), object: done)
        XCTAssertEqual(
            XCTWaiter().wait(for: [finished], timeout: Self.patience), .completed, "\(answer) never ended:\n\(app.debugDescription)"
        )
    }

    /// Deletes the copies one by one. Put Back has kept the text it replaced, so there may be two.
    private func deleteEveryCopy(in app: XCUIApplication) throws {
        let copies = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Text,"))
        for left in stride(from: copies.count, to: 0, by: -1) {
            try choose("Delete…", of: copies.firstMatch, answering: "Delete", in: app)
            waitForCount(left - 1, of: copies, in: app)
        }
    }
}

extension TextMouthUITestCase {
    /// Opens Kept Copies in Book Settings of a short text book that was edited and then read again in another
    /// encoding, which keeps the edited text. Returns the app and the copy's row. It types, so the caller first asks
    /// whether sound is allowed (`requireSound`).
    func openKeptCopies() throws -> (app: XCUIApplication, copy: XCUIElement) {
        let file = try writeFileToSend(named: "Agenda.txt", data: Data("The meeting begins at ten.\n".utf8))
        let app = try launchIntoTheReader(sendingBookAt: file)
        try saveTextEdit("Revised ", in: app)
        try openBookSettings(in: app)
        let encoding = app.buttons["Text Encoding"]
        let other = "Windows-1252 (Western European)"
        try scrollToTheRun(from: encoding, through: encoding, in: app)
        try waitForValue("UTF-8", of: encoding, in: app)
        try chooseInBookSettings(other, from: encoding, listedUnder: app.navigationBars["Text Encoding"], selected: "UTF-8", in: app)
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.appears(within: Self.patience), "Nothing asked before reading again:\n\(app.debugDescription)")
        question.buttons["Read Again"].tap()
        try waitForValue("\(other), chosen", of: encoding, in: app)
        let copy = button(beginning: "Text,", in: app)
        try openTheList(until: copy, in: app)
        return (app, copy)
    }

    /// Opens the list from Book Settings, whose last row it is once there is a copy, and waits for `copy` in it.
    fileprivate func openTheList(until copy: XCUIElement, in app: XCUIApplication) throws {
        let row = app.buttons["Kept Copies"]
        try scrollToTheRun(from: row, through: row, in: app)
        tap(row, until: copy, in: app, what: "Kept Copies")
    }
}
