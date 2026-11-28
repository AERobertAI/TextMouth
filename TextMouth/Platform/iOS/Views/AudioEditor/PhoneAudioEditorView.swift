import SwiftUI
import UIKit

/// The audio editor's screen on the iPhone (FR53, phase E1): one audio file
/// of a book, edited with VoiceOver first.
///
/// In VoiceOver's order: the title, the Mac's window title, as the screen's
/// heading; Close; the time display, where VoiceOver starts, the screen's
/// one element to scrub with; the step it moves by; the status line; the
/// line repeating the last announcement, for a braille display; then every
/// command of the Mac's window as a button, under the Mac's four headings,
/// so the Headings rotor moves from group to group.
///
/// The time display is the reader's UIKit control (`PhoneControl`), whose
/// words are computed when VoiceOver asks, so a swipe up or down reads the
/// new time and not the old. Its Actions rotor holds the commands used most
/// while moving, and its own rotors land the cursor on chapters, markers,
/// and pauses (`PhoneAudioEditorControls`, `PhoneAudioEditorRotor`).
///
/// The view is thin: the Mac's model does every command and says what it
/// did, once; the plain values in `PhoneAudioEditor.swift` decide every word
/// here. The list of buttons is redrawn only when a title or what can act
/// changes (`PhoneAudioEditorScreen`), never as the cursor moves.
///
/// Nothing here has run on an iPhone. Unverified, and on the hand-check
/// list: that VoiceOver lands on the time display as the screen opens and
/// after each sheet; what it reads after a rotor's move; and that the half
/// second played after a move does not cover the new time's reading.
struct PhoneAudioEditorView: View {
    /// The editor's buttons and its step.
    @ObservedObject var screen: PhoneAudioEditorScreen
    /// The hub that opened the editor, and closes it.
    let hub: PhoneAudioEditorHub

    /// Where VoiceOver's focus is sent on this screen.
    @State private var focus = PhoneAudioEditorFocus()

    /// The Mac's model, which does every command.
    private var model: AudioEditorModel { screen.model }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PhoneAudioEditorTimeDisplay(model: model, screen: screen, focus: focus)
                    stepControl
                    PhoneAudioEditorStatusLines(model: model)
                    ForEach(screen.groups) { group in
                        PhoneAudioEditorButtonGroupView(group: group) { hub.perform($0) }
                            .equatable()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            // The Mac's window title, book and track, as the screen's heading.
            .navigationTitle(model.windowTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: AudioEditorWording.closeButton) { hub.requestClose() }
            }
        }
        // VoiceOver's escape (the two-finger scrub) is Close.
        .accessibilityAction(.escape) { hub.requestClose() }
        .modifier(PhoneAudioEditorSheets(
            model: model, hub: hub, keys: screen.keys, sheetClosed: { focus.focusTime(screenChanged: false) }
        ))
        // Once, as the screen opens: VoiceOver starts on the time display,
        // as it does in the Mac's window.
        .task {
            focus.focusTime(screenChanged: true)
        }
    }

    /// The step the time display moves by: adjustable, and a press chooses
    /// the next. Its title shows the step for a sighted helper.
    private var stepControl: some View {
        PhoneControl(
            describe: { [screen] in PhoneAudioEditorControls.step(screen.step) },
            activate: { [screen] in screen.step = screen.step.afterPress },
            increment: { [screen] in screen.step = screen.step.longer },
            decrement: { [screen] in screen.step = screen.step.shorter },
            showsValue: true
        )
    }
}

// MARK: - Focus

/// Sends VoiceOver's focus to the editor's time display: as the screen
/// opens, and as each of its sheets closes, a moment later, since a request
/// made at once is lost to the system's own work (`PhoneFocusPolicy`'s
/// figure). The view is held weakly: the screen that goes takes it.
@MainActor
private final class PhoneAudioEditorFocus {
    /// The time display's view, once made.
    weak var timeView: UIView?

    /// Asks for focus on the time display after the phone's usual wait: by a
    /// screen change as the editor opens, and a layout change afterwards.
    func focusTime(screenChanged: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + PhoneFocusPolicy.screenChangedDelay) { [weak self] in
            MainActor.assumeIsolated {
                guard let view = self?.timeView else { return }
                UIAccessibility.post(notification: screenChanged ? .screenChanged : .layoutChanged, argument: view)
            }
        }
    }
}

// MARK: - The Time Display

/// The time display: the reader's UIKit control over the cursor's time. It
/// observes the model only to redraw its clock for a sighted helper;
/// VoiceOver asks for its words when it reads.
private struct PhoneAudioEditorTimeDisplay: View {
    /// The editor's model, whose cursor the clock follows.
    @ObservedObject var model: AudioEditorModel
    /// The editor's step.
    let screen: PhoneAudioEditorScreen
    /// Where the control's view is kept for focus.
    let focus: PhoneAudioEditorFocus

    /// The control's height, large enough to find by touch, as Play's is.
    @ScaledMetric(relativeTo: .title2) private var height: CGFloat = 88

