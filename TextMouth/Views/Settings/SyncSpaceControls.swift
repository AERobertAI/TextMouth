import SwiftUI

/// Keep a shorter wait out of the feed engine, sync and the saved settings
/// while a person steps or types through it (B132). Off is the longest
/// wait, including the feed's Never, where zero means delete at once.
@MainActor
final class DownloadDaysDraft: ObservableObject {
    @Published private var pending: (original: Int, choice: Int)?

    /// Show each step straight away. A change that protects downloads
    /// takes effect immediately, cancelling any earlier, shorter choice.
    func editing(_ saved: Binding<Int>, off: Int = SettingsPolicy.feedDeleteDownloadsDaysAfterPlayed.offValue) -> Binding<Int> {
        Binding(
            get: {
                let original = saved.wrappedValue
                guard let pending = self.pending, pending.original == original else { return original }
                return pending.choice
            },
            set: { days in
                let original = saved.wrappedValue
                if days != off && (original == off || days < original) {
                    self.pending = (original, days)
                } else {
                    self.pending = nil
                    if days != original { saved.wrappedValue = days }
                }
            }
        )
    }

    /// Never replace a change from another window, config.json or sync.
    func finish(in saved: Binding<Int>) {
        guard let pending else { return }
        self.pending = nil
        if pending.original == saved.wrappedValue { saved.wrappedValue = pending.choice }
    }

    /// A change elsewhere, including a return to the global setting,
    /// leaves no stale draft to apply if the saved value changes back.
    func reconcile(with saved: Int?) {
        if let pending, pending.original != saved { self.pending = nil }
    }
}

extension View {
    /// Finish when the person leaves, even if the Mac keeps the closed
    /// window alive or iOS ends the app while it is in the background.
    func savingDownloadDays(_ draft: DownloadDaysDraft, in saved: Binding<Int>, followsGlobal: Bool = false) -> some View {
        self.onDisappear { draft.finish(in: saved) }
            .onChange(of: followsGlobal ? nil : saved.wrappedValue) { _, value in draft.reconcile(with: value) }
            #if os(macOS)
            .background(WindowAccessor(onWindowFound: { _ in }, onWindowWillClose: { draft.finish(in: saved) }))
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                draft.finish(in: saved)
            }
            #else
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                draft.finish(in: saved)
            }
            #endif
    }
}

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
    /// A shorter interval must not reach a sync in the middle of a step.
    @StateObject private var draft = DownloadDaysDraft()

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
            let days = draft.editing(daysBinding, off: 0)
            let spoken = Self.value(of: SyncDeviceSettings.clampedDays(days.wrappedValue))
            Stepper(value: Binding(get: { days.wrappedValue }, set: { choice in
                days.wrappedValue = choice
                settings.sayRemoveAfterDays(SyncDeviceSettings.clampedDays(choice))
            }), in: 0...longestWait) {
                HStack {
                    Text(SyncWording.removeAfterLabel)
                    Spacer()
                    Text(spoken)
                }
            }
            // One adjustable element, as the app's other steppers are (`PhoneSteppedAdjustment`): VoiceOver reads its
            // label, value, and hint once, and each step it adjusts says the new value once, by reading the value
            // itself; the model says nothing more for such a step.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SyncWording.removeAfterLabel)
            .accessibilityValue(spoken)
            .accessibilityHint(SyncWording.removeAfterHint)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: days.wrappedValue = Self.step(days.wrappedValue, by: 1) ?? 0
                case .decrement: days.wrappedValue = Self.step(days.wrappedValue, by: -1) ?? 0
                @unknown default: break
                }
            }
            .savingDownloadDays(draft, in: daysBinding)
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

    /// Saving is silent. The step itself already spoke the value.
    var daysBinding: Binding<Int> {
        Binding(get: { settings.settings.removeAfterDays ?? 0 }, set: { settings.setRemoveAfterDays($0, announcing: false) })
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
