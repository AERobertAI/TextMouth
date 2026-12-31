import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// Kept Copies on the Mac (FU104): Book Settings offers them only when the book has some, and the list opened from
/// there reads each copy whole, asks before one goes, and closes back to Book Settings.
@MainActor
final class KeptCopiesSheetTests: XCTestCase {
    /// The row as Book Settings shows it for one kept file of five bytes.
    private static var row: String { "Kept Copies, 1, " + ImportProgressWording.size(5) }

    /// The names of what VoiceOver was asked to go to, in order.
    private var asked: [String] = []

    /// A text book with a kept file of five bytes, once called Harbour Pilots.txt, in a library of the test's own.
    private func makeBook(_ label: String) throws -> (world: IntegrationWorld, book: Book, copy: URL) {
        let world = try makeIntegrationWorld(label)
        let source = try makeSandboxDirectory(label + " Source").appendingPathComponent("Harbour Pilots.txt")
        try Data("The pilots board at dawn.\n".utf8).write(to: source)
        let book = try world.importBook(from: source)
        let note = KeptCopyNote(path: "Harbour Pilots.txt", version: "manifest-1")
        return (world, book, try keepFile("early", digit: "a", note: note, in: book.tmbDirectory))
    }

    /// Notes in `asked` where VoiceOver is asked to go from now on, as if it ran and each window were in front: a recorder stands in
    /// for what moves VoiceOver. Gives what ends it.
    private func noteWhatIsAsked() -> @MainActor () -> Void {
        let saved = (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover, VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront)
        let record: VoiceOverLanding.Mover = { [weak self] target, _ in
            self?.asked.append(self?.appName(of: target as AnyObject) ?? "no name")
        }
        (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover) = (record, record)
        VoiceOverLanding.voiceOverRuns = { true }
        VoiceOverLanding.isFront = { _ in true }
        VoiceOverLanding.shared.start()
        return {
            (VoiceOverLanding.mover, VoiceOverLanding.keyboardMover, VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront) = saved
        }
    }

