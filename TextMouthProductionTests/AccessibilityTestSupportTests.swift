import AppKit
import SwiftUI
import XCTest
@testable import TextMouth

/// The skip that keeps the checks of hosted controls from failing where a
/// session exposes no accessibility elements for a hosted window's AppKit
/// controls, as a CI runner does. Putting each answer in place of the
/// measured one shows, on any Mac, that without the capability a test is
/// skipped with the one message naming it before its checks run. Where the
/// capability exists, as on the development Mac, the checks still run: a
/// stepper deliberately left without a label fails its label check. The
/// up-front skip of the checks that read SwiftUI's own texts and buttons
/// in-process is shown both ways too, and so is the skip of the checks that
/// find SwiftUI's pickers and checkboxes as AppKit views, with its measure
/// pinned to the macOS release. Controls are read and pressed as VoiceOver
/// does, and a pop-up's menu opens and is read where the main queue runs: in
/// a synchronous test, or in a hosted part an async test hands to the run
/// loop, while a read in an async test's body fails at once saying why.
@MainActor
final class AccessibilityTestSupportTests: XCTestCase {

    /// The label every check below expects of a stepper.
    private nonisolated static let stepperLabel = "Pause length"

    // MARK: - Without the Capability

    /// Without the capability, the skip carries the one message naming it;
    /// with it, the test goes on.
    func testTheSkipNamesTheCapabilityAndComesOnlyWithoutIt() throws {
        try HostedWindowAccessibility.assuming(false) {
            XCTAssertThrowsError(try skipUnlessHostedWindowsExposeAccessibility()) { error in
                XCTAssertEqual((error as? XCTSkip)?.message, HostedWindowAccessibility.unavailableMessage)
            }
        }
        try HostedWindowAccessibility.assuming(true) {
            XCTAssertNoThrow(try skipUnlessHostedWindowsExposeAccessibility())
        }
    }

    /// Without the capability, a test that reads hosted controls is skipped
    /// before its checks meet the empty list that would fail them.
    func testHostedControlsSkipBeforeTheChecksWithoutTheCapability() throws {
        var checksRan = false

        try HostedWindowAccessibility.assuming(false) {
            XCTAssertThrowsError(
                try withHostedControls(LoneStepper(label: Self.stepperLabel)) { _ in checksRan = true }
            ) { error in
                XCTAssertEqual((error as? XCTSkip)?.message, HostedWindowAccessibility.unavailableMessage)
            }
        }

        XCTAssertFalse(checksRan, "The checks ran without the capability")
    }

    // MARK: - With the Capability

    /// A labelled stepper passes the label check that the tests of hosted
    /// controls make, so the failure in the next test comes from the missing
    /// label and not from the harness.
    func testALabelledStepperPassesTheLabelCheck() throws {
        try withHostedControls(LoneStepper(label: Self.stepperLabel)) { controls in
            XCTAssertEqual(steppers(in: controls).map(\.label), [Self.stepperLabel])
        }
    }

    /// Where the session has the capability, the checks run: a stepper
    /// deliberately left without a label fails the same label check, here
    /// as an expected failure, rather than being skipped. Without the
    /// capability no check can run, so this test is skipped as well.
    func testAnUnlabelledStepperStillFailsTheLabelCheck() throws {
        try skipUnlessHostedWindowsExposeAccessibility()
        var labelsChecked: [String]?

        try XCTExpectFailure(
            "A stepper left without a label must fail its label check",
            failingBlock: {
                try withHostedControls(LoneStepper(label: nil)) { controls in
                    let labels = steppers(in: controls).map(\.label)
                    labelsChecked = labels
                    XCTAssertEqual(labels, [Self.stepperLabel])
                }
            },
            // Only the label check's failure is expected; any other fails
            // the test. XCTest may call the matcher from any thread, so it
            // reads nothing tied to the main actor.
            issueMatcher: { @Sendable issue in issue.compactDescription.contains(Self.stepperLabel) }
        )

        XCTAssertEqual(labelsChecked, [""], "The label check ran on the one stepper, which has no label")
    }