    var body: some View {
        PhoneControl(
            describe: { [model] in PhoneAudioEditorControls.time(of: model) },
            activate: { [model] in model.perform(.editorPlayPause) },
            increment: { [model, screen] in PhoneAudioEditorControls.adjust(model, by: screen.step, forward: true) },
            decrement: { [model, screen] in PhoneAudioEditorControls.adjust(model, by: screen.step, forward: false) },
            perform: { [model] action in PhoneAudioEditorControls.perform(action, on: model) },
            rotors: { [model] element in Self.rotors(on: element, model: model) },
            viewChanged: { [focus] view in focus.timeView = view }
        )
        .frame(minHeight: height)
    }

    /// The time display's own rotors, made when VoiceOver asks: Chapters,
    /// Markers, and Pauses, each only while the audio has some. A flick down
    /// lands the cursor on the next, and a flick up on the one before, said
    /// as the Mac's command says it; each returns the time display itself,
    /// so focus stays there, or nil with nothing that way, which is
    /// VoiceOver's boundary sound.
    private static func rotors(on element: UIView, model: AudioEditorModel) -> [UIAccessibilityCustomRotor] {
        PhoneAudioEditorRotor.offered(by: model).map { rotor in
            UIAccessibilityCustomRotor(name: rotor.name) { [weak element, weak model] predicate in
                guard let element, let model else { return nil }
                let moved = rotor.move(model, forward: predicate.searchDirection == .next)
                return moved ? UIAccessibilityCustomRotorItemResult(targetElement: element, targetRange: nil) : nil
            }
        }
    }
}

// MARK: - The Status Lines

/// The status line and the line repeating the last announcement, as the
/// Mac's window has them: each one element, read when VoiceOver moves to it
/// and never spoken on its own. With the waveform under them, for sighted
/// helpers, which VoiceOver never meets.
private struct PhoneAudioEditorStatusLines: View {
    /// The editor's model.
    @ObservedObject var model: AudioEditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.statusSentence)
                .phonePrimaryText()
                .phoneWholeWords()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AudioEditorWording.statusLabel)
                .accessibilityValue(model.statusSentence)
            if !model.lastMessage.isEmpty {
                Text(model.lastMessage)
                    .phoneSecondaryText()
                    .phoneWholeWords()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(AudioEditorWording.messageLabel)
                    .accessibilityValue(model.lastMessage)
            }
            AudioEditorWaveform(
                levels: model.levels,
                duration: model.duration,
                cursor: model.cursor,
                selection: model.selection,
                chapters: model.chapters.map(\.start),
                markers: model.markers.map(\.time)
            )
            .accessibilityHidden(true)
        }
    }
}

// MARK: - The Buttons

/// A group of the editor's buttons under its heading: two to a row, and one
/// at the accessibility text sizes, every row made at once, so each button
/// is VoiceOver's from the start (`PhoneAudioEditorButtonGroup.rows(of:)`).
/// It compares by its values alone, so it is redrawn only when a title, a
/// hint, or what can act changes.
private struct PhoneAudioEditorButtonGroupView: View, Equatable {
    /// The group's heading and buttons.
    let group: PhoneAudioEditorButtonGroup
    /// Runs a button's command.
    let perform: (ShortcutAction) -> Void

    /// At accessibility text sizes a row holds one button.
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.heading)
                .font(.headline)
                .phonePrimaryText()
                .accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(group.rows(of: typeSize.isAccessibilitySize ? 1 : 2), id: \.first?.id) { row in
                    GridRow {
                        ForEach(row) { button in
                            commandButton(button)
                        }
                    }
                }
            }
        }
    }

    /// One command's button: its title at full contrast while it can act,
    /// and in the system's gray while dimmed (`PhoneTextColor`), never cut,
    /// with what it does as its hint.
    private func commandButton(_ button: PhoneAudioEditorButton) -> some View {
        Button {
            perform(button.action)
        } label: {
            Text(button.title)
                .phonePrimaryText()
                .phoneWholeWords()
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
        .disabled(!button.isEnabled)
        .accessibilityHint(button.hint)
    }

    /// Groups compare by their values alone; the closure acts on the model
    /// as it is when a button is pressed.
    nonisolated static func == (lhs: PhoneAudioEditorButtonGroupView, rhs: PhoneAudioEditorButtonGroupView) -> Bool {
        lhs.group == rhs.group
    }
}

// MARK: - A Keyboard's Keys

/// The editor's commands for a hardware keyboard, an iPad's first (FR53,
/// phase E3): one button for each of the Mac's shortcuts, drawn nowhere and
/// hidden from VoiceOver, there only so the system gives it its key. Each
/// runs the command its button on the screen runs. With a sheet or a
/// question over the screen the keys are off, so a letter typed there is
/// never a command here.
///
/// Nothing here has run on an iPad. Unverified, and on the hand-check list:
/// that a key reaches its command while VoiceOver's focus is on the time
/// display, and that Space still activates the focused control when Full
/// Keyboard Access is on.
private struct PhoneAudioEditorKeyCommands: View, Equatable {
    /// The keys and their commands.
    let keys: [PhoneAudioEditorKey]
    /// Whether the keys act now.
    let isOn: Bool
    /// Runs a key's command.
    let perform: (ShortcutAction) -> Void

