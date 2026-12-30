import SwiftUI
import TextMouthBase
import UIKit

/// One of the reader's controls: a small UIKit button in the SwiftUI layout
/// (the spec, under "Why the reader's controls are UIKit views"; the
/// engineering review's F15).
///
/// In UIKit a control's words can be computed at the moment VoiceOver asks,
/// and adjusting changes state synchronously, so VoiceOver reads the new value
/// and not the old. A SwiftUI value updates only with a redraw, later than
/// VoiceOver's read. So every accessibility getter here asks `describe` when
/// VoiceOver asks, and nothing is pushed as the book plays.
///
/// Nothing here has run on iOS. Unverified, and on the hand-check list: what
/// VoiceOver says after an adjustment with an empty value while the book
/// plays, and that VoiceOver follows the column's order.
struct PhoneControl: UIViewRepresentable {
    /// What VoiceOver reads of the control now, asked at each read.
    let describe: @MainActor () -> PhoneControlDescription?
    /// What activating the control does. Nil leaves activation to UIKit,
    /// which does nothing for a control with no action.
    var activate: (@MainActor () -> Void)?
    /// What adjusting up does, for an adjustable control.
    var increment: (@MainActor () -> Void)?
    /// What adjusting down does.
    var decrement: (@MainActor () -> Void)?
    /// What each of its custom actions does.
    var perform: (@MainActor (PhoneControlAction) -> Void)?
    /// The kind `PhoneFocusRegistry` knows it by, for focus on arrival and on
    /// a sheet's return; nil for none.
    var focusKind: PhoneControlKind?
    /// Whether the visible title shows the value too, as Navigation unit and
    /// Speed do for a sighted helper: VoiceOver reads the words from
    /// `describe` either way.
    var showsValue = false
    /// The control's own rotors, made when VoiceOver asks, for the element
    /// they're set on; nil for none.
    var rotors: (@MainActor (_ element: UIView) -> [UIAccessibilityCustomRotor])?
    /// The items of the menu the control opens, made each time it opens, so
    /// their words are the moment's; nil for a control with no menu (FR51).
    var menuItems: (@MainActor () -> [UIMenuElement])?
    /// Whether the visible title is redrawn each second, for a value that
    /// counts down (the running sleep timer's time left, FR52). For sight
    /// alone: VoiceOver asks for the value when it reads.
    var refreshesEverySecond = false
    /// Whether VoiceOver passes over the control while it runs (FR49); it
    /// stays on screen and in the tree without VoiceOver.
    var hiddenFromVoiceOver = false
    /// Told the control's view each time it is made or updated, for a screen
    /// that is not the reader's and so sends focus to its controls itself,
    /// as the audio editor does (FR53); nil for none.
    var viewChanged: (@MainActor (UIView) -> Void)?

    /// The text size in force where the control is drawn (B41). Reading it
    /// makes SwiftUI update the control whenever the size changes on a
    /// screen already showing, from Larger Text or from Apple's audit, which
    /// steps through the sizes; `update(_:)` then has the button follow the
    /// new size at once (`PhoneControlButton.followTextSize`), so
    /// `sizeThatFits` measures the new title and the control grows. Before, a
    /// screen that read no text size of its own left its controls at their
    /// old height while UIKit grew their titles: the audio editor's Step
    /// showed "Step:" cut off in the audit's recording, in train 1130-2113.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The screen's keys, which the control's custom actions are named with
    /// while a hardware keyboard is connected (FR22). Reading them makes
    /// SwiftUI update the control whenever they change.
    @Environment(\.shortcutKeys) private var shortcutKeys

    func makeUIView(context: Context) -> PhoneControlButton {
        let button = PhoneControlButton()
        update(button)
        return button
    }

    func updateUIView(_ button: PhoneControlButton, context: Context) {
        update(button)
    }

