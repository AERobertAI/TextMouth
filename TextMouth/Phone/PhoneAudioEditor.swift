import Combine
import Foundation
import TextMouthBase

// The iPhone's audio editor in plain values (FR53, phase E1): the step its
// time display moves by, what VoiceOver reads of its two UIKit controls, its
// rotors, and its buttons. The screen (`PhoneAudioEditorView`, on iOS) only
// draws these and carries them out, so every word, trait, and move is checked
// by the Mac's tests. Each command is the Mac's own, run through
// `AudioEditorModel.perform(_:)`, and each name is the Mac's.

// MARK: - The Step

/// How far the time display moves at each swipe up or down: the Mac's three
/// skips, short, plain, and long (FR53, phase E1).
enum PhoneAudioEditorStep: Int, CaseIterable, Sendable {
    /// A tenth of a second: the Mac's short skip, for finding an edit point.
    case short
    /// One second: the Mac's skip, where the editor starts.
    case skip
    /// Ten seconds: the Mac's long skip.
    case long

    /// The step's length, in seconds.
    var seconds: TimeInterval {
        switch self {
        case .short: return 0.1
        case .skip: return 1
        case .long: return 10
        }
    }

    /// The Mac's command that moves back by this step.
    var back: ShortcutAction {
        switch self {
        case .short: return .editorSkipBackShort
        case .skip: return .editorSkipBack
        case .long: return .editorSkipBackLong
        }
    }

    /// The Mac's command that moves forward by this step.
    var forward: ShortcutAction {
        switch self {
        case .short: return .editorSkipForwardShort
        case .skip: return .editorSkipForward
        case .long: return .editorSkipForwardLong
        }
    }

    /// The step in words, as its control's value: "0.1 seconds", "1 second",
    /// "10 seconds", by the editor's own wording of a length.
    @MainActor
    var name: String {
        AudioEditorWording.spoken(seconds)
    }

    /// The next longer step, or this one when it is the longest: the control
    /// stops at its ends, as an adjustable control does.
    var longer: PhoneAudioEditorStep {
        PhoneAudioEditorStep(rawValue: rawValue + 1) ?? self
    }

    /// The next shorter step, or this one when it is the shortest.
    var shorter: PhoneAudioEditorStep {
        PhoneAudioEditorStep(rawValue: rawValue - 1) ?? self
    }

    /// The step a press of the control chooses: the next longer, and from the
    /// longest round to the shortest, so a touch without VoiceOver, which
    /// can't adjust, still reaches every step.
    var afterPress: PhoneAudioEditorStep {
        PhoneAudioEditorStep(rawValue: rawValue + 1) ?? .short
    }
}

// MARK: - Words

/// The few words the iPhone's editor has of its own; every other word on its
/// screen is the Mac's (`AudioEditorWording`).
@MainActor
enum PhoneAudioEditorWording {
    /// The time display's hint: what activating and adjusting it do. It
    /// names no gesture, as no hint does: VoiceOver adds its own words
    /// about adjusting.
    static var timeHint: String {
        // Translators: Hint of the time display of the iPhone's audio editor. Activating it plays or pauses the audio, and adjusting it moves the cursor. "The step" is the length chosen with the Step control after it.
        InterfaceText.line("phoneAudioEditor.timeHint", "Plays or pauses. Moves back or forward by the step.")
    }

    /// The label of the control that chooses the step.
    static var stepLabel: String {
        // Translators: Label of the control of the iPhone's audio editor that chooses how far the time display moves at each swipe: 0.1 seconds, 1 second, or 10 seconds.
        InterfaceText.line("phoneAudioEditor.stepLabel", "Step")
    }

    /// The step control's hint.
    static var stepHint: String {
        // Translators: Hint of the Step control of the iPhone's audio editor. "Position" is the label of the editor's time display.
        InterfaceText.line("phoneAudioEditor.stepHint", "Chooses how far Position moves.")
    }
}

// MARK: - The Two Controls

/// What VoiceOver reads of the editor's two UIKit controls, the time display
/// and the step, and the commands the time display offers on the Actions
/// rotor. Read at the moment VoiceOver asks (`PhoneControl`), so the time is
/// always the moment's and nothing is pushed while the audio plays.
@MainActor
enum PhoneAudioEditorControls {
    /// The commands the time display offers on the Actions rotor, the ones
    /// used most while moving, in the plan's order.
    static let timeActions: [ShortcutAction] = [
        .editorPlayPause, .editorMarkIn, .editorMarkOut, .editorPlaySelection,
        .editorCut, .editorUndo, .editorAddMarker,
    ]

