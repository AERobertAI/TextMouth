import Combine
import SwiftUI
import UIKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// `PhoneControlButton`, the UIKit button under each of the reader's controls,
/// in the iPhone app's own process. VoiceOver reads its getters, so each word
/// must be the moment's: asked of `describe` at every read, never pushed.
/// Adjusting and activating must act before VoiceOver reads again, so it reads
/// the new value and not the old (the spec, under "Why the reader's controls
/// are UIKit views"). Nothing here plays: the closures only count.
@MainActor
final class PhoneControlButtonTests: XCTestCase {

    // MARK: - Fixtures

    /// What a test's control says now; the button asks for it at each read.
    private var shown = PhoneControlDescription(label: "Play", traits: [.button])

    /// A button whose words are always `shown`'s.
    private func makeButton() -> PhoneControlButton {
        let button = PhoneControlButton()
        button.describe = { [weak self] in self?.shown }
        return button
    }

    // MARK: - The Words, When VoiceOver Asks

    /// Each getter reads `describe` when it is asked, with no refresh between:
    /// a change made since the last read is what VoiceOver reads next.
    func testEachWordIsTheMomentsWithNoRefresh() {
        let button = makeButton()
        shown = PhoneControlDescription(label: "Play", value: "Page 12", hint: "Moves back or forward by page.", traits: [.button])
        XCTAssertEqual(button.accessibilityLabel, "Play")
        XCTAssertEqual(button.accessibilityValue, "Page 12")
        XCTAssertEqual(button.accessibilityHint, "Moves back or forward by page.")

        shown = PhoneControlDescription(label: "Pause", hint: "Moves back or forward by sentence.", traits: [.button])
        XCTAssertEqual(button.accessibilityLabel, "Pause")
        XCTAssertNil(button.accessibilityValue, "An empty value is none, so VoiceOver says nothing for it")
        XCTAssertEqual(button.accessibilityHint, "Moves back or forward by sentence.")
    }

    /// Setting a word from outside changes nothing: the description is the
    /// one source, so no stale word can be pushed onto the control.
    func testSettingAWordFromOutsideChangesNothing() {
        let button = makeButton()
        button.accessibilityLabel = "Stale"
        button.accessibilityValue = "Stale"
        button.accessibilityHint = "Stale"
        button.accessibilityTraits = .header
        XCTAssertEqual(button.accessibilityLabel, "Play")
        XCTAssertNil(button.accessibilityValue)
        XCTAssertNil(button.accessibilityHint)
        XCTAssertEqual(button.accessibilityTraits, .button)
    }

    /// A value or hint of only spaces is none, as an empty one is.
    func testABlankValueOrHintIsNone() {
        let button = makeButton()
        shown = PhoneControlDescription(label: "Navigation unit", value: "  ", hint: "\n", traits: [.button, .adjustable])
        XCTAssertNil(button.accessibilityValue)
        XCTAssertNil(button.accessibilityHint)
    }

    /// The button is one element, whatever its title's label inside.
    func testTheButtonIsOneElement() {
        XCTAssertTrue(makeButton().isAccessibilityElement)
    }

    // MARK: - Traits

    /// Each of the phone's traits is UIKit's trait of the same name, and the
    /// set is exactly what the description says: Play while paused is a
    /// button that is adjustable and starts a media session.
    func testTheTraitsAreUIKitsOwn() {
        let button = makeButton()
        shown = PhoneControlDescription(label: "Play", traits: [.button, .adjustable, .startsMediaSession])
        XCTAssertEqual(button.accessibilityTraits, [.button, .adjustable, .startsMediaSession])

        shown = PhoneControlDescription(label: "Book content", traits: [.staticText])
        XCTAssertEqual(button.accessibilityTraits, .staticText)

        XCTAssertEqual(PhoneControlButton.traits(for: []), [])
        XCTAssertEqual(PhoneControlButton.traits(for: [.button, .staticText]), [.button, .staticText])
    }

    /// With nothing to describe, the control is a plain button, never
    /// something VoiceOver skips.
    func testWithNoDescriptionTheControlIsAButton() {
        let button = PhoneControlButton()
        XCTAssertNil(button.accessibilityLabel)
        XCTAssertEqual(button.accessibilityTraits, .button)
        XCTAssertNil(button.accessibilityCustomActions)
    }

    // MARK: - Activating and Adjusting

    /// Activating runs the control's action at once and says it was handled,
    /// so VoiceOver reads the new words next; with no action, UIKit's own
    /// handling is left to it.
    func testActivatingActsAtOnceAndSaysItWasHandled() {
        let button = makeButton()
        var presses = 0
        button.activate = { [weak self] in
            presses += 1
            self?.shown = PhoneControlDescription(label: "Pause", traits: [.button, .adjustable])
        }
        XCTAssertTrue(button.accessibilityActivate())
        XCTAssertEqual(presses, 1)
        XCTAssertEqual(button.accessibilityLabel, "Pause")
        XCTAssertEqual(button.configuration?.title, "Pause", "The visible title follows")

        button.activate = nil
        XCTAssertFalse(button.accessibilityActivate())
        XCTAssertEqual(presses, 1)
    }

