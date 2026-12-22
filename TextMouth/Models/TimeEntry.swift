import Foundation
import TextMouthBase

/// Reads a time typed or pasted into one text field, as people write it:
/// the audio editor's Go to Time and its length of silence to insert (FR04),
/// and the reader's Go to Time (P08, `JumpInputValidator.time`). One plain
/// text field takes the whole time, so VoiceOver reads it as the edit text
/// it is, and a time copied from anywhere goes in with one paste.
enum TimeEntry: Equatable {
    /// The time typed, in seconds.
    case seconds(TimeInterval)
    /// What is wrong with what was typed, as a sentence.
    case problem(String)

    /// What a field holding nothing, or something that isn't a time, says.
    /// Its examples are written as the audio editor writes a time and as the
    /// region writes a decimal, so each is one the field takes.
    static var howToType: String {
        let minutes = AudioEditorWording.clock(724.3)
        let hours = AudioEditorWording.clock(3_723)
        let seconds = 75.5.interfaceFormatted(fractionDigits: 1)
        // Translators: Shown or spoken when a time field holds nothing, or something that is not a time (Go to Time, Insert Silence, the reader's Go to Time). %1$@, %2$@ and %3$@ are example times, already written for the person's region: minutes and seconds such as 12:04.3, hours, minutes and seconds such as 1:02:03, and seconds such as 75.5.
        return InterfaceText.line("timeEntry.howToType", "Type a time, such as \(minutes), \(hours), or \(seconds).")
    }

    /// What a time whose seconds, after minutes or hours, reach 60 says.
    static var secondsTooLarge: String {
        // Translators: Problem said of a typed time whose seconds, after minutes or hours, reach 60.
        InterfaceText.line("timeEntry.secondsTooLarge", "Seconds must be less than 60.")
    }

    /// What a time whose minutes, after hours, reach 60 says.
    static var minutesTooLarge: String {
        // Translators: Problem said of a typed time whose minutes, after hours, reach 60.
        InterfaceText.line("timeEntry.minutesTooLarge", "Minutes must be less than 60.")
    }

    /// The time `text` names: seconds alone ("75.5", "3723"), minutes and
    /// seconds ("12:04.3", "62:03"), or hours, minutes, and seconds
    /// ("1:02:03"), spaces ignored, with plain colons or the full-width ones a
    /// Chinese or Japanese keyboard types. Only the seconds may have a fraction;
    /// minutes and seconds after a larger part are under 60, while the first
    /// part may be as large as it likes ("62:03" is 62 minutes, 3 seconds).
    static func reading(_ text: String) -> TimeEntry {
        // Normalize the whole clock so hours and minutes can use the same digits as the seconds.
        let compact = InterfaceLanguage.decimalInput(text.filter { !$0.isWhitespace })
        let parts = compact.split(omittingEmptySubsequences: false) { ":：".contains($0) }.map(String.init)
        guard !compact.isEmpty, (1...3).contains(parts.count), let last = parts.last,
              let seconds = Double(last), seconds.isFinite, seconds >= 0,
              last.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else {
            return .problem(howToType)
        }
        // Every part before the seconds is a whole number.
        var larger: [Int] = []
        for part in parts.dropLast() {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part) else {
                return .problem(howToType)
            }
            larger.append(value)
        }
        if !larger.isEmpty, seconds >= 60 {
            return .problem(secondsTooLarge)
        }
        if larger.count == 2, larger[1] >= 60 {
            return .problem(minutesTooLarge)
        }
        // Hours and minutes are converted before they are multiplied, so a
        // huge number of hours can't overflow; the caller checks the time
        // against the length of whatever it names a place in.
        let total = larger.reduce(0.0) { $0 * 60 + Double($1) } * 60 + seconds
        guard total.isFinite else { return .problem(howToType) }
        return .seconds(total)
    }
}