    /// Gives `button` this control's closures and the text size in force,
    /// registers it for focus, and refreshes its visible title.
    private func update(_ button: PhoneControlButton) {
        button.followTextSize(UIContentSizeCategory(dynamicTypeSize))
        button.describe = describe
        button.activate = activate
        button.increment = increment
        button.decrement = decrement
        button.perform = perform
        button.shortcutKeys = shortcutKeys
        button.showsValue = showsValue
        button.rotors = rotors
        button.setMenuItems(menuItems)
        button.refreshesEverySecond = refreshesEverySecond
        button.hiddenFromVoiceOver = hiddenFromVoiceOver
        if let focusKind {
            PhoneFocusRegistry.shared.register(button, as: focusKind)
        }
        viewChanged?(button)
        button.refreshTitle()
    }

    /// The button's height for the width offered: its title wrapped to that
    /// width, so large text grows the control rather than cutting it off.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PhoneControlButton, context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.intrinsicContentSize.width
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(fitted.height, PhoneControlButton.minimumHeight))
    }
}

/// The UIKit button under a `PhoneControl`. Its accessibility getters each ask
/// `describe` when VoiceOver asks, so the words are always the moment's.
final class PhoneControlButton: UIButton {
    /// The height below which a control is too small to find by touch:
    /// Apple's 44 points.
    static let minimumHeight: CGFloat = 44

    /// What VoiceOver reads of the control now.
    var describe: @MainActor () -> PhoneControlDescription? = { nil }
    /// What activating it does.
    var activate: (@MainActor () -> Void)?
    /// What adjusting up does.
    var increment: (@MainActor () -> Void)?
    /// What adjusting down does.
    var decrement: (@MainActor () -> Void)?
    /// What each custom action does.
    var perform: (@MainActor (PhoneControlAction) -> Void)?
    /// The keys the custom actions are named with (FR22).
    var shortcutKeys = ShortcutKeys()
    /// Whether the visible title shows the value too.
    var showsValue = false
    /// The control's own rotors, made when VoiceOver asks.
    var rotors: (@MainActor (_ element: UIView) -> [UIAccessibilityCustomRotor])?
    /// The items of the control's menu, made as it opens; nil for no menu.
    private var menuItems: (@MainActor () -> [UIMenuElement])?
    /// Whether the visible title is redrawn each second while on screen.
    var refreshesEverySecond = false {
        didSet {
            if refreshesEverySecond != oldValue { updateSecondTimer() }
        }
    }
    /// The one-second timer that redraws the title, while one is wanted.
    private var secondTimer: Timer?
    /// Whether VoiceOver passes over the button while it runs (FR49).
    var hiddenFromVoiceOver = false {
        didSet {
            if hiddenFromVoiceOver != oldValue { followVoiceOver() }
        }
    }
    /// The observer of VoiceOver starting and stopping, while hidden from it.
    private var voiceOverObserver: NSObjectProtocol?
    /// The text size the title is drawn for (B41), from whichever said it
    /// last: UIKit's traits as the size changes, or SwiftUI's environment at
    /// each update of `PhoneControl`. `.unspecified`, as the button is made,
    /// draws the person's own setting.
    private var titleTextSize: UIContentSizeCategory = .unspecified

    /// A plain, large button whose title wraps and follows the text size.
    init() {
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.gray()
        configuration.titleLineBreakMode = .byWordWrapping
        configuration.titleAlignment = .center
        configuration.titleTextAttributesTransformer = Self.headlineTitle(at: titleTextSize)
        self.configuration = configuration
        titleLabel?.adjustsFontForContentSizeCategory = true
        titleLabel?.numberOfLines = 0
        isAccessibilityElement = true
        // A touch without VoiceOver activates it, as for a sighted helper or
        // Voice Control.
        addTarget(self, action: #selector(pressed), for: .primaryActionTriggered)
        // A new text size can reach UIKit's traits before SwiftUI's next
        // update (train 1130-2113's recording showed UIKit's titles grow
        // first): the title follows it from here too, whichever comes first.
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (button: PhoneControlButton, _: UITraitCollection) in
            button.followTextSize(button.traitCollection.preferredContentSizeCategory)
        }
    }