    /// The time display: labeled as the Mac's, valued with the cursor's time
    /// of the audio's length in words, drawn as a clock, adjustable by the
    /// step, with its actions named as the Mac's buttons are now ("Undo Cut
    /// 2.5 Seconds"). Activating it plays or pauses, so it starts a media
    /// session, as the reader's Play does.
    static func time(of model: AudioEditorModel) -> PhoneControlDescription {
        PhoneControlDescription(
            label: AudioEditorWording.positionLabel,
            value: model.positionValue,
            hint: PhoneAudioEditorWording.timeHint,
            traits: [.button, .adjustable, .startsMediaSession],
            actions: timeActions.map { .editor($0, title: model.title(for: $0)) },
            visibleTitle: model.positionText
        )
    }

    /// The step control: its label, the step in words; adjustable, and a
    /// button, since a press chooses the next step.
    static func step(_ step: PhoneAudioEditorStep) -> PhoneControlDescription {
        PhoneControlDescription(
            label: PhoneAudioEditorWording.stepLabel,
            value: step.name,
            hint: PhoneAudioEditorWording.stepHint,
            traits: [.button, .adjustable]
        )
    }

    /// Does `action`, picked on the time display's Actions rotor: the
    /// editor's command it stands for. Any other action is not the editor's,
    /// and does nothing.
    static func perform(_ action: PhoneControlAction, on model: AudioEditorModel) {
        guard case .editor(let command, _) = action else { return }
        model.perform(command)
    }

    /// Moves `model`'s cursor one `step` forward, or back, by the Mac's own
    /// skip command, which says "At the start." or "At the end." when it
    /// can go no further and nothing otherwise: VoiceOver reads the new time.
    static func adjust(_ model: AudioEditorModel, by step: PhoneAudioEditorStep, forward: Bool) {
        model.perform(forward ? step.forward : step.back)
    }
}

// MARK: - The Rotors

/// One of the time display's own rotors (FR53, phase E1): a flick down lands
/// the cursor on the next chapter marker, marker, or pause, and a flick up on
/// the one before, said as the Mac's command says it.
enum PhoneAudioEditorRotor: CaseIterable, Sendable {
    /// From chapter marker to chapter marker.
    case chapters
    /// From marker to marker, in time order.
    case markers
    /// From pause to pause: to where the sound after each begins.
    case pauses

    /// The one switch the rotors sit behind. A rotor's search moves the
    /// cursor, so a search VoiceOver made when nobody flicked would move it
    /// unasked: the reader's rotors on Play stay off for that reason
    /// (`PhoneReaderView.playRotorsEnabled`). The editor's are on, as its
    /// brief asks, and this turns them off in one place if a phone shows it.
    static let areEnabled = true

    /// The rotor's name, the Mac's heading of the same list.
    @MainActor
    var name: String {
        switch self {
        case .chapters: return AudioEditorWording.chaptersHeading
        case .markers: return AudioEditorWording.markersHeading
        case .pauses: return AudioEditorWording.pausesHeading
        }
    }

    /// Where a rotor lands.
    enum Target: Equatable, Sendable {
        /// The chapter marker at this index of the model's chapters.
        case chapter(Int)
        /// The marker with this identity.
        case marker(UUID)
        /// Where the sound after this pause begins.
        case pause(AudioEditorPause)
    }

    /// The rotors `model` offers now, in order: each only while the audio has
    /// something of its kind, so no rotor leads nowhere; none while a
    /// punch-in records, when nothing may move.
    @MainActor
    static func offered(by model: AudioEditorModel) -> [PhoneAudioEditorRotor] {
        guard areEnabled, model.punchIn == nil else { return [] }
        return allCases.filter { rotor in
            switch rotor {
            case .chapters: return !model.chapters.isEmpty
            case .markers: return !model.markers.isEmpty
            case .pauses: return !model.pauses.isEmpty
            }
        }
    }