    // MARK: - SwiftUI's Own Elements

    /// Where SwiftUI exposes nothing of its own to an in-process read, the
    /// skip carries the one message saying so, word for word; where it
    /// exposes its elements, the test goes on.
    func testTheSwiftUISkipSaysWhyAndComesOnlyWithoutTheExposure() throws {
        XCTAssertEqual(
            SwiftUIElementExposure.unavailableMessage,
            "SwiftUI exposes the accessibility elements of its own texts and buttons only to an accessibility client, "
                + "never to a test reading them in-process"
        )
        try SwiftUIElementExposure.assuming(false) {
            XCTAssertThrowsError(try skipUnlessSwiftUIExposesItsOwnElements()) { error in
                XCTAssertEqual((error as? XCTSkip)?.message, SwiftUIElementExposure.unavailableMessage)
            }
        }
        try SwiftUIElementExposure.assuming(true) {
            XCTAssertNoThrow(try skipUnlessSwiftUIExposesItsOwnElements())
        }
    }

    // MARK: - Controls SwiftUI Draws Itself

    /// Where SwiftUI draws its own pickers, checkboxes, radio buttons, and
    /// sliders, the skip carries the one message saying so, word for word;
    /// where it draws AppKit controls, the test goes on.
    func testTheControlDrawingSkipSaysWhyAndComesOnlyWithoutAppKitControls() throws {
        XCTAssertEqual(
            SwiftUIControlDrawing.drawnByItselfMessage,
            "This macOS draws SwiftUI's pop-up buttons, checkboxes, radio buttons, and sliders itself, "
                + "with no AppKit control for a test to find as a view (TL33)"
        )
        try SwiftUIControlDrawing.assuming(false) {
            XCTAssertThrowsError(try skipUnlessSwiftUIDrawsAppKitControls()) { error in
                XCTAssertEqual((error as? XCTSkip)?.message, SwiftUIControlDrawing.drawnByItselfMessage)
            }
        }
        try SwiftUIControlDrawing.assuming(true) {
            XCTAssertNoThrow(try skipUnlessSwiftUIDrawsAppKitControls())
        }
    }

    /// The measurement agrees with the macOS release it runs on: SwiftUI
    /// draws AppKit pop-up buttons and checkboxes up to macOS 26 and draws
    /// its own from macOS 27 on (TL33), the change every test that calls the
    /// skip waits on. Should a later macOS draw AppKit controls again, this
    /// fails, and the skipped tests can run there once more.
    func testSwiftUIDrawsItsOwnControlsFromMacOS27On() {
        let drawsItsOwn = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
        XCTAssertEqual(swiftUIDrawsAppKitControls(), !drawsItsOwn, "\(ProcessInfo.processInfo.operatingSystemVersionString)")
    }

    // MARK: - Controls Read and Pressed as VoiceOver Does

