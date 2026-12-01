import AppKit
import SwiftUI
import XCTest
@testable import TextMouth

/// The support the hosted accessibility tests stand on. Every control and
/// element is read as an accessibility client reads it, through the
/// accessibility server, as VoiceOver does, on every macOS: a stepper
/// deliberately left without a label fails its label check; a form's
/// controls, and a button's custom action, are found, read, and pressed by
/// the names the tests ask them by. The skip of the checks that find SwiftUI's
/// pickers and checkboxes as AppKit views is shown both ways, with its
/// measure pinned to the macOS release. A pop-up's menu opens and is read
/// where the main queue runs: in a synchronous test, or in a hosted part an
/// async test hands to the run loop, while a read in an async test's body
/// fails at once saying why.
@MainActor
final class AccessibilityTestSupportTests: XCTestCase {

    /// The label every check below expects of a stepper.
    private nonisolated static let stepperLabel = "Pause length"

    // MARK: - Read as an Accessibility Client

    /// A labelled stepper passes the label check that the tests of hosted
    /// controls make, so the failure in the next test comes from the missing
    /// label and not from the harness.
    func testALabelledStepperPassesTheLabelCheck() throws {
        try withHostedControls(LoneStepper(label: Self.stepperLabel)) { controls in
            XCTAssertEqual(steppers(in: controls).map(\.label), [Self.stepperLabel])
        }
    }

    /// A stepper deliberately left without a label fails the same label
    /// check, here as an expected failure.
    func testAnUnlabelledStepperStillFailsTheLabelCheck() throws {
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

    /// The form's controls are listed as VoiceOver lands on them, each with
    /// its role, name, and value, and answer a test's reads and presses as an
    /// in-process element did: a pop-up's value, a checkbox's press, a
    /// dimmed checkbox, a stepper's increment, and a button's press and
    /// custom action, found by its label and by its identifier.
    func testAHostedFormsControlsAreReadAsAccessibleControls() throws {
        let model = ClientFormModel()
        try withHostedControls(ClientForm(model: model)) { controls in
            let harbour = try control(labelled: "Harbour", in: controls)
            XCTAssertEqual(harbour.role, .popUpButton)
            XCTAssertEqual(harbour.element.accessibilityValue() as? String, "North Pier")
            let lights = try control(labelled: "Lights on", in: controls)
            XCTAssertEqual(lights.role, .checkBox)
            XCTAssertEqual((lights.element.accessibilityValue() as? NSNumber)?.boolValue, false)
            XCTAssertTrue(lights.element.accessibilityPerformPress())
            XCTAssertTrue(waitUntil { model.lightsOn }, "the press did not reach the checkbox's binding")
            let bell = try control(labelled: "Bell rung", in: controls)
            XCTAssertFalse(bell.element.isAccessibilityEnabled(), "the second checkbox is dimmed")

            let rope = try control(labelled: "Rope", in: controls)
            XCTAssertEqual(rope.role, .incrementor)
            XCTAssertTrue(rope.element.accessibilityPerformIncrement())
            XCTAssertTrue(waitUntil { model.rope == 1 }, "the increment did not reach the stepper's binding")

            let ring = try control(labelled: "Ring", in: controls)
            XCTAssertEqual(ring.role, .button)
            XCTAssertEqual(ring.element.accessibilityCustomActions().map(\.name), ["Ring twice"])
            XCTAssertTrue(ring.element.accessibilityCustomActions().first?.perform() ?? false)
            XCTAssertTrue(waitUntil { model.rings == 2 }, "the custom action did not ring twice")
            XCTAssertTrue(ring.element.accessibilityPerformPress())
            XCTAssertTrue(waitUntil { model.rings == 3 }, "the press did not ring once")
        }
    }

    /// An element is found by its label and by its identifier in the window
    /// that holds a hosted view, with the label VoiceOver speaks.
    func testElementsAreFoundByLabelAndByIdentifier() {
        let model = ClientFormModel()
        withHostedView(ClientForm(model: model), until: { !self.accessibilityElements(identified: "harbour-ring", in: $0).isEmpty }) { hosting in
            XCTAssertEqual(accessibilityElements(identified: "harbour-ring", in: hosting).map { $0.accessibilityLabel() }, ["Ring"])
            XCTAssertEqual(accessibilityElements(labelled: "Ring", in: hosting).map { $0.accessibilityIdentifier() }, ["harbour-ring"])
            XCTAssertTrue(accessibilityElements(labelled: "No such control", in: hosting).isEmpty)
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
    /// The stepper's value.
    @Published var rope = 0
    /// How many times the button's bell was rung: once for a press, twice
    /// for its custom action.
    @Published var rings = 0
}

/// A form of the controls SwiftUI draws itself from macOS 27 on, as the
/// settings tabs and sheets draw theirs: a menu picker, two checkboxes (the
/// second dimmed), a radio group, a slider, a stepper, and a button with a
/// custom action, in a frame of the hosting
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
            Stepper("Rope", value: $model.rope, in: 0...5)
                .accessibilityLabel("Rope")
            Button("Ring") { model.rings += 1 }
                .accessibilityAction(named: "Ring twice") { model.rings += 2 }
                .accessibilityIdentifier("harbour-ring")
        }
        .formStyle(.grouped)
        .frame(width: 450, height: 600)
    }
}
