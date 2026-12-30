import SwiftUI
#if os(macOS)
import AppKit
#endif

// MARK: - A Slider Whose Hint VoiceOver Speaks as a Hint

/// A slider labelled `label`, setting `value` within `range` by `step`, whose
/// value VoiceOver speaks as `spokenValue`, then "slider", then `hint` as its
/// hint.
///
/// On the Mac it is AppKit's slider. SwiftUI's own slider on macOS 27 hands
/// VoiceOver any hint it is given, by `accessibilityHint` or by `help`, as its
/// role description, lowercased, and gives it no hint at all, so VoiceOver said
/// the hint where it says "slider" and never said "slider" (the checker's
/// probe in train 1202-0051: a checkbox, a stepper, and a pop-up kept their
/// hints). AppKit's slider, the one SwiftUI itself drew up to macOS 26, keeps
/// its role and speaks the hint as a hint on every macOS. On the iPhone it is
/// SwiftUI's slider, whose hint VoiceOver speaks as a hint.
struct HintedSlider: View {
    /// The value the slider sets.
    @Binding var value: Double
    /// The least and greatest values it takes.
    let range: ClosedRange<Double>
    /// How far one step moves it.
    let step: Double
    /// What VoiceOver calls it.
    let label: String
    /// Its value as VoiceOver speaks it, such as "1.25 times speed".
    let spokenValue: String
    /// What VoiceOver says it does, after its name, value, and role.
    let hint: String
    /// Names the Mac's slider for whatever looks for it, as VoiceOver's landing
    /// does (`voiceOverFocusID`); empty for no name.
    var identifier = ""

    var body: some View {
        #if os(macOS)
        AppKitSteppedSlider(
            value: $value, range: range, step: step, label: label, spokenValue: spokenValue, hint: hint, identifier: identifier
        )
        #else
        Slider(value: $value, in: range, step: step) {
            Text(label)
        }
        .accessibilityLabel(label)
        .accessibilityValue(spokenValue)
        .accessibilityHint(hint)
        #endif
    }
}

#if os(macOS)
/// `HintedSlider` on the Mac: an AppKit slider given the label, the spoken
/// value, and the hint through AppKit, which keeps the role "slider" and
/// speaks the hint as a hint, and which moves by exactly one step for
/// VoiceOver's increment and decrement and for the arrow keys, as SwiftUI's
/// stepped slider did.
private struct AppKitSteppedSlider: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: String
    let spokenValue: String
    let hint: String
    let identifier: String

    func makeCoordinator() -> Coordinator {
        Coordinator(value: $value)
    }

    func makeNSView(context: Context) -> SteppedSlider {
        let slider = SteppedSlider(
            value: value,
            minValue: range.lowerBound,
            maxValue: range.upperBound,
            target: context.coordinator,
            action: #selector(Coordinator.sliderMoved(_:))
        )
        configure(slider, context: context)
        return slider
    }

    func updateNSView(_ slider: SteppedSlider, context: Context) {
        context.coordinator.value = $value
        configure(slider, context: context)
    }

    /// Gives `slider` this view's range, step, value, words, and whether it is
    /// available; the value only when it differs, so a drag is not jerked
    /// back while it lands on its step.
    private func configure(_ slider: SteppedSlider, context: Context) {
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.step = step
        slider.isEnabled = context.environment.isEnabled
        slider.userInterfaceLayoutDirection = context.environment.layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
        if slider.doubleValue != value {
            slider.doubleValue = value
        }
        slider.setAccessibilityLabel(label)
        slider.setAccessibilityValueDescription(spokenValue)
        slider.setAccessibilityHelp(hint)
        if !identifier.isEmpty { slider.setAccessibilityIdentifier(identifier) }
    }

    /// Hands the slider's moves, put on a step, to the binding.
    @MainActor
    final class Coordinator: NSObject {
        /// The value the slider sets.
        var value: Binding<Double>

        /// A coordinator setting `value`.
        init(value: Binding<Double>) {
            self.value = value
        }

        /// The slider moved, by a drag, a key, or VoiceOver: its value, put
        /// on the nearest step, becomes the binding's.
        @objc func sliderMoved(_ slider: SteppedSlider) {
            let stepped = slider.stepped(slider.doubleValue)
            if value.wrappedValue != stepped {
                value.wrappedValue = stepped
            }
        }
    }
}

/// An AppKit slider that moves by exactly `step`: one step for VoiceOver's
/// increment and decrement and for each arrow key, a value VoiceOver sets
/// put on its nearest step, and a drag landing on steps through its action.
final class SteppedSlider: NSSlider {
    /// How far one step moves the slider.
    var step: Double = 1

    /// The step nearest `raw`, within the slider's ends, rounded to nine
    /// places so that 0.5 and seven steps of 0.1 make 1.2, not 1.2000000000000002.
    func stepped(_ raw: Double) -> Double {
        let bounded = min(max(raw, minValue), maxValue)
        guard step > 0 else { return bounded }
        let onStep = minValue + ((bounded - minValue) / step).rounded() * step
        let clamped = min(max(onStep, minValue), maxValue)
        return SettingsPolicy.toNinePlaces(clamped)
    }

    /// VoiceOver's increment: one step up.
    override func accessibilityPerformIncrement() -> Bool {
        move(bySteps: 1)
    }

    /// VoiceOver's decrement: one step down.
    override func accessibilityPerformDecrement() -> Bool {
        move(bySteps: -1)
    }

    /// A value VoiceOver or another assistive app sets, put on its nearest
    /// step and handed on as a move.
    override func setAccessibilityValue(_ accessibilityValue: Any?) {
        guard let number = accessibilityValue as? NSNumber else {
            return super.setAccessibilityValue(accessibilityValue)
        }
        doubleValue = stepped(number.doubleValue)
        sendAction(action, to: target)
    }

    /// The arrow keys move one step: up raises the value and down lowers it;
    /// right raises and left lowers in left-to-right layouts, and the reverse
    /// in right-to-left layouts so each arrow moves toward the slider's visual
    /// end, as AppKit's own slider does. Every other key goes on to AppKit.
    override func keyDown(with event: NSEvent) {
        let horizontalStep: Double = userInterfaceLayoutDirection == .rightToLeft ? -1 : 1
        switch event.keyCode {
        case 126:
            move(bySteps: 1)
        case 125:
            move(bySteps: -1)
        case 124:
            move(bySteps: horizontalStep)
        case 123:
            move(bySteps: -horizontalStep)
        default:
            super.keyDown(with: event)
        }
    }

    /// Moves `steps` steps, stopping at the ends, and hands the move on;
    /// true, as the slider took the request, even at an end.
    @discardableResult
    private func move(bySteps steps: Double) -> Bool {
        let moved = stepped(doubleValue + steps * step)
        if moved != doubleValue {
            doubleValue = moved
            sendAction(action, to: target)
        }
        return true
    }
}
#endif