    /// Adjusting up and down each run their move before returning, so the
    /// value VoiceOver reads after the flick is the move's.
    func testAdjustingMovesBeforeVoiceOverReadsTheValue() {
        let button = makeButton()
        var place = 3
        let read = { [weak self] in
            self?.shown = PhoneControlDescription(label: "Play", value: "Sentence \(place)", traits: [.button, .adjustable])
        }
        read()
        button.increment = { place += 1; read() }
        button.decrement = { place -= 1; read() }

        button.accessibilityIncrement()
        XCTAssertEqual(button.accessibilityValue, "Sentence 4")
        button.accessibilityDecrement()
        button.accessibilityDecrement()
        XCTAssertEqual(button.accessibilityValue, "Sentence 2")
    }

    /// Adjusting a control with no move does nothing, and doesn't trap.
    func testAdjustingWithNoMoveDoesNothing() {
        let button = makeButton()
        button.accessibilityIncrement()
        button.accessibilityDecrement()
        XCTAssertEqual(button.accessibilityLabel, "Play")
    }

    // MARK: - Actions

    /// Most controls have no actions, so VoiceOver doesn't say "Actions
    /// available"; one that has them offers each by its name, in order, and
    /// each runs its action.
    func testActionsAreOfferedOnlyWhereThereAreSome() throws {
        let button = makeButton()
        XCTAssertNil(button.accessibilityCustomActions)

        var performed: [PhoneControlAction] = []
        button.perform = { performed.append($0) }
        shown = PhoneControlDescription(
            label: "Where Am I?", traits: [.button], actions: [.whereAmIFullSummary, .copyReadingPosition]
        )
        let actions = try XCTUnwrap(button.accessibilityCustomActions)
        XCTAssertEqual(actions.map(\.name), [PhoneControlAction.whereAmIFullSummary.name, PhoneControlAction.copyReadingPosition.name])
        for action in actions {
            let handler = try XCTUnwrap(action.actionHandler, action.name)
            XCTAssertTrue(handler(action))
        }
        XCTAssertEqual(performed, [.whereAmIFullSummary, .copyReadingPosition])
    }

    /// An action says the keys of its command after its name while it is
    /// given some, and its name alone otherwise (FR22).
    func testAnActionNamesItsKeysOnlyWhenGivenSome() {
        let button = makeButton()
        shown = PhoneControlDescription(label: "Where Am I?", traits: .button, actions: [.whereAmIFullSummary, .copyReadingPosition])
        let names = [PhoneControlAction.whereAmIFullSummary, .copyReadingPosition].map(\.name)
        button.shortcutKeys = ShortcutKeys([.whereAmIFull: [KeyBinding(key: "w", isDoublePress: true)]])
        XCTAssertEqual(button.accessibilityCustomActions?.map(\.name), ["Where Am I? Full Summary, W twice", "Copy Reading Position"])
        button.shortcutKeys = ShortcutKeys()
        XCTAssertEqual(button.accessibilityCustomActions?.map(\.name), names)
    }

    /// Holding offers a menu without taking over a tap. Focused edits speak
    /// the changed words once. Initial and unfocused draws are silent.
    func testSkipButtonActivationAndFocusedChanges() throws {
        let button = makeButton()
        var taps = 0
        button.activate = { taps += 1 }
        button.setMenuItems { [] }
        XCTAssertNotNil(button.menu)
        XCTAssertFalse(button.showsMenuAsPrimaryAction)
        let first = PhoneControlDescription(label: "Skip forward: Sentence", traits: .button,
                                            actions: [.secondSkip(forward: true, unit: .seconds30)])
        shown = first
        XCTAssertEqual(button.changedSkipWords(first, focused: true), [])
        XCTAssertTrue(button.accessibilityActivate())
        XCTAssertEqual(taps, 1)
        let next = PhoneControlDescription(label: "Skip forward: Heading", traits: .button, actions: first.actions)
        XCTAssertEqual(button.changedSkipWords(next, focused: true), [next.label])
        XCTAssertEqual(button.changedSkipWords(next, focused: true), [])
        shown = PhoneControlDescription(label: next.label, traits: .button,
                                        actions: [.secondSkip(forward: true, unit: .seconds60)])
        XCTAssertEqual(button.changedSkipWords(shown, focused: true), ["Second skip, Skip forward: 60 seconds"])
        XCTAssertEqual(button.accessibilityLabel, next.label)
        XCTAssertEqual(button.accessibilityCustomActions?.first?.name, "Skip forward: 60 seconds")
        let both = PhoneControlDescription(label: "Skip forward: Paragraph", traits: .button,
                                           actions: [.secondSkip(forward: true, unit: .seconds15)])
        XCTAssertEqual(button.changedSkipWords(both, focused: true),
                       ["Skip forward: Paragraph", "Second skip, Skip forward: 15 seconds"])
        XCTAssertEqual(button.changedSkipWords(first, focused: false), [])
        XCTAssertEqual(button.changedSkipWords(first, focused: true), [])
    }