    /// Draws the title in the headline font of `size` and lays the button out
    /// again, when `size` is new (B41). A button whose bounds stay the same
    /// does not lay its title out again by itself: at the sizes where the
    /// title still fits on one line, the button keeps its 44 points, and the
    /// audit's recording of train 1130-2350 showed the title keep the old
    /// font's width, its larger words wrapped inside it and cut ("Step: 1",
    /// "0:00 of"). Its intrinsic size is marked stale as well, for whoever
    /// measures it next; SwiftUI measures it again at its own update, through
    /// `PhoneControl.sizeThatFits`.
    func followTextSize(_ size: UIContentSizeCategory) {
        guard size != titleTextSize else { return }
        titleTextSize = size
        configuration?.titleTextAttributesTransformer = Self.headlineTitle(at: size)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// Not made from a storyboard: the reader builds its controls in code.
    required init?(coder: NSCoder) {
        return nil
    }

    /// The title's look: the headline font at `size`, or at the person's own
    /// setting for `.unspecified`, read each time the title is drawn.
    private static func headlineTitle(at size: UIContentSizeCategory) -> UIConfigurationTextAttributesTransformer {
        UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = size == .unspecified
                ? UIFont.preferredFont(forTextStyle: .headline)
                : UIFont.preferredFont(forTextStyle: .headline, compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
            return attributes
        }
    }

    /// A button with its own activation opens the menu only on hold.
    /// The items are asked for each time it opens (an uncached deferred
    /// element), or takes the menu away for nil. The menu is made once; only
    /// the items' maker is replaced on later calls.
    func setMenuItems(_ items: (@MainActor () -> [UIMenuElement])?) {
        menuItems = items
        guard items != nil else {
            menu = nil
            showsMenuAsPrimaryAction = false
            return
        }
        showsMenuAsPrimaryAction = activate == nil
        guard menu == nil else { return }
        let deferred = UIDeferredMenuElement.uncached { [weak self] completion in
            MainActor.assumeIsolated {
                completion(self?.menuItems?() ?? [])
            }
        }
        menu = UIMenu(children: [deferred])
    }

    /// Hides the button and its title from VoiceOver while VoiceOver runs and
    /// the button asks to be passed over, and shows it again otherwise, as
    /// VoiceOver starts and stops. Without VoiceOver the button stays in the
    /// accessibility tree, for Voice Control, Switch Control, and the
    /// interface tests.
    private func followVoiceOver() {
        accessibilityElementsHidden = hiddenFromVoiceOver && UIAccessibility.isVoiceOverRunning
        if hiddenFromVoiceOver, voiceOverObserver == nil {
            voiceOverObserver = NotificationCenter.default.addObserver(
                forName: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.followVoiceOver() }
            }
        } else if !hiddenFromVoiceOver, let observer = voiceOverObserver {
            NotificationCenter.default.removeObserver(observer)
            voiceOverObserver = nil
        }
    }

