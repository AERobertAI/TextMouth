import Foundation

/// The traits a reader control has, as VoiceOver hears them. A plain set of
/// the phone's own, since UIKit's `UIAccessibilityTraits` doesn't exist on the
/// Mac, where these are tested; `PhoneControl`, on iOS, maps each one to
/// UIKit's trait of the same name.
struct PhoneControlTraits: OptionSet, Hashable, Sendable {
    let rawValue: Int

    /// Activating it does something: VoiceOver says "button".
    static let button = PhoneControlTraits(rawValue: 1 << 0)
    /// Swiping up or down on it adjusts it: VoiceOver says "adjustable".
    static let adjustable = PhoneControlTraits(rawValue: 1 << 1)
    /// Activating it starts audio the app plays, which VoiceOver shouldn't
    /// talk over (UIKit's `startsMediaSession`).
    static let startsMediaSession = PhoneControlTraits(rawValue: 1 << 2)
    /// Text that doesn't change by itself (UIKit's `staticText`).
    static let staticText = PhoneControlTraits(rawValue: 1 << 3)
}

/// A custom action a reader control offers on VoiceOver's Actions rotor.
enum PhoneControlAction: Equatable, Hashable, Sendable {
    /// Where Am I?'s full summary, the Mac's `ShortcutAction.whereAmIFull`.
    case whereAmIFullSummary
    /// A second skip, named for its direction and actual step.
    case secondSkip(forward: Bool, unit: SkipUnit)
    /// Opens the reader's unit sheet for just one direction.
    case chooseStep(forward: Bool, unit: SkipUnit)
    /// The Mac's Copy Reading Position.
    case copyReadingPosition
    /// The Mac's Speak Info (`.brief`) and Speak Full Info (`.full`), on
    /// Book Actions, whose menu holds them too (FR86).
    case spokenInfo(SummaryDetail)
    /// The running sleep timer's Reset Timer, the Mac's: the timer starts
    /// again at its full length (FR55), on the Sleep Timer under Play.
    case resetSleepTimer
    /// The running sleep timer's Cancel Timer, the Mac's (FR55).
    case cancelSleepTimer
    /// One of the audio editor's commands, on its time display (FR53, phase
    /// E1), under the title its button has now: "Undo Cut 2.5 Seconds"; and
    /// whether it can act now, or its button is dimmed.
    case editor(ShortcutAction, title: String, canAct: Bool)

    /// The action's name, as VoiceOver reads it: the Mac's command names.
    @MainActor
    var name: String {
        switch self {
        case .secondSkip(let forward, let unit):
            return forward ? PhoneReaderVocabulary.skipForward(by: unit) : PhoneReaderVocabulary.skipBackward(by: unit)
        case .chooseStep(let forward, let unit):
            return unit.playbackMenuAccessibilityLabel(direction: forward ? .forward : .backward)
        case .whereAmIFullSummary: return ReaderWhereAmIToolbarButton.fullSummaryActionName
        case .copyReadingPosition: return ShortcutAction.copyReadingPosition.title
        case .spokenInfo(let detail): return PhoneSpeakInfo.title(of: detail)
        case .resetSleepTimer: return PhoneSleepTimerVocabulary.resetTimer
        case .cancelSleepTimer: return PhoneSleepTimerVocabulary.cancelTimer
        case .editor(_, let title, _): return title
        }
    }

    /// The shortcut action that does the same, whose keys the action is named
    /// with while a hardware keyboard is connected (FR22). Nil for one no key
    /// runs: a second skip is its skip's own key with Shift held, and the key
    /// of an editor's command that can't act now does nothing either (FR111).
    var shortcut: ShortcutAction? {
        switch self {
        case .whereAmIFullSummary: return .whereAmIFull
        case .copyReadingPosition: return .copyReadingPosition
        case .spokenInfo(let detail): return PhoneSpeakInfo.shortcut(of: detail)
        case .resetSleepTimer: return .restartSleepTimer
        case .editor(let command, _, let canAct): return canAct ? command : nil
        case .secondSkip, .chooseStep, .cancelSleepTimer: return nil
        }
    }
}

/// What adjusting a reader control does: VoiceOver's swipe up or down on an
/// element with the adjustable trait (`accessibilityIncrement()` and
/// `accessibilityDecrement()`). One value per adjustable control, so the
/// Mac's test host checks which control does what, and the reader's view only
/// carries it out.
enum PhoneControlAdjustment: Equatable, Hashable, Sendable {
    /// Play: up moves forward by the unit in force, down moves back.
    case move
    /// Navigation unit: steps through the units the book offers.
    case unit
    /// Speed: steps the book's speed.
    case speed
}

/// Everything VoiceOver reads of one reader control at one moment: its
/// label, value, hint, traits, and actions (the spec, under "The reader").
///
/// `PhoneReaderControls` makes one for a control and a plain state, so every
/// word and trait is tested on the Mac. `PhoneControl`, on iOS, asks for a
/// fresh one each time VoiceOver asks for any part of it, and holds nothing.
struct PhoneControlDescription: Equatable {
    /// What the control is: "Play", "Navigation unit".
    let label: String
    /// What it holds now, or "" for nothing: "Sentence", "3 bookmarks".
    let value: String
    /// The words drawn on the control when they are not its label, as Export
    /// draws "Export" for the control VoiceOver calls "Export this book"; nil
    /// when the label is what is drawn. Voice Control says the drawn words.
    let visibleTitle: String?
    /// What activating or adjusting it does, or "" for no hint.
    let hint: String
    /// How VoiceOver treats it.
    let traits: PhoneControlTraits
    /// Its actions on the Actions rotor, in order; none for most controls,
    /// so VoiceOver doesn't say "Actions available" after them.
    let actions: [PhoneControlAction]

    /// A description, with no value, hint, or actions unless given.
    init(
        label: String,
        value: String = "",
        hint: String = "",
        traits: PhoneControlTraits,
        actions: [PhoneControlAction] = [],
        visibleTitle: String? = nil
    ) {
        self.label = label
        self.visibleTitle = visibleTitle
        self.value = value
        self.hint = hint
        self.traits = traits
        self.actions = actions
    }
}
