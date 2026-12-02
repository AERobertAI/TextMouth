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
/// measure pinned to the macOS release. A pop-up's menu is opened, read, and
/// chosen in a synchronous test and in an async test's body alike.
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

    /// A text field named by its placeholder alone is named so only while it
    /// is empty, as VoiceOver speaks a placeholder only then: filled, it has
    /// no name, and a label check of it fails (REV13).
    func testAPlaceholderNamesOnlyAnEmptyField() {
        for (text, expected) in [("", "Hours"), ("12", "")] {
            withHostedView(PlaceholderField(text: text), until: { self.clientControls(in: $0).contains { $0.role == "AXTextField" } }) { hosting in
                let field = clientControls(in: hosting).first { $0.role == "AXTextField" }
                XCTAssertEqual(field?.label, expected, "a field holding \(text.debugDescription)")
            }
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

    /// A pop-up's items are read, and one chosen, from an async test's body,
    /// where turning the run loop never runs the main queue, as the nine
    /// async pop-up tests of TL33 read theirs: the menu opens, the read takes
    /// it from the run loop's timers rather than the main queue, and the
    /// choice reaches the binding. On a GitHub runner only, since a menu opens
    /// on the screen.
    func testAPopUpsMenuIsReadAndChosenFromAnAsyncTestsBody() async throws {
        try skipUnlessMenusMayOpen()
        // Past a suspension, an async test runs as jobs of the main queue.
        await Task.yield()
        XCTAssertFalse(
            mainQueueRunsWhileTurning(),
            "the read must be checked where the main queue cannot run, as in an async test's body"
        )
        checkTheMenuIsReadAndChosen()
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

    // MARK: - Checker's Probes (temporary, GitHub only)

    /// Prints, under `AXCHECK_PROBE:`, the custom actions the accessibility
    /// server lists for elements that define three or four actions each way
    /// SwiftUI offers, and for an AppKit button given its actions directly;
    /// the same elements read in-process where AppKit exposes them; and which
    /// handler the server's first listed action runs. Asserts nothing.
    func testProbeActionOrder() throws {
        try TestMachine.skipUnlessGitHubRunner("A probe of hosted views for the checker")
        let log = ActionProbeLog()
        withHostedView(ActionOrderProbe(log: log), size: NSSize(width: 450, height: 600), until: {
            self.clientElements(in: $0).contains { $0.accessibilityLabel() == "Probe V9" }
        }) { hosting in
            print("AXCHECK_PROBE: macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
            for element in clientElements(in: hosting) where element.accessibilityLabel()?.hasPrefix("Probe V") == true {
                print("AXCHECK_PROBE: server \(element.accessibilityLabel() ?? "") \(element.role): \(probeActionNames(of: element))")
                // The newer attribute an element may list its custom actions
                // in, which VoiceOver could read in place of the action names.
                let customActions = element.attribute("AXCustomActions").map { "\($0)" } ?? "none"
                print("AXCHECK_PROBE: AXCustomActions \(element.accessibilityLabel() ?? ""): \(customActions.replacingOccurrences(of: "\n", with: " / "))")
            }
            for line in probeInProcessActions(in: hosting) {
                print("AXCHECK_PROBE: in-process \(line)")
            }
            if let element = clientElements(in: hosting).first(where: { $0.accessibilityLabel() == "Probe V2" }),
               let first = element.accessibilityCustomActions().first {
                let performed = first.perform()
                _ = waitUntil(timeout: 1) { !log.ran.isEmpty }
                print("AXCHECK_PROBE: V2 server's first action \(first.name) performed \(performed), ran \(log.ran)")
            }
        }
    }

    /// Prints, under `AXCHECK_PROBE:`, where the server puts a hint given to
    /// a slider each way, beside a checkbox's, a stepper's, and a pop-up's:
    /// the role description, help, description, title, and value
    /// description of each. Asserts nothing.
    func testProbeSliderHints() throws {
        try TestMachine.skipUnlessGitHubRunner("A probe of hosted views for the checker")
        withHostedView(HintProbe(), size: NSSize(width: 450, height: 600), until: { !self.clientSliders(in: $0).isEmpty }) { hosting in
            _ = waitUntil(timeout: 1) { false }
            for element in clientElements(in: hosting) where element.label.hasPrefix("Probe H") {
                print(
                    "AXCHECK_PROBE: hint \(element.label) \(element.role)/\(element.subrole) "
                        + "roleDescription=\(element.roleDescription.debugDescription) help=\(element.text(kAXHelpAttribute).debugDescription) "
                        + "description=\(element.text(kAXDescriptionAttribute).debugDescription) title=\(element.text(kAXTitleAttribute).debugDescription) "
                        + "value=\(element.value.debugDescription) valueDescription=\(element.text(kAXValueDescriptionAttribute).debugDescription) "
                        + "actions=\(probeActionNames(of: element))"
                )
            }
        }
    }

    /// Prints, under `AXCHECK_PROBE:`, every element below scroll areas
    /// holding a long text that can be selected, one that cannot, and rows of
    /// a label beside a value that can or cannot be selected, each with its
    /// role, words, length, place, actions, and attribute names. Asserts
    /// nothing.
    func testProbeSelectableText() throws {
        try TestMachine.skipUnlessGitHubRunner("A probe of hosted views for the checker")
        withHostedView(SelectableTextProbe(), size: NSSize(width: 450, height: 600), until: {
            self.clientElements(in: $0).contains { $0.role == "AXScrollArea" }
        }) { hosting in
            _ = waitUntil(timeout: 1) { false }
            for element in clientElements(in: hosting) where element.label.hasPrefix("Probe T") {
                for line in probeTree(element, depth: 0) {
                    print("AXCHECK_PROBE: text \(line)")
                }
            }
        }
    }

    /// Prints, under `AXCHECK_PROBE:`, whether a hosted view's `onAppear` and
    /// `task` run while a synchronous test waits. Asserts nothing.
    func testProbeTaskInASynchronousTest() throws {
        try TestMachine.skipUnlessGitHubRunner("A probe of hosted views for the checker")
        probeTask(in: "a synchronous test")
    }

    /// The same, in an async test's body before it has suspended.
    func testProbeTaskInAnAsyncTestBeforeAnySuspension() async throws {
        try TestMachine.skipUnlessGitHubRunner("A probe of hosted views for the checker")
        probeTask(in: "an async test before any suspension")
    }

    /// The same, in an async test's body after it has suspended once.
    func testProbeTaskInAnAsyncTestAfterASuspension() async throws {
        try TestMachine.skipUnlessGitHubRunner("A probe of hosted views for the checker")
        await Task.yield()
        probeTask(in: "an async test after a suspension")
    }

    /// Hosts `TaskProbeView` and prints whether the main queue, its
    /// `onAppear`, and its `task` run within 3 seconds each, in `context`.
    private func probeTask(in context: String) {
        let mainQueueRuns = mainQueueRunsWhileTurning()
        let model = TaskProbeModel()
        withHostedView(TaskProbeView(model: model), until: { _ in true }) { hosting in
            let appeared = waitUntil(timeout: 3) {
                hosting.layoutSubtreeIfNeeded()
                return model.appeared
            }
            let taskRan = waitUntil(timeout: 3) {
                hosting.layoutSubtreeIfNeeded()
                return model.taskRan
            }
            print("AXCHECK_PROBE: task in \(context): main queue runs \(mainQueueRuns), onAppear \(appeared), task \(taskRan)")
        }
    }

    /// The action names the server lists for `element`, as it lists them,
    /// each on one line.
    private func probeActionNames(of element: ClientControl) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element.element, &names) == .success, let listed = names as? [String] else { return [] }
        return listed.map { $0.replacingOccurrences(of: "\n", with: " / ") }
    }

    /// The custom actions of each element labelled "Probe V…" below `root`,
    /// read in-process, where AppKit exposes the element there.
    private func probeInProcessActions(in root: Any, depth: Int = 0) -> [String] {
        guard depth < 40, let node = root as? NSAccessibilityProtocol else { return [] }
        var lines: [String] = []
        if let label = node.accessibilityLabel(), label.hasPrefix("Probe V") {
            lines.append("\(label): \((node.accessibilityCustomActions() ?? []).map(\.name))")
        }
        for child in node.accessibilityChildren() ?? [] {
            lines += probeInProcessActions(in: child, depth: depth + 1)
        }
        return lines
    }

    /// `element` and every element below it, one line each, indented by
    /// depth: role, role description, description, title, the first words of
    /// the value and its length, the character count, the place, the
    /// actions, and the attribute names.
    private func probeTree(_ element: ClientControl, depth: Int) -> [String] {
        var attributeNames: CFArray?
        _ = AXUIElementCopyAttributeNames(element.element, &attributeNames)
        let names = ((attributeNames as? [String]) ?? []).sorted().joined(separator: ",")
        var parameterizedNames: CFArray?
        _ = AXUIElementCopyParameterizedAttributeNames(element.element, &parameterizedNames)
        let parameterized = ((parameterizedNames as? [String]) ?? []).sorted().joined(separator: ",")
        let value = element.value
        // The children VoiceOver moves through, where the element names them.
        let navigation = ((element.attribute("AXChildrenInNavigationOrder") as? [AXUIElement]) ?? [])
            .map { ClientControl(element: $0).role }
        let line = String(repeating: ". ", count: depth)
            + "navigation=\(navigation) "
            + "\(element.role)/\(element.subrole) roleDescription=\(element.roleDescription.debugDescription) "
            + "description=\(element.text(kAXDescriptionAttribute).debugDescription) title=\(element.text(kAXTitleAttribute).debugDescription) "
            + "value=\(String(value.prefix(24)).debugDescription) (\(value.utf16.count)) characters=\(element.text(kAXNumberOfCharactersAttribute)) "
            + "frame=\(element.frame) actions=\(probeActionNames(of: element)) attributes=\(names) parameterized=\(parameterized)"
        guard depth < 8 else { return [line] }
        return [line] + element.accessibilityChildren().flatMap { probeTree($0, depth: depth + 1) }
    }

    // MARK: - Helpers

    /// The steppers among `controls`.
    private func steppers(in controls: [AccessibleControl]) -> [AccessibleControl] {
        controls.filter { $0.role == .incrementor }
    }

    /// Whether a block queued on the main queue runs while this code turns
    /// the run loop for at most `timeout` seconds: it does in a synchronous
    /// test, and never in an async test's body, itself a job of the main
    /// queue, in which no turn of the run loop runs that queue (TL33).
    private func mainQueueRunsWhileTurning(within timeout: TimeInterval = 0.5) -> Bool {
        var ran = false
        DispatchQueue.main.async { ran = true }
        return waitUntil(timeout: timeout) { ran }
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

/// An AppKit text field holding `text`, whose only name is its placeholder,
/// "Hours", as the reader's Jump to Time fields once were (REV13).
private struct PlaceholderField: NSViewRepresentable {
    /// What the field holds.
    let text: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.placeholderString = "Hours"
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {}
}

// MARK: - The Checker's Probe Views (temporary)

/// The handlers the action probe's V2 actions ran, in order.
@MainActor
private final class ActionProbeLog {
    /// The names of the actions run so far.
    var ran: [String] = []
}

/// Elements that each define their custom actions one way SwiftUI offers, in
/// the order One, Two, Three (and Four), and an AppKit button given the same
/// actions directly, all in a frame of the hosting window's size.
private struct ActionOrderProbe: View {
    /// Where V2's handlers say they ran.
    let log: ActionProbeLog
    /// The names V2's, V5's, V7's, and V8's actions take, in order.
    private let names = ["One", "Two", "Three"]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("V1").accessibilityElement(children: .combine).accessibilityLabel("Probe V1")
                .accessibilityActions {
                    Button("One") {}
                    Button("Two") {}
                    Button("Three") {}
                }
            Text("V2").accessibilityElement(children: .combine).accessibilityLabel("Probe V2")
                .accessibilityActions {
                    ForEach(names, id: \.self) { name in
                        Button(name) { log.ran.append(name) }
                    }
                }
            Text("V3").accessibilityElement(children: .combine).accessibilityLabel("Probe V3")
                .accessibilityAction(named: Text("One")) {}
                .accessibilityAction(named: Text("Two")) {}
                .accessibilityAction(named: Text("Three")) {}
            Text("V4").accessibilityElement(children: .combine).accessibilityLabel("Probe V4")
                .accessibilityActions {
                    ForEach(["One", "Two"], id: \.self) { name in Button(name) {} }
                    ForEach(["Three", "Four"], id: \.self) { name in Button(name) {} }
                }
            HStack {
                Text("V5")
                Button("Inner") {}
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Probe V5")
            .accessibilityActions {
                ForEach(names, id: \.self) { name in Button(name) {} }
            }
            Text("V6").accessibilityElement(children: .combine).accessibilityLabel("Probe V6")
                .accessibilityActions {
                    Button("One") {}
                    Button("Two") {}
                }
                .accessibilityActions {
                    Button("Three") {}
                    Button("Four") {}
                }
            Text("V7").accessibilityLabel("Probe V7")
                .accessibilityActions {
                    ForEach(names, id: \.self) { name in Button(name) {} }
                }
            Button("V8") {}.accessibilityLabel("Probe V8")
                .accessibilityActions {
                    ForEach(names, id: \.self) { name in Button(name) {} }
                }
            AppKitActionsButton().frame(width: 120, height: 30)
        }
        .frame(width: 450, height: 600, alignment: .topLeading)
    }
}

/// An AppKit button labelled "Probe V9", given the custom actions One, Two,
/// and Three, in that order, through AppKit itself.
private struct AppKitActionsButton: NSViewRepresentable {
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "V9", target: nil, action: nil)
        button.setAccessibilityLabel("Probe V9")
        button.setAccessibilityCustomActions(["One", "Two", "Three"].map { name in
            NSAccessibilityCustomAction(name: name) { true }
        })
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {}
}

/// Sliders given a hint each way a view can be, beside a checkbox, a stepper,
/// and a pop-up given one, in a frame of the hosting window's size.
private struct HintProbe: View {
    @State private var level = 0.5
    @State private var isOn = false
    @State private var count = 1
    @State private var choice = 0

    var body: some View {
        Form {
            Slider(value: $level, in: 0...1, step: 0.1) { Text("Probe H1") }
                .accessibilityLabel("Probe H1").accessibilityValue("H1 value").accessibilityHint("Hint of H1")
            Slider(value: $level, in: 0...1, step: 0.1) { Text("Probe H2") }
                .accessibilityHint("Hint of H2")
            Slider(value: $level, in: 0...1, step: 0.1) { Text("Probe H3") }
                .accessibilityLabel("Probe H3").accessibilityValue("H3 value").help("Help of H3")
            Slider(value: $level, in: 0...1, step: 0.1) { Text("Probe H4") }
                .accessibilityHint("Hint of H4").accessibilityLabel("Probe H4").accessibilityValue("H4 value")
            Slider(value: $level, in: 0...1, step: 0.1) { Text("Probe H5") }
                .accessibilityLabel("Probe H5").accessibilityValue("H5 value")
            Slider(value: $level, in: 0...1) { Text("Probe H6") }
                .accessibilityLabel("Probe H6").accessibilityHint("Hint of H6")
            Toggle("Probe H7", isOn: $isOn).toggleStyle(.checkbox).accessibilityHint("Hint of H7")
            Stepper("Probe H8", value: $count, in: 0...5).accessibilityLabel("Probe H8").accessibilityHint("Hint of H8")
            Picker("Probe H9", selection: $choice) {
                Text("One").tag(0)
                Text("Two").tag(1)
            }
            .pickerStyle(.menu).accessibilityHint("Hint of H9")
            Slider(value: $level, in: 0...1, step: 0.1) { Text("H10") }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Probe H10").accessibilityValue("H10 value").accessibilityHint("Hint of H10")
            AppKitHintSlider().frame(width: 200, height: 24)
        }
        .formStyle(.grouped)
        .frame(width: 450, height: 600)
    }
}

/// An AppKit slider labelled "Probe H11", given its help through AppKit.
private struct AppKitHintSlider: NSViewRepresentable {
    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
        slider.setAccessibilityLabel("Probe H11")
        slider.setAccessibilityHelp("Help of H11")
        return slider
    }

    func updateNSView(_ nsView: NSSlider, context: Context) {}
}

