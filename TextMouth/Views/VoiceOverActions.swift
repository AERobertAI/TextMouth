import SwiftUI

// MARK: - VoiceOver's Custom Actions, in Order

/// One custom action a view offers VoiceOver: the name its Actions menu
/// (VO-Command-Space) lists it by, and what choosing it does.
struct VoiceOverAction {
    /// What VoiceOver calls the action, such as "Go To".
    let name: String
    /// What choosing the action does.
    let perform: () -> Void

    /// The action named `name`, doing `perform`.
    init(_ name: String, perform: @escaping () -> Void) {
        self.name = name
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
    func voiceOverActions(_ actions: [VoiceOverAction]) -> some View {
        accessibilityActions {
            ForEach(Array(VoiceOverAction.definitionOrder(of: actions).enumerated()), id: \.offset) { _, action in
                Button(action.name, action: action.perform)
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