    /// A hosted form's pop-up button, checkboxes, radio buttons, and slider
    /// are found as an accessibility client finds them, in reading order,
    /// with the names VoiceOver speaks and their values, and a press or a
    /// new value reaches each binding as VoiceOver's does; a dimmed checkbox
    /// reads as dimmed. Nothing opens a menu, so this runs on every Mac.
    func testAHostedFormIsReadAndPressedAsVoiceOverDoes() {
        let model = ClientFormModel()
        withHostedView(ClientForm(model: model), until: { !self.clientSliders(in: $0).isEmpty }) { hosting in
            let popUps = clientPopUps(in: hosting)
            XCTAssertEqual(popUps.map(\.label), ["Harbour"])
            XCTAssertEqual(popUps.first?.titleOfSelectedItem, "North Pier")
            let boxes = clientCheckboxes(in: hosting)
            XCTAssertEqual(boxes.map(\.label), ["Lights on", "Bell rung"])
            XCTAssertEqual(boxes.map(\.state), [.off, .on])
            XCTAssertEqual(boxes.map(\.isEnabled), [true, false], "the second checkbox is dimmed")
            let radios = clientRadioButtons(in: hosting)
            XCTAssertEqual(radios.map(\.label), ["North Pier", "South Pier"])
            XCTAssertEqual(radios.map(\.state), [.on, .off])
            let slider = clientSliders(in: hosting).first
            XCTAssertEqual(slider?.label, "Tide")
            XCTAssertEqual(slider?.doubleValue ?? -1, 0.25, accuracy: 0.001)

            boxes.first?.performClick(nil)
            XCTAssertTrue(waitUntil { model.lightsOn }, "the press did not reach the checkbox's binding")
            radios.last?.performClick(nil)
            XCTAssertTrue(waitUntil { model.pier == 2 }, "the press did not reach the radio group's binding")
            XCTAssertTrue(waitUntil {
                hosting.layoutSubtreeIfNeeded()
                return self.clientPopUps(in: hosting).first?.titleOfSelectedItem == "South Pier"
            }, "the pop-up did not follow the radio group's choice")
            if let slider {
                slider.doubleValue = 0.75
            }
            XCTAssertTrue(waitUntil { abs(model.tide - 0.75) < 0.001 }, "the new value did not reach the slider's binding")
        }
    }

    /// A pop-up button's items are read, and one chosen, as VoiceOver does:
    /// its menu opens with a press, lists the picker's choices, and closes,
    /// and a choice made in it reaches the binding. On a GitHub runner only,
    /// since a menu opens on the screen.
    func testAPopUpsMenuIsReadAndChosenAsVoiceOverDoes() throws {
        try skipUnlessMenusMayOpen()
        checkTheMenuIsReadAndChosen()
    }

    // MARK: - Menus in an Async Test (TL33)

    /// A synchronous test runs the main queue while it turns the run loop,
    /// as the app does, so a menu opens and is read there. Nothing is
    /// hosted, so this runs on every Mac.
    func testASynchronousTestRunsTheMainQueueWhileItTurnsTheRunLoop() {
        XCTAssertTrue(ClientMenus.mainQueueRunsWhileTurning(), "a synchronous test did not run the main queue")
    }

    /// An async test's body turns the run loop without running the main
    /// queue, so no menu can open or be read there, while a hosted part it
    /// hands to the run loop runs the main queue as a synchronous test does
    /// (`fromTheRunLoop(_:)`). Should XCTest one day run an async test's body
    /// otherwise, the first check fails, and the hand-offs may go. Nothing is
    /// hosted, so this runs on every Mac.
    func testAnAsyncTestRunsTheMainQueueOnlyInAHandOffToTheRunLoop() async throws {
        // Past a suspension, an async test runs as jobs of the main queue.
        await Task.yield()
        XCTAssertFalse(ClientMenus.mainQueueRunsWhileTurning(), "an async test's body ran the main queue while it turned the run loop")
        let ranInTheHandOff = try await fromTheRunLoop { ClientMenus.mainQueueRunsWhileTurning() }
        XCTAssertTrue(ranInTheHandOff, "a hosted part handed to the run loop did not run the main queue")
    }

    /// An async test reads a pop-up's items, and chooses one, as VoiceOver
    /// does, once it hands the hosted part to the run loop: the menu opens,
    /// lists the picker's choices, and a choice reaches the binding, as in a
    /// synchronous test. On a GitHub runner only, since a menu opens on the
    /// screen.
    func testAPopUpsMenuIsReadAndChosenFromAnAsyncTestsHandOff() async throws {
        try skipUnlessMenusMayOpen()
        await Task.yield()
        try await fromTheRunLoop { [self] in checkTheMenuIsReadAndChosen() }
    }