    /// A stopped, single-sentence reader with services off and no destinations.
    private func makeReader() -> ReaderViewModel {
        let book = Book(title: "Notes", format: .txt, filePath: "/tmp/\(UUID().uuidString)-notes.txt", md5Hash: UUID().uuidString)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library,
            settingsViewModel: SettingsViewModel(initializeServices: false)
        )
        reader.content = DocumentContent(
            title: book.title, author: book.author, chapters: [Chapter(title: "One", text: "A single sentence.", headings: [])]
        )
        reader.isLoading = false
        return reader
    }

    /// The visible cloud button takes the Mac's key while the normal controls
    /// are absent. Ask the hosting controller what it registered, without
    /// starting a download or trying to open the fixture's file.
    func testTheCloudReadersCancelAndRetryButtonsRegisterTheirKeys() throws {
        let reader = makeReader()
        defer { reader.close() }
        let windows = PhoneTestWindows()
        defer { windows.closeAll() }

        /// Show one phase at a time so no earlier button can supply the key.
        func check(_ phase: ReaderCloudPhase, input: String, modifiers: UIKeyModifierFlags) throws {
            let screen = try windows.show(PhoneReaderCloudPhaseView(reader: reader, phase: phase))
            defer { windows.closeLast() }
            let registered = runMainLoop(for: 10) {
                (screen.keyCommands ?? []).contains { $0.input == input && $0.modifierFlags == modifiers }
            }
            XCTAssertTrue(registered, "\(phase) has only \(screen.keyCommands ?? [])")
        }

        let download = ReaderDownload(provider: .iCloudDrive, chapterNumber: nil, startedAt: Date(), progress: nil)
        try check(.downloading(download), input: ".", modifiers: .command)
        try check(.notDownloaded, input: "\r", modifiers: [])
        try check(.failed(.partNotOnThisMac), input: "\r", modifiers: [])
        try check(.waitingForSync, input: "\r", modifiers: [])
    }

    /// Exercise the actual iOS hooks without registering a system command.
    /// Neither structural move has a destination, so the answer identifies
    /// both its direction and its step without playing anything.
    func testRemoteHooksFollowTheReceivingReader() {
        let reader = makeReader()
        let store = makeSandboxedPreferences("PhoneSkipCommands")
        var words: [String] = []
        let model = PhoneReaderModel(
            currentReader: { reader }, readers: Just(Optional(reader)).eraseToAnyPublisher(),
            playOrPause: {}, preferences: store, post: { words.append($0.message) },
            schedule: { _, work in work() }
        )
        PhoneDefaults.setStep(.seconds30, isAudio: false, forward: true, secondary: false, in: store)
        PhoneDefaults.setStep(.seconds10, isAudio: false, forward: false, secondary: false, in: store)
        XCTAssertEqual(reader.phoneRemoteCommandPolicy.preferredIntervals(for: .skipForward), [30])
        XCTAssertEqual(reader.phoneRemoteCommandPolicy.preferredIntervals(for: .skipBackward), [10])
        model.choose(.heading, direction: .forward)
        XCTAssertFalse(reader.phoneRemoteCommandPolicy.isEnabled(.skipForward))
        XCTAssertTrue(reader.phoneRemoteCommandPolicy.isEnabled(.nextTrack))
        XCTAssertEqual(reader.phoneRemoteCommandPolicy.preferredIntervals(for: .skipBackward), [10])
        model.choose(.subheading, direction: .backward)
        reader.phoneHooks.moveForward?()
        reader.phoneHooks.moveBackward?()
        XCTAssertEqual(words, ["No next heading.", "No previous subheading."])
    }

    // MARK: - The Visible Title

    /// The visible title is the label, or the label and value where the
    /// control shows its value, for a sighted helper; VoiceOver reads the
    /// getters either way.
    func testTheVisibleTitleShowsTheValueOnlyWhereAsked() {
        let button = makeButton()
        shown = PhoneControlDescription(label: "Speed", value: "1.5 times", traits: [.button, .adjustable])
        button.refreshTitle()
        XCTAssertEqual(button.configuration?.title, "Speed")
        button.showsValue = true
        button.refreshTitle()
        XCTAssertEqual(button.configuration?.title, "Speed: 1.5 times")
        InterfaceLanguage.$scopedLanguage.withValue("fr") { button.refreshTitle() }
        XCTAssertEqual(button.configuration?.title, "Speed\u{a0}: 1.5 times", "The colon is the interface language's")
        shown = PhoneControlDescription(label: "Speed", traits: [.button, .adjustable])
        button.refreshTitle()
        XCTAssertEqual(button.configuration?.title, "Speed", "No colon for an empty value")
    }

    /// Apple's smallest target for a touch.
    func testTheSmallestHeightIsFortyFourPoints() {
        XCTAssertEqual(PhoneControlButton.minimumHeight, 44)
    }
}
