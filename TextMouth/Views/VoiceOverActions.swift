import SwiftUI

// MARK: - VoiceOver's Custom Actions, in Order

/// One custom action a view offers VoiceOver: the name its Actions menu
/// (VO-Command-Space) lists it by, and what choosing it does.
struct VoiceOverAction {
    /// What VoiceOver calls the action, such as "Go To", before any key.
    let name: String
    /// The shortcut action that is the same command, whose keys in force
    /// VoiceOver hears after the name (FR22); nil for a command no key can
    /// run.
    let shortcut: ShortcutAction?
    /// Its picture, a system symbol, on a button or in a menu that shows the
    /// same command; nil for none.
    let systemImage: String?
    /// Whether it removes something for good, which a menu shows in red.
    let isDestructive: Bool
    /// What choosing the action does.
    let perform: () -> Void

    /// The action named `name`, doing `perform`, as `shortcut`'s keys do.
    init(
        _ name: String, shortcut: ShortcutAction? = nil, systemImage: String? = nil, isDestructive: Bool = false,
        perform: @escaping () -> Void
    ) {
        self.name = name
        self.shortcut = shortcut
        self.systemImage = systemImage
        self.isDestructive = isDestructive
        self.perform = perform
    }
}

extension View {
    /// Offers VoiceOver `actions` as this view's custom actions, which its
    /// Actions menu lists in the order given, so the command a listener
    /// wants most is the first they meet.
    ///
    /// SwiftUI on macOS 27 hands VoiceOver a view's custom actions in the
    /// reverse of the order the view defines them: a marker row's Go To,
    /// Rename, and Delete reached VoiceOver as Delete, Rename, Go To (train
    /// 1201-1119). So there they are defined last first, and VoiceOver lists
    /// them as given (`VoiceOverActionsTests`). On earlier macOS, and on the
    /// iPhone, they are defined in the order given, as they always were.
    ///
    /// The actions are told apart by their places, never their names, so
    /// two kinds of command that share a name both stay.
    ///
    /// An action whose command has a key in force in the window
    /// (`VoiceOverAction.shortcut`) says it after its name: "Move Up, Shift
    /// + Command + Up Arrow" (FR22).
    func voiceOverActions(_ actions: [VoiceOverAction]) -> some View {
        modifier(OfferedVoiceOverActions(actions: actions))
    }
}

/// Offers VoiceOver a view's custom actions, each named with its window's
/// keys for it, read here so the names follow a changed key though the view
/// is not drawn again.
private struct OfferedVoiceOverActions: ViewModifier {
    /// The actions, in the order VoiceOver lists them.
    let actions: [VoiceOverAction]
    /// The window's keys in force.
    @Environment(\.shortcutKeys) private var keys

    func body(content: Content) -> some View {
        let _ = ViewBodyCounter.record("OfferedVoiceOverActions")
        content.accessibilityActions {
            ForEach(Array(VoiceOverAction.definitionOrder(of: actions).enumerated()), id: \.offset) { _, action in
                Button(keys.title(action.name, naming: action.shortcut), action: action.perform)
            }
        }
    }
}

extension VoiceOverAction {
    /// `actions` in the order to define them in, for VoiceOver to list them
    /// in the order given: reversed where SwiftUI hands them over last first
    /// (`swiftUIHandsActionsOverLastFirst`).
    static func definitionOrder(of actions: [VoiceOverAction]) -> [VoiceOverAction] {
        swiftUIHandsActionsOverLastFirst ? actions.reversed() : actions
    }

    /// Whether SwiftUI here hands VoiceOver a view's custom actions last
    /// first: on macOS 27 and later.
    static var swiftUIHandsActionsOverLastFirst: Bool {
        #if os(macOS)
        if #available(macOS 27, *) { return true }
        #endif
        return false
    }
}