    /// Deletes the copy `label` in `list` by its row's own action and the question's Delete, and waits until the question has closed.
    private func delete(_ label: String, in list: NSView) throws {
        let window = try XCTUnwrap(list.window)
        let actions = accessibilityElements(labelled: label, in: list).first?.accessibilityCustomActions()
        try XCTUnwrap(actions?.first { $0.name == LibraryViewsSettingsWording.deleteAction }, "\(label) has no Delete…").perform()
        XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "No question about \(label)")
        let question = try XCTUnwrap(window.attachedSheet?.contentView)
        let answer = descendants(of: question, as: NSButton.self).first { $0.title == CommonWording.delete }
        try XCTUnwrap(answer, "The question has no Delete").performClick(nil)
        XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "The question stayed")
    }

    /// Whether `view` has a button called `name`.
    private func hasButton(_ name: String, in view: NSView) -> Bool {
        accessibilityElements(labelled: name, in: view).contains { $0.accessibilityRole() == .button }
    }

    /// Book Settings says how many copies there are and how large. A book without any has no such row.
    func testBookSettingsOffersTheCopiesOnlyWhereThereAreSome() throws {
        let (world, book, copy) = try makeBook("Kept Copies Row")
        let sheet = try bookSettingsSheet(of: book, in: world.library, settings: world.settings)
        withHostedView(sheet, until: { self.hasButton(Self.row, in: $0) }) { hosting in
            XCTAssertTrue(hasButton(Self.row, in: hosting), "\(clientElements(in: hosting).compactMap { $0.accessibilityLabel() })")
        }

        try FileManager.default.removeItem(at: copy)
        let without = try bookSettingsSheet(of: book, in: world.library, settings: world.settings)
        withHostedView(without, until: { self.hasButton("Done", in: $0) }) { hosting in
            // Time for the count that would draw the row.
            settleHostedView(hosting)
            settleHostedView(hosting)
            let labels = clientElements(in: hosting).compactMap { $0.accessibilityLabel() }
            XCTAssertFalse(labels.contains { $0.hasPrefix("Kept Copies") }, "\(labels)")
        }
    }

    /// During a slow export the name stays readable, but the menu and the VoiceOver rotor must both stop offering
    /// Delete. The question could otherwise open while the first command is still using the copy.
    func testABusyListHasNoSecondCommandInTheMenuOrTheRotor() throws {
        let label = "Earlier file “Pilot.txt”"
        let delete = VoiceOverAction("Delete…") {}
        for busy in [false, true] {
            let menu = KeptCopiesSheet.row(label, commands: [delete], isWorking: busy)
            try withHostedView(menu, until: { !self.accessibilityElements(labelled: label, in: $0).isEmpty }) { hosting in
                let matches = accessibilityElements(labelled: label, in: hosting)
                XCTAssertEqual(matches.count, 1)
                let row = try XCTUnwrap(matches.first)
                XCTAssertEqual(row.isAccessibilityEnabled(), !busy)
                XCTAssertEqual(row.accessibilityCustomActions().map(\.name), busy ? [] : [delete.name])
            }
        }
    }

    /// What a command came to, or why it failed, is said only once the question or the folder panel before it has
    /// closed. Said at once, as a deletion's was, VoiceOver's landing back in the list cuts it off.
    func testAResultIsSaidOnlyOnceTheQuestionHasClosed() async throws {
        let (world, book, _) = try makeBook("Kept Copies Said Later")
        let model = KeptCopiesModel(book: book, library: world.library)
        await model.reload()
        let row = try XCTUnwrap(model.copies.first)
        let saved = VoiceOverAnnouncer.poster
        defer { VoiceOverAnnouncer.poster = saved }

        // Close the list before an export can be confirmed. A deletion
        // and a refusal must still be heard.
        let screen = SheetConfirmations()
        let commands: [(said: String, owner: SheetConfirmations?, run: @MainActor () async -> String?)] = [
            ("Deleted the copy.", nil, { "Deleted the copy." }),
            (BookExportWording.destinationInLibrary, screen, { await model.export(row, to: TextMouthPaths.root) }),
        ]
        for command in commands {
            var heard: [String] = []
            let spoke = expectation(description: command.said)
            spoke.assertForOverFulfill = false
            VoiceOverAnnouncer.poster = { line, _ in
                heard.append(line.message)
                if heard.count == 1 { spoke.fulfill() }
            }
            let confirm = screen.say
            await KeptCopiesSheet.say(in: model, confirming: confirm) { "Exported" }.value
            let report = command.owner?.say
            screen.close()
            // A folder panel can return after its sheet has closed.
            await KeptCopiesSheet.say(in: model, confirming: confirm) { "Panel returned late" }.value
            let result = KeptCopiesSheet.say(in: model, confirming: report, command.run)
            await result.value
            XCTAssertEqual(heard, [], "Said while the question was still closing")
            await fulfillment(of: [spoke], timeout: 10)
            XCTAssertEqual(heard, [command.said])
        }
    }

    /// The list opens from Book Settings, with its heading and each copy whole in one control, whose actions are the
    /// menu's. Delete asks, and only its answer deletes. The list stays open without a copy, and Done closes it back to
    /// Book Settings, which then offers none.
    func testTheListOpensDeletesOnlyWhenAnsweredAndClosesToBookSettings() throws {
        try TestMachine.skipUnlessGitHubRunner("The list opens on screen")
        let (world, book, copy) = try makeBook("Kept Copies List")
        let label = try XCTUnwrap(PhoneKeptCopy.list(in: book.tmbDirectory).first?.label)
        XCTAssertTrue(label.hasPrefix("Earlier file “Harbour Pilots.txt”, "), label)
        let sheet = try bookSettingsSheet(of: book, in: world.library, settings: world.settings)
        try withHostedView(sheet, until: { self.hasButton(Self.row, in: $0) }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            window.orderFrontRegardless()
            try pressButton(named: Self.row, in: hosting)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "Kept Copies never opened")
            let list = try XCTUnwrap(window.attachedSheet?.contentView)
            XCTAssertTrue(waitUntil(timeout: 10) { !self.accessibilityElements(labelled: label, in: list).isEmpty },
                          "\(clientElements(in: list).compactMap { $0.accessibilityLabel() })")
            let row = try XCTUnwrap(accessibilityElements(labelled: label, in: list).first)
            XCTAssertEqual(row.accessibilityCustomActions().map(\.name), ["Export…", "Delete…"])

            let question = RemovalText.question(RemovalMode.deletePermanently.spokenLabel(label))
            try assertOnlyTheAnswerActs("Delete", to: question, over: list, isDone: { !FileManager.default.fileExists(atPath: copy.path) }) {
                let actions = accessibilityElements(labelled: label, in: list).first?.accessibilityCustomActions()
                let delete = try XCTUnwrap(actions?.first { $0.name == "Delete…" }, "The copy has no Delete…")
                delete.perform()
            }
            XCTAssertTrue(waitUntil(timeout: 10) { self.accessibilityElements(labelled: label, in: list).isEmpty }, "The row stayed")
            XCTAssertNotNil(window.attachedSheet, "The list closed with its last copy")

            try pressButton(named: "Done", in: list)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "Done left the list open")
            XCTAssertTrue(waitUntil(timeout: 10) { !self.hasButton(Self.row, in: hosting) }, "The row stayed without a copy")
            XCTAssertTrue(hasButton(BookSettingsWording.editDetailsButton, in: hosting), "Book Settings closed with the list")
        }
    }

    /// As the list closes, VoiceOver is asked back to the button it was opened from, if it comes back elsewhere, and nothing is
    /// asked as the list opens. Where the last copy went meanwhile, and the button with it, VoiceOver is asked to the voice, where
    /// it lands as Book Settings opens. A recorder stands in for what moves VoiceOver.
    func testVoiceOverGoesBackToTheButtonAsTheListCloses() throws {
        try TestMachine.skipUnlessGitHubRunner("The list opens on screen")
        let end = noteWhatIsAsked()
        defer { end() }

        let (world, book, copy) = try makeBook("Kept Copies Return")
        let label = try XCTUnwrap(PhoneKeptCopy.list(in: book.tmbDirectory).first?.label)
        /// VoiceOver lands on what `view` calls `name`.
        func land(on name: String, in view: NSView) throws {
            XCTAssertFalse(accessibilityElements(labelled: name, in: view).isEmpty, name)
            let element = appElement(called: name, under: view)
            VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(element, name))
        }
        let sheet = try bookSettingsSheet(of: book, in: world.library, settings: world.settings)
        try withHostedView(sheet, until: { self.hasButton(Self.row, in: $0) }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            window.orderFrontRegardless()
            // VoiceOver has landed where Book Settings brings it as it opens.
            XCTAssertTrue(waitUntil(timeout: 10) { VoiceOverLanding.markedElement(in: window) != nil }, "The voice has no mark")
            VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(VoiceOverLanding.markedElement(in: window) as? NSObject))
            for lastCopyGoes in [false, true] {
                asked = []
                try land(on: Self.row, in: hosting)
                try pressButton(named: Self.row, in: hosting)
                XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "Kept Copies never opened")
                let list = try XCTUnwrap(window.attachedSheet?.contentView), listWindow = try XCTUnwrap(list.window)
                XCTAssertTrue(waitUntil(timeout: 10) { !self.accessibilityElements(labelled: label, in: list).isEmpty }, "The copy isn't listed")
                // A previous opening can already have counted a mark on this sheet (Q87).
                XCTAssertTrue(waitUntil(timeout: 10) { VoiceOverLanding.shared.hasRegisteredReturn(afterSheet: listWindow) },
                              "Kept Copies never registered a return to Book Settings")
                try land(on: "Done", in: list)
                XCTAssertEqual(asked, [], "VoiceOver was sent somewhere as the list opened")

                if lastCopyGoes { try FileManager.default.removeItem(at: copy) }
                try pressButton(named: "Done", in: list)
                XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "Done left the list open")
                XCTAssertTrue(waitUntil(timeout: 10) { self.hasButton(Self.row, in: hosting) != lastCopyGoes }, "The button is wrong")
                try land(on: BookSettingsWording.editDetailsButton, in: hosting)
                XCTAssertEqual(asked, [lastCopyGoes ? ReaderViewWording.selectVoiceLabel : Self.row])
            }
        }
    }

    /// After a deletion, once its question has closed, VoiceOver is brought to the next copy, to the one before after the last in the
    /// list, and to Done after the only one. The words about the deletion wait until it is there. Where macOS has brought it there by
    /// itself, as to the next copy here once, nothing is asked (B326).
    func testAfterADeletionVoiceOverGoesToTheNextCopy() throws {
        try TestMachine.skipUnlessGitHubRunner("The question's alert opens on screen")
        let end = noteWhatIsAsked(), poster = VoiceOverAnnouncer.poster
        defer {
            end()
            VoiceOverAnnouncer.poster = poster
        }
        var heard: [String] = []
        VoiceOverAnnouncer.poster = { line, _ in heard.append(line.message) }

        let (world, book, _) = try makeBook("Kept Copies Next")
        for digit in "bcd" {
            _ = try keepFile("early", digit: digit, note: KeptCopyNote(path: "\(digit).txt", version: "manifest-\(digit)"), in: book.tmbDirectory)
        }
        var labels = try PhoneKeptCopy.list(in: book.tmbDirectory).map(\.label)
        XCTAssertEqual(labels.count, 4)
        try withHostedView(KeptCopiesSheet(book: book, library: world.library), size: NSSize(width: 560, height: 360), until: { view in
            labels.allSatisfy { !self.accessibilityElements(labelled: $0, in: view).isEmpty }
        }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            window.orderFrontRegardless()
            for (name, place, comesByItself) in [("first", 0, false), ("middle", 1, true), ("last", 1, false), ("only", 0, false)] {
                let label = labels.remove(at: place)
                let next = labels.isEmpty ? CommonWording.done : labels[min(place, labels.count - 1)]
                (asked, heard) = ([], [])
                try delete(label, in: hosting)
                /// VoiceOver lands on the control called `next`, once the list shows it. SwiftUI makes its elements as a client asks.
                @MainActor func landOnNext() throws {
                    XCTAssertTrue(waitUntil(timeout: 10) { !self.accessibilityElements(labelled: next, in: hosting).isEmpty }, next)
                    let element = appElement(called: next, under: hosting)
                    VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(element, next))
                }
                if comesByItself { try landOnNext() } else { VoiceOverLanding.shared.voiceOverLanded(on: window) }

                XCTAssertTrue(waitUntil(timeout: 10) {
                    self.accessibilityElements(identified: voiceOverFocusID, in: hosting).map { $0.accessibilityLabel() } == [next]
                }, "After the \(name) copy, \(next) isn't VoiceOver's place")
                if !comesByItself {
                    XCTAssertTrue(waitUntil(timeout: 10) { !self.asked.isEmpty }, "VoiceOver was left where it was after the \(name) copy")
                    XCTAssertEqual(heard, [], "The words didn't wait for VoiceOver after the \(name) copy")
                    try landOnNext()
                }
                XCTAssertTrue(waitUntil(timeout: 10) { !heard.isEmpty }, "Nothing was said of the \(name) copy")
                XCTAssertEqual(heard, [LibraryViewsSettingsWording.deleted(name: label)])
                XCTAssertEqual(asked, comesByItself ? [] : [next], "The \(name) copy")
            }
        }
    }

    /// A list that closes right after a deletion, before VoiceOver has gone on, leaves the words to be said: the copy is gone (B326).
    func testADeletionIsToldThoughTheListCloses() throws {
        try TestMachine.skipUnlessGitHubRunner("The question's alert opens on screen")
        let poster = VoiceOverAnnouncer.poster
        defer { VoiceOverAnnouncer.poster = poster }
        var heard: [String] = []
        VoiceOverAnnouncer.poster = { line, _ in heard.append(line.message) }

        let (world, book, copy) = try makeBook("Kept Copies Closed")
        let label = try XCTUnwrap(PhoneKeptCopy.list(in: book.tmbDirectory).first?.label)
        let sheet = try bookSettingsSheet(of: book, in: world.library, settings: world.settings)
        try withHostedView(sheet, until: { self.hasButton(Self.row, in: $0) }) { hosting in
            let window = try XCTUnwrap(hosting.window)
            window.orderFrontRegardless()
            try pressButton(named: Self.row, in: hosting)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "Kept Copies never opened")
            let list = try XCTUnwrap(window.attachedSheet?.contentView)
            XCTAssertTrue(waitUntil(timeout: 10) { !self.accessibilityElements(labelled: label, in: list).isEmpty }, "The copy isn't listed")
            try delete(label, in: list)
            XCTAssertTrue(waitUntil(timeout: 10) { !FileManager.default.fileExists(atPath: copy.path) }, "The copy stayed")
            // Done can't be pressed while the list still works on the deletion.
            XCTAssertTrue(waitUntil(timeout: 10) {
                self.accessibilityElements(labelled: CommonWording.done, in: list).first?.isAccessibilityEnabled() == true
            }, "Done stayed dimmed")
            try pressButton(named: CommonWording.done, in: list)
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "Done left the list open")
            XCTAssertTrue(waitUntil(timeout: 10) { !heard.isEmpty }, "The deletion was never told")
            XCTAssertEqual(heard, [LibraryViewsSettingsWording.deleted(name: label)])
        }
    }

    /// What Start Over in Edit Audio put aside is in the list too, each row with the commands it can take (FR127). Put Back and
    /// Delete ask, and only their answers act. While Edit Audio has the edits, their sound can't be deleted, and its row says so.
    /// Play is never pressed here: the list's player is the app's.
    func testWhatStartOverPutAsideIsPutBackAndDeletedOnlyWhenAnswered() throws {
        try TestMachine.skipUnlessGitHubRunner("The questions' alerts open on screen")
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), package = fixture.package, file = fixture.book.fileInPackage
        let recorded = Date(timeIntervalSince1970: 1_790_000_000)
        let take = try fixture.recordTake("a correction", at: recorded), recording = package.appendingPathComponent(take)
        try FileManager.default.removeItem(at: recording)
        try AudioTestFixtures.writeIdentityRamp(to: recording, frames: Int(AudioEditorTestBook.rate), sampleRate: AudioEditorTestBook.rate)
        try fixture.startOver()
        let kept = package.appendingPathComponent(AudioEditPackage.setAsideCopy(ofTake: take))
        // Once the history is gone the row uses the file's own date.
        // Don't depend on the recording and the copy finishing in one second.
        try FileManager.default.setAttributes([.modificationDate: recorded], ofItemAtPath: kept.path)
        let edits = "Audio edits", sound = "Recorded or pasted sound"

        /// Whether Edit Audio has edits of the book now.
        func editorHasEdits() -> Bool {
            guard case .found(let history, _) = AudioEditHistoryStore.read(fromPackage: package, bookFile: file) else { return false }
            return history.list(for: file)?.hasEdits == true
        }
        /// The row in `list` of the copy called `name`; nil where there is none.
        func row(_ name: String, in list: NSView) -> ClientControl? {
            clientElements(in: list).first { $0.accessibilityLabel()?.hasPrefix(name + ", ") == true }
        }
        /// Chooses `command` of the copy called `name`.
        func choose(_ command: String, of name: String, in list: NSView) throws {
            let action = row(name, in: list)?.accessibilityCustomActions().first { $0.name == command }
            try XCTUnwrap(action, "\(name) has no \(command)").perform()
        }

        let sheet = KeptCopiesSheet(book: fixture.book, library: fixture.library)
        try withHostedView(sheet, size: NSSize(width: 560, height: 360), until: { row(sound, in: $0) != nil }) { hosting in
            /// Waits until the copy called `name` has just `commands`, and gives its row's label.
            @MainActor func label(of name: String, offering commands: [String]) throws -> String {
                var offered: [String]?
                XCTAssertTrue(waitUntil(timeout: 10) {
                    offered = row(name, in: hosting)?.accessibilityCustomActions().map(\.name)
                    return offered == commands
                }, "\(name) offers \(offered ?? [])")
                return try XCTUnwrap(row(name, in: hosting)?.accessibilityLabel())
            }
            let editsLabel = try label(of: edits, offering: ["Play", "Export…", "Put Back…", "Delete…"])
            let held = try label(of: sound, offering: ["Play", "Export…"])
            let reason = ". It can't be deleted while a kept copy of audio edits may need it."
            XCTAssertTrue(held.hasSuffix(reason), held)
            let soundLabel = String(held.dropLast(reason.count))

            try assertOnlyTheAnswerActs("Put Back", to: editsLabel, over: hosting, isDone: { editorHasEdits() }) {
                try choose("Put Back…", of: edits, in: hosting)
            }
            XCTAssertEqual(
                try label(of: sound, offering: ["Play", "Export…"]),
                soundLabel + ". It can't be deleted, because edits in Edit Audio still use it."
            )

            // Without those edits the sound can go. The list looks again once a command is done.
            try fixture.changeEdits { $0 = AudioEditList(audioFile: $0.audioFile) }
            try delete(editsLabel, in: hosting)
            XCTAssertEqual(try label(of: sound, offering: ["Play", "Export…", "Delete…"]), soundLabel)
            XCTAssertNil(row(edits, in: hosting), "The deleted edits are still listed")
            XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path), "The sound went with the edits")

            let question = RemovalText.question(RemovalMode.deletePermanently.spokenLabel(soundLabel))
            try assertOnlyTheAnswerActs("Delete", to: question, over: hosting, isDone: { !FileManager.default.fileExists(atPath: kept.path) }) {
                try choose("Delete…", of: sound, in: hosting)
            }
            XCTAssertTrue(waitUntil(timeout: 10) { row(sound, in: hosting) == nil }, "The row stayed")
        }
    }

    /// Put Back on the Mac makes the copy the book's text again and keeps the text it replaced.
    func testPutBackKeepsTheTextItReplaces() async throws {
        let (world, book, _) = try makeBook("Kept Copies Put Back")
        let content = MarkdownCacheService.cacheURL(for: book)
        let current = try String(contentsOf: content, encoding: .utf8)
        let earlier = current + "\nThe tide turned.\n"
        _ = try XCTUnwrap(BookTextEditSessions.keepCopy(of: content, bytes: Data(earlier.utf8)))
        let model = KeptCopiesModel(book: book, library: world.library)
        await model.reload()
        let copy = try XCTUnwrap(model.copies.first { $0.kind == .text })
        XCTAssertTrue(model.canPutBack(copy))
        let said = await model.carryOut(.init(copy: copy, isDeleting: false))
        XCTAssertEqual(said, BookTextEditWording.updated, model.problem ?? "")
        XCTAssertEqual(try String(contentsOf: content, encoding: .utf8), earlier)
        let texts = try PhoneKeptCopy.list(in: book.tmbDirectory).filter { $0.kind == .text }
        XCTAssertTrue(try texts.contains { try $0.text(in: book.tmbDirectory) == current }, "The replaced text wasn't kept")
    }

    /// An export goes to the folder chosen under the file's old name, never into TextMouth's own folder. What can't be
    /// done is told, and leaves the copy as it was.
    func testAnExportIsNamedAsTheFileWasAndRefusesTextMouthsOwnFolder() async throws {
        let (world, book, copy) = try makeBook("Kept Copies Export")
        let model = KeptCopiesModel(book: book, library: world.library)
        await model.reload()
        let row = try XCTUnwrap(model.copies.first)

        let refused = await model.export(row, to: TextMouthPaths.root)
        XCTAssertNil(refused)
        XCTAssertEqual(model.problem, BookExportWording.destinationInLibrary)

        let folder = try makeSandboxDirectory("Kept Copies Export Target")
        let said = await model.export(row, to: folder)
        XCTAssertNotNil(said, model.problem ?? "")
        XCTAssertNil(model.problem)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Harbour Pilots.txt")), Data("early".utf8))

        // The file is another one by now, so the row's offer no longer holds.
        try Data("other".utf8).write(to: copy, options: .atomic)
        let failed = await model.carryOut(.init(copy: row, isDeleting: true))
        XCTAssertNil(failed)
        XCTAssertEqual(model.problem, KeptCopyWording.unavailable)
        XCTAssertEqual(try Data(contentsOf: copy), Data("other".utf8))
    }
}