    /// Where this rotor lands from `model`'s cursor, forward or back: the
    /// first of its kind after the cursor, or the last before it, by the
    /// model's own tolerance, so a place the cursor is on is never landed on
    /// again. Nil with nothing that way, which is VoiceOver's boundary sound.
    @MainActor
    func target(in model: AudioEditorModel, forward: Bool) -> Target? {
        let cursor = model.cursor
        let tolerance = AudioEditorModel.timeTolerance
        /// Whether a place at `time` lies the way asked from the cursor.
        func lies(_ time: TimeInterval) -> Bool {
            forward ? time > cursor + tolerance : time < cursor - tolerance
        }
        switch self {
        case .chapters:
            let starts = model.chapters.map(\.start)
            let index = forward ? starts.firstIndex(where: lies) : starts.lastIndex(where: lies)
            return index.map(Target.chapter)
        case .markers:
            let ordered = model.orderedMarkers
            let marker = forward ? ordered.first { lies($0.time) } : ordered.last { lies($0.time) }
            return marker.map { .marker($0.id) }
        case .pauses:
            let pause = forward ? model.pauses.first { lies($0.end) } : model.pauses.last { lies($0.end) }
            return pause.map(Target.pause)
        }
    }

    /// Lands `model`'s cursor where this rotor leads, forward or back, saying
    /// where as the Mac's command does; returns whether it moved. Nothing
    /// moves, and nothing is said, with nothing that way or while a punch-in
    /// records.
    @MainActor
    func move(_ model: AudioEditorModel, forward: Bool) -> Bool {
        guard model.punchIn == nil, let target = target(in: model, forward: forward) else { return false }
        switch target {
        case .chapter(let index): model.goToChapter(index)
        case .marker(let id): model.goToMarker(id)
        case .pause(let pause): model.goToPause(pause)
        }
        return true
    }
}

// MARK: - The Buttons

/// One of the editor's command buttons as the iPhone draws it: the Mac's
/// command, its title now, what it does, and whether it can act.
struct PhoneAudioEditorButton: Identifiable, Equatable, Sendable {
    /// The Mac's command.
    let action: ShortcutAction
    /// The button's title now: "Undo Cut 2.5 Seconds".
    let title: String
    /// What it does, as its hint: the Mac's hint without its keyboard
    /// shortcuts, which few phones have a keyboard for.
    let hint: String
    /// Whether it can act now; a button that can't is dimmed.
    let isEnabled: Bool

    /// A screen has each command once.
    var id: String { action.rawValue }
}

/// A group of the editor's buttons under its heading, as the Mac's window
/// groups them.
struct PhoneAudioEditorButtonGroup: Identifiable, Equatable, Sendable {
    /// The Mac's heading: "Listen and Move", "Select and Mark", "Edit",
    /// "Save and Export".
    let heading: String
    /// The group's buttons, in the Mac's order.
    let buttons: [PhoneAudioEditorButton]

    /// Groups are told apart by their headings.
    var id: String { heading }

    /// The group's buttons in rows of `columns`, in order, the last row
    /// holding what is left: how the screen lays them out, every row made
    /// at once. A lazy grid makes only the rows on screen, and a button not
    /// yet made is in no rotor and no test's reading of the screen (train
    /// 1128-1111 found the first group's buttons alone).
    func rows(of columns: Int) -> [[PhoneAudioEditorButton]] {
        let width = max(1, columns)
        return stride(from: 0, to: buttons.count, by: width).map { start in
            Array(buttons[start..<min(start + width, buttons.count)])
        }
    }
}

/// The editor's buttons as values, and the object that keeps them current
/// for the screen without redrawing it as the audio plays.
@MainActor
enum PhoneAudioEditorButtons {
    /// The Mac's groups of commands (`AudioEditorView.groups`): every
    /// command of the Mac's window has its button on the phone, Punch In
    /// among them since the iPhone records (phase E3). It records from the
    /// microphone the New Recording screen remembers, or else iOS's own
    /// choice, and says which before it begins.
    static var commandLists: [AudioEditorCommandList] {
        AudioEditorView.groups
    }

    /// The groups of buttons for `model` as it is now.
    static func groups(for model: AudioEditorModel) -> [PhoneAudioEditorButtonGroup] {
        commandLists.map { list in
            PhoneAudioEditorButtonGroup(
                heading: list.heading,
                buttons: list.actions.map { button(for: $0, in: model) }
            )
        }
    }