    /// A menu read in an async test's body, where the main queue cannot run,
    /// fails at once, naming the cause and the hand-off that cures it, and
    /// presses nothing, rather than waiting 5 seconds for a menu that cannot
    /// open there and reading no items. On a GitHub runner only, where a menu
    /// read presses.
    func testAMenuReadInAnAsyncTestsBodyFailsAtOnceSayingWhy() async throws {
        try skipUnlessMenusMayOpen()
        await Task.yield()
        try withHostedView(ClientForm(model: ClientFormModel()), until: { !self.clientPopUps(in: $0).isEmpty }) { hosting in
            let popUp = try XCTUnwrap(clientPopUps(in: hosting).first, "the form drew no pop-up")
            let started = Date()
            var titles: [String]?
            XCTExpectFailure(
                "A menu read in an async test's body must fail, naming the hand-off",
                failingBlock: { titles = popUp.itemTitles },
                // Only the read's own failure is expected. XCTest may call the
                // matcher from any thread, so it reads nothing tied to the
                // main actor.
                issueMatcher: { @Sendable issue in issue.compactDescription.contains("fromTheRunLoop") }
            )
            XCTAssertEqual(titles, [], "the read listed items where no menu can open")
            XCTAssertLessThan(Date().timeIntervalSince(started), 2, "the read waited for a menu that cannot open")
        }
    }

    // MARK: - Helpers

    /// The steppers among `controls`.
    private func steppers(in controls: [AccessibleControl]) -> [AccessibleControl] {
        controls.filter { $0.role == .incrementor }
    }

    /// Hosts `ClientForm`, reads its pop-up's items by opening its menu as
    /// VoiceOver does, chooses the second, and checks that the choice reaches
    /// the binding and that the pop-up shows it; failures are reported at
    /// `file` and `line`.
    private func checkTheMenuIsReadAndChosen(file: StaticString = #filePath, line: UInt = #line) {
        let model = ClientFormModel()
        withHostedView(ClientForm(model: model), until: { !self.clientPopUps(in: $0).isEmpty }) { hosting in
            let popUp = clientPopUps(in: hosting).first
            XCTAssertEqual(popUp?.itemTitles, ["North Pier", "South Pier"], file: file, line: line)
            XCTAssertEqual(popUp?.menu?.numberOfItems, 2, file: file, line: line)
            popUp?.menu?.performActionForItem(at: 1)
            XCTAssertTrue(waitUntil { model.pier == 2 }, "the choice in the menu did not reach the binding", file: file, line: line)
            XCTAssertTrue(waitUntil {
                hosting.layoutSubtreeIfNeeded()
                return self.clientPopUps(in: hosting).first?.titleOfSelectedItem == "South Pier"
            }, "the pop-up did not show the choice made in its menu", file: file, line: line)
        }
    }
}

/// What `ClientForm`'s controls are bound to, so a test can see a press or a
/// new value reach a binding.
@MainActor
private final class ClientFormModel: ObservableObject {
    /// The pop-up's and the radio group's choice: 1 for North Pier, 2 for
    /// South Pier.
    @Published var pier = 1
    /// The first checkbox, off at first.
    @Published var lightsOn = false
    /// The second checkbox, on at first and dimmed.
    @Published var bellRung = true
    /// The slider's value.
    @Published var tide = 0.25
}

/// A form of the controls SwiftUI draws itself from macOS 27 on, as the
/// settings tabs and sheets draw theirs: a menu picker, two checkboxes (the
/// second dimmed), a radio group, and a slider, in a frame of the hosting
/// window's size, so the window never follows the form's width.
private struct ClientForm: View {
    @ObservedObject var model: ClientFormModel

    var body: some View {
        Form {
            Picker("Harbour", selection: $model.pier) {
                Text("North Pier").tag(1)
                Text("South Pier").tag(2)
            }
            .pickerStyle(.menu)
            Toggle("Lights on", isOn: $model.lightsOn)
                .toggleStyle(.checkbox)
            Toggle("Bell rung", isOn: $model.bellRung)
                .toggleStyle(.checkbox)
                .disabled(true)
            Picker("Pier", selection: $model.pier) {
                Text("North Pier").tag(1)
                Text("South Pier").tag(2)
            }
            .pickerStyle(.radioGroup)
            Slider(value: $model.tide, in: 0...1) {
                Text("Tide")
            }
        }
        .formStyle(.grouped)
        .frame(width: 450, height: 600)
    }
}