    var body: some View {
        ZStack {
            ForEach(keys) { key in
                if let equivalent = Self.equivalent(of: key.binding) {
                    // Never drawn or read: there for its key alone.
                    Button {
                        perform(key.action)
                    } label: {
                        EmptyView()
                    }
                    .keyboardShortcut(equivalent, modifiers: Self.modifiers(of: key.binding))
                }
            }
        }
        .disabled(!isOn)
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// SwiftUI's key for `binding`'s key: the named keys by their names, as
    /// the shortcut list spells them, and any other key by its one
    /// character; nil for a key SwiftUI has no name for, which gets no
    /// command here.
    static func equivalent(of binding: KeyBinding) -> KeyEquivalent? {
        switch binding.key {
        case "space": return .space
        case "tab": return .tab
        case "return": return .return
        case "delete": return .delete
        case "escape": return .escape
        case "leftArrow": return .leftArrow
        case "rightArrow": return .rightArrow
        case "upArrow": return .upArrow
        case "downArrow": return .downArrow
        default:
            guard binding.key.count == 1, let character = binding.key.first else { return nil }
            return KeyEquivalent(character)
        }
    }

    /// SwiftUI's modifiers for `binding`'s.
    static func modifiers(of binding: KeyBinding) -> EventModifiers {
        var modifiers: EventModifiers = []
        if binding.command { modifiers.insert(.command) }
        if binding.option { modifiers.insert(.option) }
        if binding.shift { modifiers.insert(.shift) }
        if binding.control { modifiers.insert(.control) }
        return modifiers
    }

    /// The commands compare by their keys and whether they act.
    nonisolated static func == (lhs: PhoneAudioEditorKeyCommands, rhs: PhoneAudioEditorKeyCommands) -> Bool {
        lhs.keys == rhs.keys && lhs.isOn == rhs.isOn
    }
}

// MARK: - Sheets and Questions

/// What the editor shows over itself: the Mac's own sheets (a question with
/// one field, the list of markers and pauses, Apply Filter, a save's
/// progress, Export, Audio Info), the Mac's question before Revert to
/// Original, and the question about unsaved edits as the editor closes. One
/// modifier observes the model for them, so the screen under it is not
/// redrawn as the cursor moves.
private struct PhoneAudioEditorSheets: ViewModifier {
    /// The editor's model, whose sheet shows.
    @ObservedObject var model: AudioEditorModel
    /// The hub, which asks about unsaved edits as the editor closes.
    @ObservedObject var hub: PhoneAudioEditorHub
    /// The keys of a hardware keyboard that run the screen's commands.
    let keys: [PhoneAudioEditorKey]
    /// Called once a sheet has closed, to send focus back.
    let sheetClosed: () -> Void

    /// Whether nothing is over the editor's screen, so a key press is the
    /// screen's: under a sheet or a question, the keys are that one's.
    private var screenIsInFront: Bool {
        model.sheet == nil && !model.confirmingRevert && !hub.isAskingAboutUnsavedEdits
    }

    func body(content: Content) -> some View {
        content
            .background {
                PhoneAudioEditorKeyCommands(keys: keys, isOn: screenIsInFront) { hub.perform($0) }
                    .equatable()
            }
            .sheet(item: $model.sheet, onDismiss: { sheetClosed() }) { sheet in
                sheetView(sheet)
            }
            .alert(AudioEditorWording.revertQuestion, isPresented: $model.confirmingRevert) {
                Button(AudioEditorWording.revertButton, role: .destructive) {
                    Task { await model.revertToOriginal() }
                }
                Button(AudioEditorWording.cancelButton, role: .cancel) {}
            } message: {
                Text(AudioEditorWording.revertExplanation(model.session.list.cursor, markers: model.markers.count))
            }
            // Save, Discard, or Cancel, in the Mac's words.
            .alert(AudioEditorWording.closeQuestion(book: model.bookTitle), isPresented: $hub.isAskingAboutUnsavedEdits) {
                Button(AudioEditorWording.saveButton) {
                    Task { await hub.answerUnsavedEdits(.save) }
                }
                Button(AudioEditorWording.discardButton, role: .destructive) {
                    Task { await hub.answerUnsavedEdits(.discard) }
                }
                Button(AudioEditorWording.cancelButton, role: .cancel) {}
            } message: {
                Text(AudioEditorWording.closeExplanation)
            }
    }

    /// The Mac's sheet for `sheet`.
    @ViewBuilder
    private func sheetView(_ sheet: AudioEditorSheet) -> some View {
        switch sheet {
        case .prompt(let prompt):
            AudioEditorPromptSheet(
                prompt: prompt,
                initialText: model.initialText(for: prompt),
                submit: { model.answer(prompt, with: $0) },
                cancel: { model.sheet = nil }
            )
        case .markers:
            AudioEditorMarkersSheet(model: model)
        case .filter:
            AudioEditorFilterSheet(model: model)
        case .progress:
            AudioEditorProgressSheet(model: model)
        case .export:
            AudioEditorExportSheet(model: model)
        case .info:
            AudioEditorInfoSheet(model: model)
        }
    }
}