    /// The button of `action` for `model` as it is now. Undo's hint adds why
    /// it can't, and Revert's why not, as the Mac's do.
    static func button(for action: ShortcutAction, in model: AudioEditorModel) -> PhoneAudioEditorButton {
        PhoneAudioEditorButton(
            action: action,
            title: model.title(for: action),
            hint: model.hint(for: action, namingShortcuts: false),
            isEnabled: model.canPerform(action)
        )
    }
}

// MARK: - A Keyboard's Keys

/// One key of a hardware keyboard that runs one of the editor's commands
/// (FR53, phase E3): the Mac's shortcut, for an iPad with a keyboard.
struct PhoneAudioEditorKey: Identifiable, Hashable, Sendable {
    /// The Mac's command.
    let action: ShortcutAction
    /// The key and its modifiers, pressed once.
    let binding: KeyBinding

    /// The key press itself, which tells keys apart: the key, then a letter
    /// for each modifier held.
    var id: String {
        PhoneAudioEditorKeys.stroke(of: binding)
    }
}

/// The editor's keys for a hardware keyboard: the Mac's shortcut list, read
/// from the same preferences, so a key means on an iPad what it means on
/// the Mac.
enum PhoneAudioEditorKeys {
    /// A binding's key press as one word: its key, then C, O, S, and T for
    /// Command, Option, Shift, and Control held.
    static func stroke(of binding: KeyBinding) -> String {
        let modifiers = [(binding.command, "C"), (binding.option, "O"), (binding.shift, "S"), (binding.control, "T")]
        return binding.key + "|" + modifiers.filter(\.0).map(\.1).joined() // l10n: no (an identity for a key press, never shown)
    }

    /// The keys that run `actions`, by `bindings`, in the actions' order: each
    /// binding pressed once, since a double press needs the Mac's timing of
    /// two presses, which a phone's key commands have not; and each key
    /// press once, for the first command that holds it.
    static func keys(for actions: [ShortcutAction], bindings: [ShortcutAction: [KeyBinding]]) -> [PhoneAudioEditorKey] {
        var taken: Set<String> = []
        var keys: [PhoneAudioEditorKey] = []
        for action in actions {
            for binding in bindings[action] ?? [] where !binding.isDoublePress {
                guard taken.insert(stroke(of: binding)).inserted else { continue }
                keys.append(PhoneAudioEditorKey(action: action, binding: binding))
            }
        }
        return keys
    }
}

/// Keeps the editor's buttons for its screen (FR53, phase E1): the groups as
/// values that change only when a title, a hint, or what can act changes,
/// never as the cursor moves, so the list of buttons under VoiceOver's focus
/// is not redrawn ten times a second while the audio plays (the rule the
/// Library's rows follow, the engineering review's F11). It also holds the
/// step the time display moves by.
@MainActor
final class PhoneAudioEditorScreen: ObservableObject, Identifiable {
    /// The groups of buttons, as they are now.
    @Published private(set) var groups: [PhoneAudioEditorButtonGroup]
    /// The step the time display moves by; the Mac's one-second skip at
    /// first. Not published: the step's control reads it when VoiceOver
    /// asks, and redraws its own title.
    var step: PhoneAudioEditorStep = .skip

    /// The editor's model.
    let model: AudioEditorModel
    /// The keys of a hardware keyboard that run the screen's commands, read
    /// once as the editor opens: the Mac's shortcuts in force (phase E3).
    let keys: [PhoneAudioEditorKey]
    /// Follows the model's changes.
    private var changes: AnyCancellable?

    /// A screen over `model`, its buttons current from the start.
    init(model: AudioEditorModel) {
        self.model = model
        groups = PhoneAudioEditorButtons.groups(for: model)
        keys = PhoneAudioEditorKeys.keys(
            for: PhoneAudioEditorButtons.commandLists.flatMap(\.actions),
            bindings: KeyboardShortcutManager.bindingsPreference.read(from: model.store)
        )
        // The model says it will change before it does, so the buttons are
        // read a turn later, once it has.
        changes = model.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                // Delivered on the main queue, which is the main actor's.
                MainActor.assumeIsolated { self?.refresh() }
            }
    }

    /// Reads the buttons again, and publishes them only if any changed.
    func refresh() {
        let now = PhoneAudioEditorButtons.groups(for: model)
        if now != groups {
            groups = now
        }
    }
}
