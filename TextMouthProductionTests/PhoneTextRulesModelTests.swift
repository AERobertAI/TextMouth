import Foundation
import os
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The iPhone's text rules (DR32), as far as plain types reach: the Text
/// section and its row in Settings; a rule added, changed, switched off,
/// moved, and deleted, and the file it is saved in; the editor's checks; what
/// a row says; Reset to Defaults' question and count; the reader's speech
/// applying a rule added here; Import Rules… and Export Rules… with the Mac's
/// counts, the 5000-rule and 8 MB limits, and the file name first offered;
/// the refusal of a lexicon added as a book; the Repeated Symbols
/// threshold's steps; where VoiceOver goes after a delete and when the words
/// after a closed sheet are said; and that the rules file is outside what
/// sync carries.
///
/// The class runs in the Mac's bundle and the iPhone's. Every service is a
/// test's own, saving to the hosted test root's rules file, which each test
/// that saves puts back. Nothing here reaches the network, plays sound, or
/// opens a file dialog: the system's picker and exporter are stood in for by
/// the results they would give.
@MainActor
final class PhoneTextRulesModelTests: XCTestCase {

    // MARK: - Fixtures

    /// A lexicon's XML around `lexemes`.
    private func lexiconXML(_ lexemes: String) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <lexicon version="1.0" xmlns="http://www.w3.org/2005/01/pronunciation-lexicon" alphabet="ipa" xml:lang="en">
        \(lexemes)
        </lexicon>
        """.utf8)
    }

    /// A new, empty folder under the temporary directory, removed when the
    /// test ends.
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhoneTextRules-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// Three rules by name, so no test reads a list by a number.
    private struct ThreeRules {
        /// A named plain rule that matches a whole word.
        let doctor = SubstitutionRule(name: "Dr.", pattern: "Dr.", replacement: "Doctor", wholeWord: true)
        /// A plain rule with no name, switched off.
        let saint = SubstitutionRule(pattern: "St.", replacement: "Saint", isEnabled: false)
        /// A named regular expression that skips what it matches.
        let notes = SubstitutionRule(name: "Notes", pattern: "\\[\\d+\\]", replacement: "", isRegex: true)

        /// The three, in the order they apply.
        var all: [SubstitutionRule] { [doctor, saint, notes] }
    }

    /// The three fixture rules.
    private func threeRules() -> ThreeRules {
        ThreeRules()
    }

    /// A number a test keeps on the main actor, for a binding to read and set.
    @MainActor
    private final class Remembered {
        var value: Int
        init(_ value: Int) { self.value = value }
    }

    // MARK: - The Section and Its Row

    /// Text follows Punctuation Pauses, the other setting of how text is
    /// prepared for the voice, under the Mac's tab's name.
    func testTheTextSectionFollowsPunctuationPauses() throws {
        let sections = PhoneSettingsSection.allCases
        let pauses = try XCTUnwrap(sections.firstIndex(of: .punctuationPauses))
        // Read as a slice, so a list cut short fails here and never traps.
        XCTAssertEqual(Array(sections.dropFirst(pauses).prefix(3)), [.punctuationPauses, .text, .endOfBook])
        XCTAssertEqual(PhoneSettingsSection.text.title, "Text")
    }

    /// The row says how many rules there are and how many are on, in the
    /// Mac's footer's words, and its hint says what it opens.
    func testTheRowCountsTheRulesAndSaysWhatItOpens() {
        XCTAssertEqual(PhoneTextRulesModel.summary(of: TextSubstitutionService(rules: threeRules().all)), "3 rules (2 enabled)")
        XCTAssertEqual(
            PhoneTextRulesModel.summary(of: TextSubstitutionService(rules: [SubstitutionRule(pattern: "a")])),
            "1 rule (1 enabled)"
        )
        XCTAssertEqual(PhoneTextRulesModel.summary(of: TextSubstitutionService(rules: [])), "0 rules (0 enabled)")
        XCTAssertEqual(PhoneSettingsWording.textRowHint, "Text rules, repeated symbols, and pronunciation lexicons")
        XCTAssertEqual(PhoneSettingsWording.textRulesHeading, "Rules")
    }

    // MARK: - The Rules

    /// A rule is added at the end, changed in place, switched off, moved one
    /// step, and deleted, and each step is saved in the rules file in full.
    func testARuleIsAddedChangedSwitchedOffMovedAndDeleted() throws {
        let sandbox = try SubstitutionFileSandbox.capture()
        defer { sandbox.restore() }
        let service = TextSubstitutionService(rules: threeRules().all)

        var added = SubstitutionRule(name: "Versus", pattern: "vs.", replacement: "versus")
        service.addRule(added)
        XCTAssertEqual(service.rules.map(\.pattern), ["Dr.", "St.", "\\[\\d+\\]", "vs."])
        XCTAssertEqual(try sandbox.savedRules(), service.rules)

        added.replacement = "against"
        added.caseSensitive = true
        service.updateRule(added)
        XCTAssertEqual(service.rules.last, added)
        XCTAssertEqual(service.rules.count, 4, "a change adds no rule")
        XCTAssertEqual(try sandbox.savedRules(), service.rules)

        service.toggleRule(id: added.id)
        XCTAssertEqual(service.rules.last?.isEnabled, false)
        XCTAssertEqual(PhoneTextRulesModel.summary(of: service), "4 rules (2 enabled)")
        XCTAssertEqual(try sandbox.savedRules(), service.rules)

        XCTAssertEqual(service.moveRule(id: added.id, direction: .up), 2)
        XCTAssertEqual(service.rules.map(\.pattern), ["Dr.", "St.", "vs.", "\\[\\d+\\]"])
        let first = try XCTUnwrap(service.rules.first)
        XCTAssertNil(service.moveRule(id: first.id, direction: .up), "the first rule has nowhere to go")
        XCTAssertEqual(try sandbox.savedRules(), service.rules)

        service.removeRule(id: added.id)
        XCTAssertEqual(service.rules.map(\.pattern), ["Dr.", "St.", "\\[\\d+\\]"])
        XCTAssertEqual(try sandbox.savedRules(), service.rules)
    }

    /// Turning a rule off or on from its row saves the change and gives the
    /// rule's name and its new state to say; a rule the list no longer holds
    /// changes nothing and says nothing.
    func testTurningARuleOffOrOnSaysItsNewState() throws {
        let sandbox = try SubstitutionFileSandbox.capture()
        defer { sandbox.restore() }
        let rules = threeRules()
        let service = TextSubstitutionService(rules: rules.all)

        XCTAssertEqual(PhoneTextRulesModel.toggle(rules.doctor, in: service), "Dr., Off")
        XCTAssertEqual(service.rules.first?.isEnabled, false)
        XCTAssertEqual(try sandbox.savedRules(), service.rules)
        XCTAssertEqual(PhoneTextRulesModel.toggle(rules.doctor, in: service), "Dr., On")
        XCTAssertEqual(PhoneTextRulesModel.toggle(rules.saint, in: service), "St., On")

        let before = service.rules
        XCTAssertNil(PhoneTextRulesModel.toggle(SubstitutionRule(pattern: "gone"), in: service))
        XCTAssertEqual(service.rules, before)
    }

    /// The editor's checks, the Mac's own: no pattern cannot be saved and
    /// says nothing; a broken regular expression cannot be saved and says
    /// why; plain text is never broken; and Match whole word only is offered
    /// for a plain pattern of one word alone. The replacement's hint names
    /// the dollar sign in words.
    func testTheEditorsChecks() {
        let empty = SubstitutionRule(pattern: "")
        XCTAssertFalse(empty.canBeSaved)
        XCTAssertNil(empty.patternError)

        let broken = SubstitutionRule(pattern: "(", isRegex: true)
        XCTAssertFalse(broken.canBeSaved)
        XCTAssertEqual(broken.patternError?.hasPrefix("Invalid regex: "), true, broken.patternError ?? "no error")
        XCTAssertEqual(
            SubstitutionsWording.patternErrorLabel("Invalid regex: x"), "Pattern error: Invalid regex: x"
        )

        let plainParenthesis = SubstitutionRule(pattern: "(")
        XCTAssertTrue(plainParenthesis.canBeSaved)
        XCTAssertNil(plainParenthesis.patternError)

        let expression = SubstitutionRule(pattern: "\\bMr\\.", replacement: "Mister", isRegex: true)
        XCTAssertTrue(expression.canBeSaved)
        XCTAssertNil(expression.patternError)

        XCTAssertTrue(SubstitutionRule(pattern: "Dr.").offersWholeWord)
        XCTAssertTrue(empty.offersWholeWord)
        XCTAssertFalse(SubstitutionRule(pattern: "New York").offersWholeWord)
        XCTAssertFalse(expression.offersWholeWord)

        XCTAssertEqual(
            SubstitutionsWording.replacementHint,
            "In a regular expression, a dollar sign and a group's number, as in $1 or $2, put back what that group matched."
        )
        XCTAssertEqual(SubstitutionsWording.editorTitle(isNew: true), "Add Substitution Rule")
        XCTAssertEqual(SubstitutionsWording.editorTitle(isNew: false), "Edit Substitution Rule")
    }

    /// The editor's Test button shows what the one rule makes of the text,
    /// with a regular expression's group put back by `$1`.
    func testTheEditorsTestAppliesTheOneRule() {
        XCTAssertEqual(
            SubstitutionRuleEditorView.testResult(
                of: SubstitutionRule(pattern: "(\\d+)%", replacement: "$1 percent", isRegex: true), on: "Up 12% today"
            ),
            "Up 12 percent today"
        )
    }

    /// A row's label says the whole rule: its name, its pattern, its
    /// replacement or that it skips, and each matching option in force. The
    /// words shown under the name are the same, less the name. The row's
    /// actions are the commands that can act where the rule stands.
    func testARowSaysTheWholeRuleAndOffersWhatCanAct() {
        let rules = threeRules()
        XCTAssertEqual(rules.doctor.accessibilitySummary, "Dr., Pattern: Dr., Replace with: Doctor, Whole word only")
        XCTAssertEqual(rules.doctor.summaryDetails, ["Pattern: Dr.", "Replace with: Doctor", "Whole word only"])
        XCTAssertEqual(rules.saint.accessibilitySummary, "Pattern: St., Replace with: Saint")
        XCTAssertEqual(rules.saint.displayName, "St.", "a rule with no name is called by its pattern")
        XCTAssertEqual(rules.notes.accessibilitySummary, "Notes, Pattern: \\[\\d+\\], Action: skip, Regular expression")
        for rule in rules.all {
            XCTAssertEqual(
                rule.accessibilitySummary,
                SentenceWording.commaJoined((rule.trimmedName.isEmpty ? [] : [rule.trimmedName]) + rule.summaryDetails)
            )
        }

        // The row's value says whether the rule is on, and its first action turns it off or on.
        XCTAssertEqual(SubstitutionsWording.stateValue(isOn: true), "On")
        XCTAssertEqual(SubstitutionsWording.stateValue(isOn: false), "Off")
        XCTAssertEqual(PhoneTextRulesModel.toggleTitle(for: rules.doctor), "Disable")
        XCTAssertEqual(PhoneTextRulesModel.toggleTitle(for: rules.saint), "Enable")

        XCTAssertEqual(SubstitutionRuleCommand.available(at: 0, of: 3).map(\.title), ["Edit", "Move Down", "Delete"])
        XCTAssertEqual(SubstitutionRuleCommand.available(at: 1, of: 3).map(\.title), ["Edit", "Move Up", "Move Down", "Delete"])
        XCTAssertEqual(SubstitutionRuleCommand.available(at: 2, of: 3).map(\.title), ["Edit", "Move Up", "Delete"])
        XCTAssertEqual(SubstitutionRuleCommand.available(at: 0, of: 1).map(\.title), ["Edit", "Delete"])
    }

    // MARK: - Delete, and the Words After Focus Returns

    /// Deleting a rule removes it and saves, sends VoiceOver to the rule
    /// after it, else the one before it, else (nil) Add Rule, and keeps the
    /// Mac's words back to say once focus is there: nothing is posted as
    /// the row goes. A rule the list no longer holds changes nothing.
    func testDeletingARuleSendsFocusToItsNeighborAndKeepsTheWords() throws {
        let sandbox = try SubstitutionFileSandbox.capture()
        defer { sandbox.restore() }
        let rules = threeRules()
        let service = TextSubstitutionService(rules: rules.all)

        var middle: PhoneTextRulesModel.Deletion?
        let posted = VoiceOverAnnouncer.collectingAnnouncements {
            middle = PhoneTextRulesModel.delete(rules.saint, from: service)
        }
        XCTAssertEqual(middle, PhoneTextRulesModel.Deletion(focus: rules.notes.id, words: ["St. deleted"]))
        XCTAssertEqual(posted, [], "the delete's words wait for focus to land")
        XCTAssertEqual(service.rules, [rules.doctor, rules.notes])
        XCTAssertEqual(try sandbox.savedRules(), service.rules)

        // The last rule has none after it: the one before it.
        XCTAssertEqual(
            PhoneTextRulesModel.delete(rules.notes, from: service),
            PhoneTextRulesModel.Deletion(focus: rules.doctor.id, words: ["Notes deleted"])
        )
        // The only rule: no rule is left, so focus goes to Add Rule.
        XCTAssertEqual(
            PhoneTextRulesModel.delete(rules.doctor, from: service),
            PhoneTextRulesModel.Deletion(focus: nil, words: ["Dr. deleted"])
        )
        XCTAssertTrue(service.rules.isEmpty)
        XCTAssertNil(PhoneTextRulesModel.delete(rules.doctor, from: service), "a rule already gone")
    }

    /// The words that follow a closed sheet, question, or deleted row wait
    /// for the close, then go as one announcement queued behind VoiceOver's
    /// own speech (low priority), so its reading of the control focus came
    /// back to never cuts them off. Nothing is said when there are no words.
    func testWordsAfterAReturnWaitForTheCloseAndAreQueued() {
        let previous = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = previous }

        // The wait's work, kept instead of run: the close has not happened yet.
        var waiting: [@MainActor () -> Void] = []
        let beforeTheClose = VoiceOverAnnouncer.collectingAnnouncements {
            PhoneTextRulesModel.sayOnceFocusIsBack(["16 rules (16 enabled)"]) { waiting.append($0) }
        }
        XCTAssertEqual(beforeTheClose, [], "the words wait for the sheet to close")
        XCTAssertEqual(waiting.count, 1)

        let afterTheClose = VoiceOverAnnouncer.collectingAnnouncements {
            waiting.forEach { $0() }
        }
        XCTAssertEqual(afterTheClose, [VoiceOverAnnouncement(message: "16 rules (16 enabled)", priority: .low)])

        let nothing = VoiceOverAnnouncer.collectingAnnouncements {
            PhoneTextRulesModel.sayOnceFocusIsBack([]) { $0() }
        }
        XCTAssertEqual(nothing, [])
    }

    /// Gives the test control of completion and interruption while both
    /// waits run immediately. No words reach VoiceOver.
    private func capturingResults(_ work: (_ finish: (Bool) -> Void) -> Void) -> [VoiceOverAnnouncement] {
        let previous = PhoneAnnouncer.schedule
        let original = VoiceOverAnnouncer.results
        defer {
            PhoneAnnouncer.schedule = previous
            VoiceOverAnnouncer.results = original
        }
        var finish: (@MainActor (Bool) -> Void)?
        PhoneAnnouncer.schedule = { _, work in work() }
        VoiceOverAnnouncer.results = AnnouncementResults(
            reports: { true }, playing: { false },
            wait: { _, done in finish = done; return true },
            settle: { $0() }
        )
        return VoiceOverAnnouncer.collectingAnnouncements { work { finish?($0) } }
    }

    /// A confirmation belongs to one visit to a screen, including a
    /// retry. A failure or removal still matters after leaving (B320).
    func testClosingCancelsOnlyThatVisitsConfirmations() {
        let screen = SheetConfirmations()
        let posts = capturingResults { finish in
            var waiting: [@MainActor () -> Void] = []
            PhoneTextRulesModel.sayOnceFocusIsBack(["Reset"], confirmingIn: screen) { waiting.append($0) }
            PhoneTextRulesModel.sayOnceFocusIsBack(["Failed"]) { waiting.append($0) }
            PhoneTextRulesModel.sayOnceFocusIsBack(["Deleted"]) { waiting.append($0) }
            screen.close()
            waiting.forEach { $0() }
            finish(true)
            finish(true)

            // A new visit may speak. Leaving before a retry ends it.
            PhoneTextRulesModel.sayOnceFocusIsBack(["Saved"], confirmingIn: screen) { $0() }
            screen.close()
            finish(false)
        }
        XCTAssertEqual(posts.map(\.message), ["Failed", "Deleted", "Saved"])
    }

    /// While an earlier result speaks, the listener leaves the sheet,
    /// returns and makes the same change. The old visit's pending words
    /// cannot stand in for the new one's, even after an interruption.
    func testAnOldVisitCannotSilenceTheSameConfirmationOnReturn() {
        for interrupted in [false, true] {
            let screen = SheetConfirmations()
            let posts = capturingResults { finish in
                if !interrupted { PhoneTextRulesModel.sayOnceFocusIsBack(["First"]) { $0() } }
                for _ in 0..<2 {
                    PhoneTextRulesModel.sayOnceFocusIsBack(["Reset"], confirmingIn: screen) { $0() }
                    screen.close()
                }
                PhoneTextRulesModel.sayOnceFocusIsBack(["Reset"], confirmingIn: screen) { $0() }
                finish(!interrupted)
                finish(true)
            }
            XCTAssertEqual(posts.map(\.message), [interrupted ? "Reset" : "First", "Reset"])
        }
    }

    /// An import waits through a covered screen. Its result is still
    /// pending even when its owner cannot post it at this instant.
    func testAWaitingImportStillOwnsItsWords() {
        var ready = false
        var duplicateEnded = false
        let posts = capturingResults { finish in
            let results = VoiceOverAnnouncer.results
            results.say("First")
            results.say("Imported", isCurrent: { ready }, hold: { _ in XCTFail("Released before the import was ready") })
            results.say("Imported", finished: { duplicateEnded = true })
            XCTAssertTrue(duplicateEnded, "An import waiting for its screen accepted a duplicate")
            ready = true
            finish(true)
            finish(true)
        }
        XCTAssertEqual(posts.map(\.message), ["First", "Imported"])
    }

    /// A count belongs to the rules that are there. Recheck it before
    /// the first post and after an interruption, even on a braille display.
    func testAnEarlierCountCannotReturnAfterAnotherEdit() throws {
        let sandbox = try SubstitutionFileSandbox.capture()
        defer { sandbox.restore() }
        let service = TextSubstitutionService(rules: [])
        let count = PhoneTextRulesModel.summary(of: service)
        let posts = capturingResults { finish in
            PhoneTextRulesModel.sayOnceFocusIsBack([count], service: service) { $0() }
            finish(false)
            service.addRule(SubstitutionRule(pattern: "abc"))
            finish(false)
            PhoneTextRulesModel.sayOnceFocusIsBack([count], service: service) { $0() }
        }
        XCTAssertEqual(posts.map(\.message), [count, count])
    }

    // MARK: - Where the Rules Are Kept

    /// The sync carries the rules, one by one (FR117, `SyncRules`), and never
    /// their file, which is this device's own: it is in the data directory
    /// itself, outside the folder of this device's sync files, and outside
    /// the library folder. On the iPhone the data directory is in Application
    /// Support, which the Files app and iCloud Drive never show.
    func testTheRulesFileIsOutsideWhatSyncCarries() {
        let rules = TextMouthPaths.substitutionsFile.standardizedFileURL
        XCTAssertEqual(rules.deletingLastPathComponent().path, TextMouthPaths.root.standardizedFileURL.path)
        for folder in [TextMouthPaths.syncDir, TextMouthPaths.libraryDir] {
            XCTAssertFalse(
                rules.path.hasPrefix(folder.standardizedFileURL.path + "/"),
                "the rules file is inside \(folder.lastPathComponent)"
            )
        }
        #if os(iOS)
        let home = URL(fileURLWithPath: "/Users/reader", isDirectory: true)
        XCTAssertEqual(TextMouthPaths.defaultRoot(in: home).path, "/Users/reader/Library/Application Support/.TextMouth")
        #endif
    }

    // MARK: - Reset to Defaults

    /// Reset asks with the Mac's question, naming how many rules it replaces
    /// and with how many, then replaces them and gives the new count to say.
    func testResetAsksWithTheCountsAndSaysTheNewCount() throws {
        let sandbox = try SubstitutionFileSandbox.capture()
        defer { sandbox.restore() }
        let service = TextSubstitutionService(rules: threeRules().all)
        let defaults = TextSubstitutionService.defaultRules.count

        XCTAssertEqual(SubstitutionsSettingsView.resetConfirmationTitle, "Reset Text Rules to Defaults?")
        XCTAssertEqual(
            SubstitutionsSettingsView.resetConfirmationMessage(ruleCount: service.rules.count, defaultCount: defaults),
            "The 3 rules in the list will be replaced by TextMouth's \(defaults) default rules. Rules you added or changed will be lost."
        )

        let said = PhoneTextRulesModel.resetToDefaults(service)
        XCTAssertEqual(service.rules, TextSubstitutionService.defaultRules)
        XCTAssertEqual(said, "\(defaults) rules (\(defaults) enabled)")
        XCTAssertEqual(try sandbox.savedRules(), TextSubstitutionService.defaultRules)
    }

    // MARK: - Speech

    /// A rule added here is in what the reader hands speech preparation, and
    /// changes the text spoken; switched off, or with the rules switched off
    /// altogether, it changes nothing.
    func testSpeechAppliesARuleAddedHere() throws {
        let sandbox = try SubstitutionFileSandbox.capture()
        defer { sandbox.restore() }
        let preferences = makeSandboxedPreferences("phone-text-rules-speech")
        let service = TextSubstitutionService(rules: [])
        let sentence = "Dr. Okafor met XDr.X at noon."

        /// What speech preparation makes of the sentence with the rules in force.
        func spoken() -> String {
            SpeechPreparationSettings.current(substitutions: service, defaults: preferences)
                .substitutions.transform(sentence).modifiedText
        }
        XCTAssertEqual(spoken(), sentence)

        let rule = SubstitutionRule(pattern: "Dr.", replacement: "Doctor", wholeWord: true)
        service.addRule(rule)
        XCTAssertEqual(spoken(), "Doctor Okafor met XDr.X at noon.")

        service.toggleRule(id: rule.id)
        XCTAssertEqual(spoken(), sentence)

        service.toggleRule(id: rule.id)
        service.isEnabled = false
        XCTAssertEqual(spoken(), sentence)
        XCTAssertEqual(service.substitutionPass, .none)
    }

    // MARK: - Import Rules…

    /// A lexicon file picked in Files is read the phone's own way, its rules
    /// are added after the others, and the Mac's alert says how many.
    func testAPickedLexiconAddsItsRulesAndSaysHowMany() async throws {
        let sandbox = try SubstitutionFileSandbox.capture()
        defer { sandbox.restore() }
        let service = TextSubstitutionService(rules: [SubstitutionRule(pattern: "a", replacement: "b")])
        let file = try makeFolder().appendingPathComponent("names.pls")
        try lexiconXML("""
        <lexeme><grapheme>a</grapheme><alias>b</alias></lexeme>
        <lexeme><grapheme>W3C</grapheme><alias>World Wide Web Consortium</alias></lexeme>
        <lexeme><grapheme>c</grapheme><phoneme>d</phoneme></lexeme>
        """).write(to: file)

        let outcome = await PhoneTextRulesModel.importPicked(.success([file]), into: service)

        XCTAssertEqual(outcome?.title, "Rules Imported")
        XCTAssertEqual(
            outcome?.message,
            "Added 1 rule from “names.pls”. 1 rule was already in your rules. "
                + "1 entry gives only a phonetic spelling, so it was set aside."
        )
        XCTAssertEqual(service.rules.map(\.pattern), ["a", "W3C"])
        XCTAssertEqual(service.transform("The w3c met.").modifiedText, "The World Wide Web Consortium met.")
        XCTAssertEqual(try sandbox.savedRules(), service.rules)
    }

    /// Nothing picked, and a picker closed without a choice, say nothing; a
    /// picker that failed says so in the system's words. No rule changes.
    func testNothingPickedSaysNothingAndAFailedPickerSaysWhy() async {
        let service = TextSubstitutionService(rules: threeRules().all)
        let before = service.rules

        let none = await PhoneTextRulesModel.importPicked(.success([]), into: service)
        XCTAssertNil(none)
        let cancelled = await PhoneTextRulesModel.importPicked(.failure(CocoaError(.userCancelled)), into: service)
        XCTAssertNil(cancelled)

        let failure = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileReadNoPermission.rawValue, userInfo: [
            NSLocalizedDescriptionKey: "The picker could not open.",
        ])
        let failed = await PhoneTextRulesModel.importPicked(.failure(failure), into: service)
        XCTAssertEqual(failed, LexiconFileOutcome(title: "Import Failed", message: "The picker could not open."))
        XCTAssertEqual(service.rules, before)
    }

    /// A file that is no lexicon, and one that could not be read, change no
    /// rule and say why in the Mac's words.
    func testBadFilesChangeNothingAndSayWhy() async throws {
        let service = TextSubstitutionService(rules: threeRules().all)
        let before = service.rules
        let folder = try makeFolder()

        let text = folder.appendingPathComponent("a.pls")
        try Data("plain".utf8).write(to: text)
        let notXML = await PhoneTextRulesModel.importPicked(.success([text]), into: service)
        XCTAssertEqual(notXML, LexiconFileOutcome(title: "Import Failed", message: "“a.pls” is not a complete, valid XML file."))

        let html = folder.appendingPathComponent("b.xml")
        let other = await PhoneTextRulesModel.importPicked(.success([html]), into: service) { _ in Data("<html/>".utf8) }
        XCTAssertEqual(other?.message, "“b.xml” is an XML file, but not a pronunciation lexicon.")

        let missing = folder.appendingPathComponent("missing.pls")
        let unread = await PhoneTextRulesModel.importPicked(.success([missing]), into: service) { _ in
            throw CocoaError(.fileReadNoSuchFile)
        }
        XCTAssertEqual(unread, LexiconFileOutcome(title: "Import Failed", message: "TextMouth could not read “missing.pls”."))
        XCTAssertEqual(service.rules, before)
    }

    /// One import adds at most 5000 rules, and says how many entries were
    /// left unread, as on the Mac.
    func testAnImportStopsAtFiveThousandRules() async throws {
        let sandbox = try SubstitutionFileSandbox.capture()
        defer { sandbox.restore() }
        XCTAssertEqual(PronunciationLexicon.ruleLimit, 5_000)
        let service = TextSubstitutionService(rules: [])
        let lexemes = (0..<5_003).map { "<lexeme><grapheme>w\($0)</grapheme><alias>a</alias></lexeme>" }.joined()
        let bytes = lexiconXML(lexemes)
        let file = try makeFolder().appendingPathComponent("big.pls")

        let outcome = await PhoneTextRulesModel.importPicked(.success([file]), into: service) { _ in bytes }

        XCTAssertEqual(service.rules.count, 5_000)
        XCTAssertEqual(outcome?.title, "Rules Imported")
        XCTAssertEqual(
            outcome?.message,
            PronunciationLexiconWording.imported(fileName: "big.pls", added: 5_000, alreadyPresent: 0, setAside: 0, unread: 3)
        )
        XCTAssertEqual(outcome?.message.contains("3 entries were not read, because a lexicon adds at most"), true)
    }

    /// A lexicon larger than 8 MB is refused, unread where its size is known
    /// (a file on disk), and unparsed where only its bytes are.
    func testALexiconOverEightMegabytesIsRefused() async throws {
        XCTAssertEqual(PronunciationLexicon.byteLimit, 8 * 1024 * 1024)
        let service = TextSubstitutionService(rules: [])
        let tooMany = Data(count: PronunciationLexicon.byteLimit + 1)
        let file = try makeFolder().appendingPathComponent("huge.pls")
        try tooMany.write(to: file)
        let refusal = LexiconFileOutcome(title: "Import Failed", message: "“huge.pls” is too large to read.")

        let onDisk = await PhoneTextRulesModel.importPicked(.success([file]), into: service)
        XCTAssertEqual(onDisk, refusal)
        XCTAssertThrowsError(try PronunciationLexicon.bytes(of: file)) {
            XCTAssertEqual($0 as? PronunciationLexicon.ReadError, .tooLarge)
        }

        let inMemory = await PhoneTextRulesModel.importPicked(.success([file]), into: service) { _ in tooMany }
        XCTAssertEqual(inMemory, refusal)
        XCTAssertTrue(service.rules.isEmpty)
    }

    /// A picked file whose size on record is over the limit is refused
    /// before the coordinated read, which for a file still in iCloud Drive
    /// is what would download it; a file within the limit is read through
    /// the coordinator.
    func testAFileOverTheLimitIsRefusedBeforeTheReadThatWouldDownloadIt() async throws {
        let folder = try makeFolder()
        let huge = folder.appendingPathComponent("huge.pls")
        try Data(count: PronunciationLexicon.byteLimit + 1).write(to: huge)
        let small = folder.appendingPathComponent("small.pls")
        let bytes = lexiconXML("<lexeme><grapheme>a</grapheme><alias>b</alias></lexeme>")
        try bytes.write(to: small)
        XCTAssertTrue(PronunciationLexicon.isKnownTooLarge(huge))
        XCTAssertFalse(PronunciationLexicon.isKnownTooLarge(small))
        XCTAssertFalse(PronunciationLexicon.isKnownTooLarge(folder.appendingPathComponent("missing.pls")), "a size that can't be told")

        // Counts the coordinated reads, and runs each body on the file as it is.
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let counting: PhoneTextRulesModel.CoordinatedRead = { url, body in
            reads.withLock { $0 += 1 }
            return try body(url)
        }

        do {
            _ = try await PhoneTextRulesModel.readPicked(huge, coordinating: counting)
            XCTFail("a file over the limit was read")
        } catch {
            XCTAssertEqual(error as? PronunciationLexicon.ReadError, .tooLarge)
        }
        XCTAssertEqual(reads.withLock { $0 }, 0, "the file was coordinated, which would download it")

        let read = try await PhoneTextRulesModel.readPicked(small, coordinating: counting)
        XCTAssertEqual(read, bytes)
        XCTAssertEqual(reads.withLock { $0 }, 1)
    }

    // MARK: - Export Rules…

    /// Export hands the exporter the plain rules that are on, counts the
    /// rest, and the alert names the file the person saved and both counts.
    /// A cancel says nothing; a failure names the file first offered.
    func testExportHandsOverTheLexiconAndSaysWhatWasWritten() throws {
        let service = TextSubstitutionService(rules: threeRules().all)
        guard case .export(let export) = PhoneTextRulesModel.startExport(from: service) else {
            return XCTFail("three rules, one of them plain and on, started no export")
        }
        XCTAssertEqual(export.written, 1)
        XCTAssertEqual(export.leftOut, 2)
        XCTAssertEqual(try PronunciationLexicon.parse(export.data).substitutionRules.map(\.pattern), ["Dr."])
        XCTAssertEqual(PronunciationLexiconWording.exportFileName, "Substitution Rules.pls")

        let saved = URL(fileURLWithPath: "/Users/reader/Documents/My Rules.pls")
        XCTAssertEqual(
            PhoneTextRulesModel.exportFinished(.success(saved), of: export),
            LexiconFileOutcome(
                title: "Rules Exported",
                message: "Exported 1 rule to “My Rules.pls”. 2 rules were left out: "
                    + "regular expressions and rules that are off cannot be written in a lexicon."
            )
        )
        XCTAssertNil(PhoneTextRulesModel.exportFinished(.failure(CocoaError(.userCancelled)), of: export))
        XCTAssertEqual(
            PhoneTextRulesModel.exportFinished(.failure(CocoaError(.fileWriteOutOfSpace)), of: export),
            LexiconFileOutcome(title: "Export Failed", message: "TextMouth could not save “Substitution Rules.pls”.")
        )
    }

    /// With no rule a lexicon can hold, Export says so and asks for no place.
    func testExportingNothingSaysSoWithoutAFile() {
        let service = TextSubstitutionService(rules: [SubstitutionRule(pattern: "x+", replacement: "y", isRegex: true)])
        XCTAssertEqual(
            PhoneTextRulesModel.startExport(from: service),
            .refused(LexiconFileOutcome(
                title: "Export Failed",
                message: "No rules to export: only plain text rules that are on can be written in a lexicon."
            ))
        )
        XCTAssertEqual(PhoneTextRulesModel.startExport(from: TextSubstitutionService(rules: [])), .refused(LexiconFileActions.nothingToExport))
    }

    /// The lexicon one device exports imports on the other as the same
    /// rules: how rules move between the Mac and the iPhone, which sync does
    /// not carry.
    func testAnExportedLexiconImportsAsTheSameRules() async throws {
        let sandbox = try SubstitutionFileSandbox.capture()
        defer { sandbox.restore() }
        let source = TextSubstitutionService(rules: [
            SubstitutionRule(pattern: "Dr.", replacement: "Doctor"),
            SubstitutionRule(pattern: "R&D <lab>", replacement: "research \"lab\""),
        ])
        guard case .export(let export) = PhoneTextRulesModel.startExport(from: source) else {
            return XCTFail("two plain rules started no export")
        }
        let other = TextSubstitutionService(rules: [])
        let file = URL(fileURLWithPath: "/Users/reader/Documents/Substitution Rules.pls")

        let outcome = await PhoneTextRulesModel.importPicked(.success([file]), into: other) { _ in export.data }

        XCTAssertEqual(outcome?.message, "Added 2 rules from “Substitution Rules.pls”.")
        XCTAssertEqual(other.rules.map(\.pattern), ["Dr.", "R&D <lab>"])
        XCTAssertEqual(other.rules.map(\.replacement), ["Doctor", "research \"lab\""])
    }

    /// The picker and the exporter offer a lexicon's own type first.
    func testTheFileTypesStartWithALexiconsOwn() {
        XCTAssertEqual(LexiconFileActions.fileTypes.first?.preferredFilenameExtension, "pls")
        XCTAssertTrue(LexiconFileActions.fileTypes.contains(.xml))
    }

    // MARK: - A Lexicon Added as a Book

    /// A .pls lexicon added as a book is refused with the way to use it,
    /// naming the button as the Text settings do and where it is: the Mac's
    /// Text tab, or on the iPhone the Text row of Settings.
    func testTheLexiconRefusalSaysWhereToImportIt() {
        XCTAssertEqual(
            PlaylistImportWording.pronunciationLexicon(fileName: "a.pls", importedIn: .phoneTextRow),
            "“a.pls” is a pronunciation lexicon, not a playlist. To use it, choose Import Rules… in Settings, under Text."
        )
        XCTAssertEqual(
            PlaylistImportWording.pronunciationLexicon(fileName: "a.pls", importedIn: .macTextTab),
            "“a.pls” is a pronunciation lexicon, not a playlist. To use it, choose Import Rules… on the Text tab in Settings."
        )
        // The advice names the button and the row by their own words.
        let phone = PlaylistImportWording.pronunciationLexicon(fileName: "a.pls", importedIn: .phoneTextRow)
        XCTAssertTrue(phone.contains(PronunciationLexiconWording.importButton))
        XCTAssertTrue(phone.contains(PhoneSettingsSection.text.title))

        let refusal = M3UPlaylistError.pronunciationLexicon(fileName: "a.pls").localizedDescription
        #if os(macOS)
        XCTAssertEqual(PlaylistImportWording.LexiconImportPlace.current, .macTextTab)
        XCTAssertEqual(refusal, PlaylistImportWording.pronunciationLexicon(fileName: "a.pls", importedIn: .macTextTab))
        #else
        XCTAssertEqual(PlaylistImportWording.LexiconImportPlace.current, .phoneTextRow)
        XCTAssertEqual(refusal, phone)
        #endif
    }

    // MARK: - Repeated Symbols

    /// One step of the threshold's stepper moves one symbol and stops at the
    /// ends of the range, 2 and 99.
    func testAThresholdStepStaysInRange() {
        typealias Settings = RepeatedSymbolsSettingsView
        XCTAssertEqual(Settings.threshold(4, movedBy: 1), 5)
        XCTAssertEqual(Settings.threshold(4, movedBy: -1), 3)
        XCTAssertEqual(Settings.threshold(2, movedBy: -1), 2)
        XCTAssertEqual(Settings.threshold(99, movedBy: 1), 99)
        XCTAssertEqual(Settings.thresholdValue(5), "5 symbols")
    }

    /// The threshold and Never collapse, as both platforms' controls set
    /// them: a step is stored and remembered; Never collapse stores -1 and
    /// shows the remembered threshold; turning it off restores that one.
    func testTheThresholdAndNeverCollapseBindings() {
        typealias Settings = RepeatedSymbolsSettingsView
        let service = TextSubstitutionService(rules: [])
        let remembered = Remembered(Settings.collapsingThreshold(service.repeatedSymbolThreshold))
        let remembering = Binding(get: { remembered.value }, set: { remembered.value = $0 })
        let threshold = Settings.thresholdBinding(for: service, remembering: remembering)
        XCTAssertEqual(threshold.wrappedValue, 4)

        threshold.wrappedValue = Settings.threshold(threshold.wrappedValue, movedBy: 1)
        XCTAssertEqual(service.repeatedSymbolThreshold, 5)
        XCTAssertEqual(remembered.value, 5)

        let never = Settings.neverCollapseBinding(for: service, remembering: remembered.value)
        XCTAssertFalse(never.wrappedValue)
        never.wrappedValue = true
        XCTAssertEqual(service.repeatedSymbolThreshold, -1)
        XCTAssertTrue(never.wrappedValue)
        XCTAssertEqual(threshold.wrappedValue, 5, "the stepper shows the threshold that turning Never collapse off restores")
        XCTAssertEqual(
            service.repeatedSymbolStyle.optionTitle(threshold: service.repeatedSymbolThreshold),
            "Say how many: off while Never collapse is checked"
        )

        never.wrappedValue = false
        XCTAssertEqual(service.repeatedSymbolThreshold, 5)
    }

    /// Reset to Default restores the standard list of symbols and gives it
    /// back for the field to show.
    func testResettingTheSymbolsRestoresTheStandardList() {
        let service = TextSubstitutionService(rules: [])
        service.repeatedSymbolSet = "~"
        XCTAssertEqual(RepeatedSymbolsSettingsView.resetSymbols(in: service), SettingsPolicy.repeatedSymbolSet.defaultValue)
        XCTAssertEqual(service.repeatedSymbolSet, SettingsPolicy.repeatedSymbolSet.defaultValue)
    }
}