/// A long text that can be selected and one that cannot, each in a scroll
/// area named as the reader names its own, and rows of a label beside a value
/// that can or cannot be selected, each read as one element.
private struct SelectableTextProbe: View {
    /// A few hundred words, as a window of a book's text.
    private let text = String(repeating: "The reader moves through the lines of the chapter. ", count: 40)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                Text(text).font(.body).padding().frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(height: 80)
            .accessibilityLabel("Probe T1 selectable")
            ScrollView {
                Text(text).font(.body).padding().frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.disabled)
            }
            .frame(height: 80)
            .accessibilityLabel("Probe T2 not selectable")
            HStack {
                Text("Duration")
                Text("1:04:00").textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Probe T3, selectable value")
            HStack {
                Text("Duration")
                Text("1:04:00")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Probe T4, plain value")
            ScrollView {
                Text(text).font(.body).padding().frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityElement(children: .combine)
            }
            .frame(height: 50)
            .accessibilityLabel("Probe T5 selectable, combined")
            ScrollView {
                Text(text).font(.body).padding().frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityElement(children: .contain)
            }
            .frame(height: 50)
            .accessibilityLabel("Probe T6 selectable, contained")
            ScrollView {
                Text(text).font(.body).padding().frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityRepresentation { Text(text) }
            }
            .frame(height: 50)
            .accessibilityLabel("Probe T7 selectable, represented as a text")
            ScrollView {
                Text(text).font(.body).padding().frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityHidden(true)
            }
            .frame(height: 50)
            .accessibilityLabel("Probe T8 selectable, hidden")
            ScrollView {
                Text(text).font(.body).padding().frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityElement(children: .ignore)
            }
            .frame(height: 50)
            .accessibilityLabel("Probe T9 selectable, children ignored")
            ScrollView {
                Text(text).font(.body).padding().frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityChildren { EmptyView() }
            }
            .frame(height: 50)
            .accessibilityLabel("Probe T10 selectable, no children")
        }
        .frame(width: 450, height: 600, alignment: .topLeading)
    }
}

/// Whether `TaskProbeView`'s `onAppear` and `task` have run.
@MainActor
private final class TaskProbeModel: ObservableObject {
    /// Set by the view's `onAppear`.
    @Published var appeared = false
    /// Set by the view's `task`.
    @Published var taskRan = false
}

/// A text whose `onAppear` and `task` each set a flag of `model`.
private struct TaskProbeView: View {
    @ObservedObject var model: TaskProbeModel

    var body: some View {
        Text("Task probe")
            .onAppear { model.appeared = true }
            .task { model.taskRan = true }
    }
}