// MARK: - TL33 Probe: Where a Press Opens a Menu

/// A probe of TL33, on a GitHub runner only: it presses a pop-up as an
/// accessibility client does, from a synchronous test, from an async test's
/// body, and from an async test's hand-off to the run loop
/// (`fromTheRunLoop(_:)`), and prints `MENU_PROBE` lines: the pop-up's
/// actions, the app's windows and accessibility children before and after,
/// when a menu began and ended tracking and the call stack it began from,
/// and which queued work ran meanwhile. Its pop-ups are `ClientForm`'s menu
/// picker, of the kind that opened in the passing tests; the Transcription
/// group's, one of the nine that opened no menu in an async test; and an
/// AppKit `NSPopUpButton`, as the audio editor's alert holds. It asserts
/// nothing: its lines are the evidence.
@MainActor
final class ClientMenuPressProbeTests: XCTestCase {
    /// Why it runs on GitHub's runner only.
    private static let reason = "It opens menus on the screen to see where a press opens one"
    /// The size of every window it hosts in.
    private static let size = NSSize(width: 450, height: 600)

    // MARK: SwiftUI's menu picker

    /// `ClientForm`'s picker pressed from a synchronous test, with each
    /// press form, in a window of its own.
    func testSwiftUIPickerFromASynchronousTest() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        for action in [kAXPressAction, kAXShowMenuAction] {
            let (watch, window) = pressWatched("sync, SwiftUI picker, \(action)", hosting: ClientForm(model: ClientFormModel()), label: "Harbour", action: action)
            finish(watch, window)
        }
    }

    /// The same picker pressed from an async test's body, with each press
    /// form, then the body suspended, so the main queue runs.
    func testSwiftUIPickerFromAnAsyncTestsBody() async throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        // Past a suspension, an async test runs as jobs of the main queue.
        await Task.yield()
        for action in [kAXPressAction, kAXShowMenuAction] {
            let (watch, window) = pressWatched("async body, SwiftUI picker, \(action)", hosting: ClientForm(model: ClientFormModel()), label: "Harbour", action: action)
            await suspendThenFinish(watch, window)
        }
    }

    /// The same picker pressed from an async test's hand-off to the run loop.
    func testSwiftUIPickerFromAnAsyncTestsHandOff() async throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        await Task.yield()
        try await fromTheRunLoop { [self] in
            let (watch, window) = pressWatched("async hand-off, SwiftUI picker, AXPress", hosting: ClientForm(model: ClientFormModel()), label: "Harbour", action: kAXPressAction)
            finish(watch, window)
        }
    }

    // MARK: The Transcription group's picker, one of the nine

    /// The Transcription language picker pressed from a synchronous test, its
    /// languages found first by a task the turning run loop runs.
    func testTranscriptionPickerFromASynchronousTest() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        let world = try makeIntegrationWorld("Menu Probe Sync")
        let languages = probeLanguages()
        Task { await languages.load() }
        _ = waitUntil(timeout: 5) { !languages.supported.isEmpty }
        let (watch, window) = pressWatched("sync, Transcription language, AXPress", hosting: transcriptionForm(languages, world.settings), label: TranscriptionWording.languageLabel, action: kAXPressAction)
        finish(watch, window)
    }

    /// The Transcription language picker pressed from an async test's body,
    /// as `TranscriptionSheetViewTests` pressed it, then the body suspended.
    func testTranscriptionPickerFromAnAsyncTestsBody() async throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        let world = try makeIntegrationWorld("Menu Probe Async Body")
        let languages = probeLanguages()
        await languages.load()
        let (watch, window) = pressWatched("async body, Transcription language, AXPress", hosting: transcriptionForm(languages, world.settings), label: TranscriptionWording.languageLabel, action: kAXPressAction)
        await suspendThenFinish(watch, window)
    }

    /// The Transcription language picker pressed from an async test's
    /// hand-off to the run loop.
    func testTranscriptionPickerFromAnAsyncTestsHandOff() async throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        let world = try makeIntegrationWorld("Menu Probe Hand-Off")
        let languages = probeLanguages()
        await languages.load()
        let form = transcriptionForm(languages, world.settings)
        try await fromTheRunLoop { [self] in
            let (watch, window) = pressWatched("async hand-off, Transcription language, AXPress", hosting: form, label: TranscriptionWording.languageLabel, action: kAXPressAction)
            finish(watch, window)
        }
    }

    // MARK: AppKit's pop-up button

    /// An AppKit pop-up button pressed from a synchronous test.
    func testAppKitPopUpFromASynchronousTest() throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        let (watch, window) = pressWatched("sync, AppKit pop-up, AXPress", in: appKitPopUpView(), label: "Moorings", action: kAXPressAction)
        finish(watch, window)
    }

    /// An AppKit pop-up button pressed from an async test's body, as the
    /// audio editor's track question runs its alert from an async function
    /// when no window can take it as a sheet.
    func testAppKitPopUpFromAnAsyncTestsBody() async throws {
        try TestMachine.skipUnlessGitHubRunner(Self.reason)
        await Task.yield()
        let (watch, window) = pressWatched("async body, AppKit pop-up, AXPress", in: appKitPopUpView(), label: "Moorings", action: kAXPressAction)
        await suspendThenFinish(watch, window)
    }

    // MARK: Fixtures

    /// Languages for the Transcription group, as `TranscriptionSheetViewTests`
    /// gives it: two, one installed, asking no recognizer.
    private func probeLanguages() -> TranscriptionLanguageChoices {
        TranscriptionLanguageChoices(
            systemSupport: { .available },
            supportedLocales: { [Locale(identifier: "en-US"), Locale(identifier: "en-GB")] },
            installedLocales: { [Locale(identifier: "en-US")] }
        )
    }

    /// The Transcription group in a form of the window's size, as
    /// `TranscriptionSheetViewTests` hosts it, with en-US chosen.
    private func transcriptionForm(_ languages: TranscriptionLanguageChoices, _ settings: SettingsViewModel) -> some View {
        settings.transcriptionLanguage = "en-US"
        return Form { TranscriptionSettingsSection(languages: languages) }
            .environmentObject(settings)
            .frame(width: Self.size.width, height: Self.size.height)
    }

    /// A plain AppKit view holding one labelled `NSPopUpButton` of two items.
    private func appKitPopUpView() -> NSView {
        let content = NSView(frame: NSRect(origin: .zero, size: Self.size))
        let popUp = NSPopUpButton(frame: NSRect(x: 20, y: 540, width: 240, height: 26), pullsDown: false)
        popUp.addItems(withTitles: ["North Pier", "South Pier"])
        popUp.setAccessibilityLabel("Moorings")
        content.addSubview(popUp)
        return content
    }

    // MARK: Pressing and watching

    /// `pressWatched(_:in:label:action:)` for a SwiftUI view, hosted as
    /// `withHostedView` hosts a view under test.
    private func pressWatched<Content: View>(_ name: String, hosting view: Content, label: String, action: String) -> (MenuPressWatch, NSWindow) {
        pressWatched(name, in: NSHostingView(rootView: view), label: label, action: action)
    }

    /// Puts `content` in a window that is never shown, finds its pop-up
    /// labelled `label` as a client does, and presses it with `action`,
    /// saying what a client and AppKit see before, and after turning the run
    /// loop for up to 3 seconds. Returns the watch and the window, still
    /// open, for the caller to finish.
    private func pressWatched(_ name: String, in content: NSView, label: String, action: String) -> (MenuPressWatch, NSWindow) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Hosted test view"
        window.contentView = content
        let watch = MenuPressWatch(name: name)
        _ = waitUntil(timeout: 5) {
            content.layoutSubtreeIfNeeded()
            return self.clientPopUps(in: content).contains { $0.label == label }
        }
        guard let popUp = clientPopUps(in: content).first(where: { $0.label == label }) else {
            watch.say("no pop-up labelled '\(label)' among \(clientPopUps(in: content).map(\.label))")
            return (watch, window)
        }
        watch.say("the main queue runs while this code turns the run loop: \(ClientMenus.mainQueueRunsWhileTurning())")
        watch.sayWhatIsSeen("before", popUp.control)
        popUp.control.perform("AXScrollToVisible")
        watch.press(popUp.control, action)
        watch.turn(for: 3)
        watch.sayOutcome("after turning the run loop for up to 3 s")
        watch.sayWhatIsSeen("after", popUp.control)
        return (watch, window)
    }

    /// Stops `watch`, closing any menu still open, and closes `window`.
    private func finish(_ watch: MenuPressWatch, _ window: NSWindow) {
        watch.stop()
        window.close()
    }

    /// Lets the async test's body suspend for a second, a second more while
    /// a menu that began then is still open, so the main queue runs, and says
    /// what happened meanwhile; then finishes as `finish` does.
    private func suspendThenFinish(_ watch: MenuPressWatch, _ window: NSWindow) async {
        try? await Task.sleep(for: .seconds(1))
        if watch.beganAt != nil, watch.endedAt == nil {
            try? await Task.sleep(for: .seconds(1))
        }
        watch.sayOutcome("after the body suspended")
        watch.say("after suspending: windows \(MenuPressWatch.windows())")
        finish(watch, window)
    }
}

