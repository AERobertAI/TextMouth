import SwiftUI

/// The controls of a device's own choices (FR45, FU27), which the Sync section of Settings shows on the
/// Mac and on the iPhone alike: "Books on this device", with its two choices; under "Books you open or
/// keep", the days a book may stay unopened before its download is removed; and "Automatic syncing uses",
/// Wi-Fi only or any connection.
///
/// Each control speaks a label, a value, and a hint, and says the new state after every change (the model
/// announces it); a change never moves focus, and the days control appears below the choice, never above it,
/// so nothing VoiceOver is on moves. Shown only while sync is on (R1: nothing is added before a folder is chosen).
struct SyncSpaceControls: View {
    /// The device's settings.
    @ObservedObject var settings: SyncSpaceSettings

    /// The longest wait, which the stepper's last step is.
    private let longestWait = SyncDeviceSettings.longestWait

    /// Both storage policies, including the one that hides the days row.
    static var booksOnDeviceChoices: [LabeledChoice<BooksOnThisDevice>] {
        [
            LabeledChoice(id: .allBooks, label: SyncWording.booksOnDeviceAll),
            LabeledChoice(id: .openedOrKept, label: SyncWording.booksOnDeviceOpenedOrKept),
        ]
    }

    /// The device's download policy, Wi-Fi first as on the Mac.
    static var connectionChoices: [LabeledChoice<Bool>] {
        [LabeledChoice(id: false, label: SyncWording.connectionWiFiOnly), LabeledChoice(id: true, label: SyncWording.connectionAny)]
    }

    var body: some View {
        ChoicePicker(SyncWording.booksOnDeviceLabel, selection: booksBinding, choices: Self.booksOnDeviceChoices)
            .accessibilityLabel(SyncWording.booksOnDeviceLabel)
            .accessibilityHint(SyncWording.booksOnDeviceHint)

        // The days apply only to "Books you open or keep", so under "All books" there is nothing to set.
        if settings.settings.books == .openedOrKept {
            // 0 is Off, 1 to 30 are days, so the stepper's own arrows, and VoiceOver's adjusting, walk the whole range.
            Stepper(value: daysBinding, in: 0...longestWait) {
                HStack {
                    Text(SyncWording.removeAfterLabel)
                    Spacer()
                    Text(Self.value(of: settings.settings.removeAfterDays))
                }
            }
            // One adjustable element, as the app's other steppers are (`PhoneSteppedAdjustment`): VoiceOver reads its
            // label, value, and hint once, and each step it adjusts says the new value once, by reading the value
            // itself; the model says nothing more for such a step.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SyncWording.removeAfterLabel)
            .accessibilityValue(Self.value(of: settings.settings.removeAfterDays))
            .accessibilityHint(SyncWording.removeAfterHint)
            .accessibilityAdjustableAction { direction in
                let days = settings.settings.removeAfterDays ?? 0
                switch direction {
                case .increment: settings.setRemoveAfterDays(Self.step(days, by: 1), announcing: false)
                case .decrement: settings.setRemoveAfterDays(Self.step(days, by: -1), announcing: false)
                @unknown default: break
                }
            }
        }

        // The connection automatic syncing downloads on (FU27): a pop-up, last, so nothing above it moves.
        ChoicePicker(SyncWording.connectionLabel, selection: connectionBinding, choices: Self.connectionChoices)
            .accessibilityLabel(SyncWording.connectionLabel)
            .accessibilityHint(SyncWording.connectionHint)
    }

    /// Whether automatic syncing uses any connection, as a binding that says the new choice when a person changes it.
    private var connectionBinding: Binding<Bool> {
        Binding(get: { settings.settings.usesAnyConnection }, set: { settings.setUsesAnyConnection($0) })
    }

    /// The choice as a binding, which says the new state when a person changes it.
    private var booksBinding: Binding<BooksOnThisDevice> {
        Binding(get: { settings.settings.books }, set: { settings.setBooks($0) })
    }

    /// The days as a binding, 0 for Off.
    private var daysBinding: Binding<Int> {
        Binding(get: { settings.settings.removeAfterDays ?? 0 }, set: { settings.setRemoveAfterDays($0 == 0 ? nil : $0) })
    }

    /// One step from `days` (0 is Off), held within Off and the longest wait; nil for Off.
    static func step(_ days: Int, by change: Int) -> Int? {
        let next = min(max(days + change, 0), SyncDeviceSettings.longestWait)
        return next == 0 ? nil : next
    }

    /// The days as they are shown and spoken: "Off" or "7 days".
    static func value(of days: Int?) -> String {
        SyncWording.removeAfterValue(days)
    }
}
