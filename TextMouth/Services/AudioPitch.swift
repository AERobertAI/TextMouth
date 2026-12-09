import Foundation
import TextMouthBase

// MARK: - Audio Pitch Rules

/// The single source of truth for an audiobook's pitch (FR81): the range,
/// the step, snapping, and the words shown and spoken for a pitch.
///
/// A pitch is a multiple of the recording's own pitch (1.0 = as recorded),
/// over the voice's range, half to twice (the user's answer to question 27,
/// December 6, 2026). Every pitch handed to the player, restored from a
/// book, saved, shown, or spoken passes through `normalized(_:)`, on the
/// speed's grid of 0.05: the Audio pitch slider sits under the Audio speed
/// slider and steps as it does.
enum AudioPitch {
    /// The pitches an audiobook can have: the voice's, half to twice.
    static let range = SettingsPolicy.pitchMultiplier.range

    /// The recording's own pitch, at which no unit runs, and the fallback
    /// for unusable values.
    static let normal: Double = 1.0

    /// One step of the Audio pitch slider, and the snapping grid: the
    /// speed's fine step.
    static let step = AudioSpeed.fineStep

    /// Clamps `pitch` to `range` and snaps it to the nearest `step`, as
    /// `AudioSpeed.normalized(_:)` does a speed; a value that is not a
    /// number becomes `normal`.
    static func normalized(_ pitch: Double) -> Double {
        AudioSpeed.snapped(pitch, within: range, fallback: normal)
    }

    /// Whether `pitch` shifts the audio at all: any pitch but the normal
    /// one, once normalized.
    static func isShifted(_ pitch: Double) -> Bool {
        normalized(pitch) != normal
    }

    // MARK: Labels

    /// Visible pitch text, such as "1.0x" or "1.25x", normalized first, so
    /// it names the pitch that plays.
    static func visibleLabel(for pitch: Double) -> String {
        "\(AudioSpeed.formattedNumber(normalized(pitch)))x"
    }

    /// What VoiceOver and braille say for `visibleLabel(for:)`, such as
    /// "1.25 times pitch", as the speed slider above says "1.25 times speed".
    static func spokenLabel(for pitch: Double) -> String {
        let number = AudioSpeed.formattedNumber(normalized(pitch))
        // Translators: What VoiceOver and braille say for the pitch of an audiobook, such as "1.25 times pitch": the recording's own pitch multiplied by that number. %@ is the number, such as 1.25.
        return InterfaceText.line("audioPitch.spokenLabel", "\(number) times pitch")
    }

    /// Accessibility hint of the Audio pitch slider, which moves in steps of
    /// `step`: "Changes the pitch in steps of 0.05 times".
    static func stepHint(_ step: Double) -> String {
        let number = AudioSpeed.formattedNumber(step)
        // Translators: Accessibility hint of the audiobook pitch slider, which moves in steps. %@ is the size of one step, such as 0.05.
        return InterfaceText.line("audioPitch.stepHint", "Changes the pitch in steps of \(number) times")
    }
}