/// One watched press of a pop-up for `ClientMenuPressProbeTests`: when AppKit
/// began and ended tracking a menu, in seconds after the press, whether it
/// began during the press, the call stack it began from, and when a block
/// queued on the main queue and one queued on the run loop after the press
/// ran. A menu is closed half a second after it began. Every line goes to
/// the run's log, prefixed `MENU_PROBE` and the case's name.
@MainActor
private final class MenuPressWatch: NSObject {
    /// The case's name, in every line.
    private let name: String
    /// When the press began.
    private var pressStart = Date()
    /// Whether the press is under way.
    private var pressing = false
    /// When a menu began and ended tracking, after the press.
    private(set) var beganAt: TimeInterval?
    private(set) var endedAt: TimeInterval?
    /// The menu that began tracking.
    private var menu: NSMenu?
    /// The timer that closes it.
    private var closer: Timer?
    /// When the blocks queued after the press ran.
    private var dispatchRanAt: TimeInterval?
    private var performRanAt: TimeInterval?

    /// A watch of the case `name`, listening for menus from now on.
    init(name: String) {
        self.name = name
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(menuBegan(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(menuEnded(_:)), name: NSMenu.didEndTrackingNotification, object: nil)
    }

    /// Seconds since the press began.
    private var sincePress: TimeInterval { Date().timeIntervalSince(pressStart) }

    /// Prints `line` to the run's log.
    func say(_ line: String) {
        print("MENU_PROBE \(name): \(line)")
    }

    /// Says what a client and AppKit see at `moment`: the pop-up, the
    /// application's accessibility children, and the app's windows.
    func sayWhatIsSeen(_ moment: String, _ control: ClientControl) {
        say("\(moment): pop-up \(control.role)/\(control.subrole) '\(control.label)' = '\(control.value)' enabled \(control.isEnabled) at \(control.frame); actions \(Self.actions(of: control)); children \(Self.childRoles(of: control.element))")
        let application = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        say("\(moment): application children \(Self.childRoles(of: application))")
        say("\(moment): windows \(Self.windows())")
    }

    /// Presses `control` with `action` as a client does, timing the request,
    /// then queues one block on the main queue and one on the run loop.
    func press(_ control: ClientControl, _ action: String) {
        pressStart = Date()
        pressing = true
        let result = AXUIElementPerformAction(control.element, action as CFString)
        pressing = false
        say("\(action) returned AXError \(result.rawValue) after \(Self.seconds(sincePress)) s; tracking began during it: \(beganAt != nil)")
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                if dispatchRanAt == nil { dispatchRanAt = sincePress }
            }
        }
        let mainLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.performRanAt == nil else { return }
                self.performRanAt = self.sincePress
            }
        }
        CFRunLoopWakeUp(mainLoop)
    }

    /// Turns the run loop for at most `seconds`, until a menu that began
    /// tracking has ended.
    func turn(for seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !(beganAt != nil && endedAt != nil) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    /// Says, as of `moment`, when a menu began and ended tracking and when
    /// the two queued blocks ran, "never" for what has not happened.
    func sayOutcome(_ moment: String) {
        let at = { (time: TimeInterval?) in time.map { "\(Self.seconds($0)) s" } ?? "never" }
        say("\(moment): menu began \(at(beganAt)), ended \(at(endedAt)); main-queue block ran \(at(dispatchRanAt)), run-loop block ran \(at(performRanAt))")
    }

    /// A menu began tracking: say when, whether during the press, its items,
    /// the windows, and the call stack; close it half a second later.
    @objc func menuBegan(_ notification: Notification) {
        guard let opened = notification.object as? NSMenu else { return }
        if beganAt == nil { beganAt = sincePress }
        if menu == nil { menu = opened }
        say("menu began tracking at \(Self.seconds(sincePress)) s, during the press: \(pressing), items \(opened.items.map(\.title))")
        say("while tracking: windows \(Self.windows())")
        for frame in Self.stack() {
            say("  stack: \(frame)")
        }
        guard closer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.menu?.cancelTracking() }
        }
        RunLoop.main.add(timer, forMode: .common)
        closer = timer
    }

    /// A menu ended tracking: say when.
    @objc func menuEnded(_ notification: Notification) {
        if endedAt == nil { endedAt = sincePress }
        say("menu ended tracking at \(Self.seconds(sincePress)) s")
    }

    /// Stops listening, closing any menu still open.
    func stop() {
        NotificationCenter.default.removeObserver(self)
        if beganAt != nil, endedAt == nil { menu?.cancelTracking() }
        closer?.invalidate()
    }

    /// `value` with three decimals.
    private static func seconds(_ value: TimeInterval) -> String {
        String(format: "%.3f", value)
    }

    /// The call stack, each frame without its address, its first 50 frames.
    private static func stack() -> [String] {
        Thread.callStackSymbols.prefix(50).map { line in
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            let kept = words.enumerated().filter { $0.offset != 2 }.map(\.element)
            return String(kept.joined(separator: " ").prefix(170))
        }
    }

    /// The app's windows: class, number, whether visible, level, and frame.
    static func windows() -> String {
        NSApp.windows.map { window in
            "\(type(of: window)) #\(window.windowNumber) visible \(window.isVisible) level \(window.level.rawValue) frame \(NSStringFromRect(window.frame))"
        }.joined(separator: " | ")
    }

    /// The actions `control` offers a client, each with its description.
    private static func actions(of control: ClientControl) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(control.element, &names) == .success, let list = names as? [String] else { return [] }
        return list.map { name in
            var description: CFString?
            _ = AXUIElementCopyActionDescription(control.element, name as CFString, &description)
            return "\(name) (\((description as String?) ?? ""))"
        }
    }

    /// The roles, and titles where there are any, of `element`'s children,
    /// as a client reads them.
    private static func childRoles(of element: AXUIElement) -> [String] {
        let children = (ClientControl(element: element).attribute(kAXChildrenAttribute) as? [AXUIElement]) ?? []
        return children.map { child in
            let control = ClientControl(element: child)
            let title = control.text(kAXTitleAttribute)
            return title.isEmpty ? control.role : "\(control.role) '\(title)'"
        }
    }
}