    /// Starts the one-second redraw while it is wanted and the button is on
    /// screen, and stops it otherwise.
    private func updateSecondTimer() {
        let wanted = refreshesEverySecond && window != nil
        if wanted, secondTimer == nil {
            secondTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshTitle() }
            }
        } else if !wanted {
            secondTimer?.invalidate()
            secondTimer = nil
        }
    }

    /// The redraw follows the button on and off the screen.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateSecondTimer()
    }

    /// A touch's press, without VoiceOver: the control's action.
    @objc private func pressed() {
        activate?()
        refreshTitle()
    }

    /// The last words drawn for a skip. A change while focused speaks the
    /// replacement once without sending focus anywhere or repeating on ticks.
    private var lastSkip: PhoneControlDescription?

    /// Return only the changed part, primary first when both changed.
    /// Second-skip changes name "Second skip" so they never sound like the primary step.
    func changedSkipWords(_ current: PhoneControlDescription, focused: Bool) -> [String] {
        defer { lastSkip = current }
        guard focused, let previous = lastSkip else { return [] }
        var words: [String] = []
        if previous.label != current.label { words.append(current.label) }
        if previous.actions != current.actions {
            words += current.actions.map { action in
                if case .secondSkip = action {
                    return SentenceWording.commaJoined([PhoneSettingsWording.secondSkip, action.name])
                }
                return action.name
            }
        }
        return words
    }

    /// Sets the visible title from the moment's words: the label, and the
    /// value too where `showsValue` says. It's for sight alone: VoiceOver
    /// reads the getters below, so setting it pushes nothing to VoiceOver.
    func refreshTitle() {
        guard let description = describe() else { return }
        if case .secondSkip = description.actions.first, !description.traits.contains(.adjustable),
           description != lastSkip {
            let words = changedSkipWords(description, focused: accessibilityElementIsFocused())
            if !words.isEmpty { PhoneAnnouncer.say(inOrder: words) }
        }
        let name = description.visibleTitle ?? description.label
        let title = showsValue && !description.value.isEmpty
            ? SentenceWording.labelled(name, description.value)
            : name
        if configuration?.title != title {
            configuration?.title = title
        }
    }

    // MARK: - What VoiceOver Reads, When It Asks

    override var accessibilityLabel: String? {
        get { describe()?.label }
        set {}
    }

    override var accessibilityValue: String? {
        get { describe()?.value.nonBlank }
        set {}
    }

    override var accessibilityHint: String? {
        get { describe()?.hint.nonBlank }
        set {}
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get { Self.traits(for: describe()?.traits ?? .button) }
        set {}
    }

    /// The control's actions on the Actions rotor, made when asked, each
    /// named with the key that does the same; none for most controls, so
    /// VoiceOver doesn't say "Actions available".
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            guard let actions = describe()?.actions, !actions.isEmpty else { return nil }
            return actions.map { action in
                UIAccessibilityCustomAction(name: shortcutKeys.title(action.name, naming: action.shortcut)) { [weak self] _ in
                    self?.perform?(action)
                    return true
                }
            }
        }
        set {}
    }

    /// The control's rotors, set on the element itself, so that with the
    /// rotor left on Headings a flick elsewhere still means what it did
    /// (the engineering review's F20).
    override var accessibilityCustomRotors: [UIAccessibilityCustomRotor]? {
        get { rotors?(self) }
        set {}
    }

    // MARK: - What VoiceOver Does

    /// Activating: the control's action, done now, so the words VoiceOver
    /// reads next are the new ones. Apple's documentation: return true when
    /// the element handled the activation.
    override func accessibilityActivate() -> Bool {
        // A menu button opens its menu as UIKit's own button does.
        if showsMenuAsPrimaryAction { return super.accessibilityActivate() }
        guard let activate else { return false }
        activate()
        refreshTitle()
        return true
    }

    /// Adjusting up: done at once, so VoiceOver reads the new value.
    override func accessibilityIncrement() {
        increment?()
        refreshTitle()
    }

    /// Adjusting down.
    override func accessibilityDecrement() {
        decrement?()
        refreshTitle()
    }

    /// UIKit's traits for the phone's plain ones.
    static func traits(for traits: PhoneControlTraits) -> UIAccessibilityTraits {
        var mapped: UIAccessibilityTraits = []
        if traits.contains(.button) { mapped.insert(.button) }
        if traits.contains(.adjustable) { mapped.insert(.adjustable) }
        if traits.contains(.startsMediaSession) { mapped.insert(.startsMediaSession) }
        if traits.contains(.staticText) { mapped.insert(.staticText) }
        return mapped
    }
}
