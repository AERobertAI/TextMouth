import Foundation
import TextMouthBase
import TextMouthParsers

/// What the reader says about its times (P08): Go to Time's and Go to
/// Percent's fields, what they refuse, and what a jump announces. Every
/// sentence is shown and spoken alike, and pinned by tests.
enum ReaderTimeWording {
    /// How a book's times are counted, which the words about them name.
    enum Count: Equatable, Sendable {
        /// An audiobook's: its recording's own time, whatever its speed.
        case recording
        /// A text book's: its words at this many words a minute.
        case words(perMinute: Double)
    }

    // MARK: - Go to Time

    /// Go to Time's field for an audiobook.
    static var recordingTimeFieldLabel: String {
        // Translators: Label of the Go to Time field for an audiobook (recording time).
        InterfaceText.line("readerTime.recordingTimeFieldLabel", "Time in the recording")
    }

    /// Go to Time's field: "Time in the recording" for an audiobook, and for
    /// a text book its own speed, "Time at 500 words a minute".
    static func timeFieldLabel(_ count: Count) -> String {
        switch count {
        case .recording:
            return recordingTimeFieldLabel
        case .words(let perMinute):
            // Translators: Label of Go to Time field for a text book. %@: reading speed ("500 words a minute").
            return InterfaceText.line("readerTime.timeFieldLabel.words", "Time at \(wordsAMinute(perMinute))")
        }
    }

    /// What Go to Time's field takes, as its hint says: a time written as
    /// people write one, as the audio editor's Go to Time asks for it.
    static var timeFieldHint: String { TimeEntry.howToType }

    /// Go to Time's refusal of a time after the end. An audiobook's names
    /// the recording: "Time exceeds the recording's length. The recording
    /// lasts 9 hours, 41 minutes, 7 seconds." A text book's is as it was.
    static func pastTheEnd(_ length: TimeInterval, _ count: Count) -> String {
        switch count {
        case .recording:
            return SentenceWording.joined([
                // Translators: First sentence when Go to Time is past an audiobook's end.
                InterfaceText.line("readerTime.pastTheEnd.recording.exceeds", "Time exceeds the recording's length."),
                // Translators: Follows past-end refusal. %@: spoken recording length ("9 hours, 41 minutes, 7 seconds").
                InterfaceText.line("readerTime.pastTheEnd.recording.lasts", "The recording lasts \(TimeFormatting.spoken(length))."),
            ])
        case .words:
            return SentenceWording.joined([
                // Translators: First sentence when Go to Time is past a text book's end.
                InterfaceText.line("readerTime.pastTheEnd.words.exceeds", "Time exceeds book length."),
                // Translators: Follows past-end refusal. %@: spoken maximum time ("1 hour").
                InterfaceText.line("readerTime.pastTheEnd.words.maximum", "Maximum is \(TimeFormatting.spoken(length))."),
            ])
        }
    }

    /// What Go to Time announces once it has jumped. An audiobook's names
    /// the recording: "Jumped to 2 hours, 13 minutes, 5 seconds in the
    /// recording." A text book's is as it was.
    static func jumped(to time: TimeInterval, _ count: Count) -> String {
        switch count {
        case .recording:
            // Translators: Announced after Go to Time in audiobook. %@: spoken time ("2 hours, 13 minutes, 5 seconds").
            return InterfaceText.line("readerTime.jumped.recording", "Jumped to \(TimeFormatting.spoken(time)) in the recording.")
        case .words:
            // Translators: Announced after Go to Time in text book. %@: spoken time ("2 hours, 13 minutes, 5 seconds").
            return InterfaceText.line("readerTime.jumped.words", "Jumped to \(TimeFormatting.spoken(time)).")
        }
    }

    // MARK: - Copy Reading Position's Place

    /// The place Copy Reading Position adds (P08, the user's answer 20), as
    /// Go to Time's field reads a time back: for an audiobook, its time in
    /// the recording, "at 2:13:05 of 9:41:07 in the recording"; for a text
    /// book, its time at its speed, "at 2:10:24 of 4:20:49 at 500 words a
    /// minute".
    static func copiedPlace(_ time: TimeInterval, of length: TimeInterval, _ count: Count) -> String {
        let at = TimeFormatting.format(time)
        let of = TimeFormatting.format(length)
        switch count {
        case .recording:
            // Translators: Part of Copy Reading Position (audiobook). %1$@: reached clock time. %2$@: total length (2:13:05).
            return InterfaceText.line("readerTime.copiedPlace.recording", "at \(at) of \(of) in the recording")
        case .words(let perMinute):
            // Translators: Part of Copy Reading Position (text book). %1$@: reached time. %2$@: total length. %3$@: speed ("500 words a minute").
            return InterfaceText.line("readerTime.copiedPlace.words", "at \(at) of \(of) at \(wordsAMinute(perMinute))")
        }
    }

    // MARK: - Go to Percent

    /// Go to Percent's field, named as the status row's percent is spoken
    /// ("22.9% through the book").
    static var percentFieldLabel: String {
        // Translators: Label of the Go to Percent text field.
        InterfaceText.line("readerTime.percentFieldLabel", "Percent through the book")
    }

    /// What Go to Percent's field takes, as its hint says. Its example is
    /// written as the field writes a percent ("47.5" in the United States,
    /// "47,5" in France, "47.5" in Mexico), so the hint never shows a decimal
    /// mark the field refuses.
    static var percentFieldHint: String {
        let example = 47.5.interfaceFormatted(fractionDigits: 1)
        // Translators: Hint of Go to Percent field. %1$lld: 0. %2$lld: 100. %3$@: localized example percent (47.5).
        return InterfaceText.line("readerTime.percentFieldHint", "Type a percent from \(number: 0) to \(number: 100), such as \(example).")
    }

    /// What Go to Percent announces once it has jumped: "Jumped to 47.5
    /// percent."
    static func jumped(toPercent percent: Double) -> String {
        // Say the percent as the field writes it, including its decimal mark.
        let shown = percent.interfaceFormatted(fractionDigits: 1)
        // Translators: Announced after Go to Percent. %@: percent with 1 decimal (47.5).
        return InterfaceText.line("readerTime.jumped", "Jumped to \(shown) percent.")
    }

    // MARK: - Percents Through the Book

    /// How far through its book a place is, as the screen and the braille
    /// display show it, in the region's form: "47.0%" with one decimal place
    /// (the status row, Headings, and Copy Reading Position), "42%" with none
    /// (a library row).
    static func shownPercent(_ percent: Double, fractionDigits: Int) -> String {
        rounded(percent, fractionDigits: fractionDigits).interfacePercent(fractionDigits: fractionDigits)
    }

    /// The same percent as VoiceOver says it, its sign in words: "47.0
    /// percent" beside "47.0%", and "42 percent" beside "42%".
    static func spokenPercent(_ percent: Double, fractionDigits: Int) -> String {
        let number = rounded(percent, fractionDigits: fractionDigits).interfaceFormatted(fractionDigits: fractionDigits)
        // Translators: Spoken book progress in Library or heading place in Headings sheet. %@: formatted number (like 42, 47.0).
        return InterfaceText.line("librarySubview.spokenPercent", "\(number) percent")
    }

    /// A place's nearest whole percent as Where Am I? says it: "30 percent".
    /// A half rounds to the even percent, as the format "%.0f" rounds one.
    static func wholePercent(_ percent: Double) -> String {
        // A number no whole one holds says 0, so no announcement can trap.
        let whole = Int(exactly: percent.rounded(.toNearestOrEven)) ?? 0
        // Translators: Progress/volume percentage in Where Am I?, audio export, move bar, sound effects. %lld: 0 to 100.
        return InterfaceText.line("common.countPercent", "\(number: whole) percent")
    }

    /// The percent in the text Copy Reading Position copies, to a tenth:
    /// "30.0% through".
    static func copiedPercent(_ percent: Double) -> String {
        // Translators: Part of Copy Reading Position text. %@: formatted percent (22.9%).
        InterfaceText.line("readerTime.copiedPercent", "\(shownPercent(percent, fractionDigits: 1)) through")
    }

    /// `percent` rounded to `fractionDigits` decimal places by its exact
    /// value, as `String(format:)` rounds, which wrote these percents before
    /// they followed the region. The system's formats round the decimal a
    /// number prints as, so the two part at a half: 12.35 is held as a hair
    /// less, 12.3 here and 12.4 there. Rounded here first, the percent shown
    /// and the one said agree, and both read as they always have.
    private static func rounded(_ percent: Double, fractionDigits: Int) -> Double {
        Double(String(format: "%.*f", fractionDigits, percent)) ?? percent
    }

    // MARK: - The Speed Beside Amounts of Time

    /// The speed a book's amounts of time are heard at, which the setting
    /// "Include the speed with time left and total time" names beside them
    /// (P08, `SettingsViewModel.includeSpeedWithTimes`).
    enum ListeningSpeed: Equatable, Sendable {
        /// An audiobook's: its recording played at this multiple of its own
        /// speed.
        case audio(Double)
        /// A text book's: its words at this many words a minute.
        case words(perMinute: Double)
    }

    /// The speed as an amount of time shown on screen names it: "2.0x" for
    /// an audiobook not at 1x, "500 words a minute" for a text book; nil for
    /// an audiobook at 1x, which its times are already, or while the speed
    /// is not named (nil).
    private static func shownSpeedName(_ speed: ListeningSpeed?) -> String? {
        switch speed {
        case .audio(let multiple)?:
            return isNormal(multiple) ? nil : AudioSpeed.visibleLabel(for: multiple)
        case .words(let perMinute)?:
            return wordsAMinute(perMinute)
        case nil:
            return nil
        }
    }

    /// The speed as an amount of time spoken names it: "2.0 times speed" for
    /// an audiobook not at 1x, "500 words a minute" for a text book; nil
    /// otherwise, as for `shownSpeedName(_:)`.
    private static func spokenSpeedName(_ speed: ListeningSpeed?) -> String? {
        switch speed {
        case .audio(let multiple)?:
            return isNormal(multiple) ? nil : AudioSpeed.spokenLabel(for: multiple)
        case .words(let perMinute)?:
            return wordsAMinute(perMinute)
        case nil:
            return nil
        }
    }

    /// An amount of time with the speed it counts at, "3:44:01 left at
    /// 2.0x"; the amount alone when there is no speed to name.
    private static func amount(_ amount: String, at speedName: String?) -> String {
        guard let speedName else { return amount }
        // Translators: Format "%@ at %@": date and time, or duration and speed. %1$@: date or duration. %2$@: time of day or speed.
        return InterfaceText.line("common.valueAtValue", "\(amount) at \(speedName)")
    }

    /// An amount of time as the screen shows it, with the speed named when
    /// the setting asks (the Headings sheet's durations): "3:44:01 at 2.0x",
    /// and "3:44:01" for an audiobook at 1x or when no speed is named.
    static func shown(_ time: String, speed: ListeningSpeed?) -> String {
        amount(time, at: shownSpeedName(speed))
    }

    /// An amount of time as VoiceOver speaks it, with the speed named when
    /// the setting asks: "3 hours at 2.0 times speed".
    static func spoken(_ time: String, speed: ListeningSpeed?) -> String {
        amount(time, at: spokenSpeedName(speed))
    }

    /// The summaries' time left in the book, spoken: "3 hours remaining", or
    /// with the speed named, "3 hours remaining at 2.0 times speed".
    static func remainingSpoken(_ spokenTime: String, speed: ListeningSpeed?) -> String {
        // Translators: Time left in Speak Info, Library time bar, Sleep Timer, Where Am I?, or copied position. %@: clock or spoken time.
        amount(InterfaceText.line("common.valueRemaining", "\(spokenTime) remaining"),
               at: spokenSpeedName(speed))
    }

    /// The reader's time left as its status row shows it: "3:44:01 left",
    /// or with the speed named, "3:44:01 left at 2.0x".
    static func timeLeftShown(_ formatted: String, _ speed: ListeningSpeed?) -> String {
        // Translators: Remaining reading time in library row or reader status bar. %@: clock time, such as 3:44:01.
        amount(InterfaceText.line("common.valueLeft", "\(formatted) left"),
               at: shownSpeedName(speed))
    }

    /// The reader's time left as its status row speaks it: "3 hours, 44
    /// minutes, 1 second remaining at current speed", or with the speed
    /// named, "3 hours, 44 minutes, 1 second remaining at 2.0 times speed".
    static func timeLeftSpoken(_ seconds: TimeInterval, _ speed: ListeningSpeed?) -> String {
        let spokenTime = TimeFormatting.spoken(seconds)
        guard spokenSpeedName(speed) != nil else {
            // Translators: Spoken time remaining in reader status row. %@: spoken duration ("3 hours, 44 minutes, 1 second").
            return InterfaceText.line("readerTime.timeLeftSpoken", "\(spokenTime) remaining at current speed")
        }
        return remainingSpoken(spokenTime, speed: speed)
    }

    /// The book's total time as the reader's status row shows it: "Total:
    /// 4:50:33", or with the speed named, "Total: 4:50:33 at 2.0x".
    static func totalShown(_ formatted: String, _ speed: ListeningSpeed?) -> String {
        // Translators: Shown total book time in reader status row. %@: clock time (4:50:33).
        amount(InterfaceText.line("readerTime.totalShown", "Total: \(formatted)"),
               at: shownSpeedName(speed))
    }

    /// The book's total time as the reader's status row speaks it: "Total
    /// time: 4 hours, 50 minutes, 33 seconds", or with the speed named,
    /// "Total time: 4 hours, 50 minutes, 33 seconds at 2.0 times speed".
    static func totalSpoken(_ seconds: TimeInterval, _ speed: ListeningSpeed?) -> String {
        // Translators: Spoken total book time in reader status row. %@: spoken duration ("4 hours, 50 minutes, 33 seconds").
        amount(InterfaceText.line("readerTime.totalSpoken", "Total time: \(TimeFormatting.spoken(seconds))"),
               at: spokenSpeedName(speed))
    }

    /// The setting's checkbox in Playback settings.
    static var settingTitle: String {
        // Translators: Checkbox in Playback settings naming speed beside remaining and total time.
        InterfaceText.line("readerTime.settingTitle", "Include the speed with time left and total time")
    }

    /// The setting's group in Playback settings.
    static var settingSection: String {
        // Translators: Heading of Playback settings group for speed with times.
        InterfaceText.line("readerTime.settingSection", "Times")
    }

    /// What the setting does, as its checkbox's hint says and its caption
    /// shows.
    static var settingHint: String {
        // Translators: Hint and caption in Playback settings. %1$@: 2.0x. %2$lld: 1 (normal speed). %3$lld: 500. Match Where Am I?, Copy Reading Position, Headings.
        InterfaceText.line("readerTime.settingHint", "Adds the speed they count at, such as \(AudioSpeed.visibleLabel(for: 2)) for an audiobook not at \(number: 1)x, or \(number: 500) words a minute for a text book, in the reader, Where Am I?, Copy Reading Position, and the Headings sheet's durations.")
    }

    // MARK: - Speeds

    /// A text book's speed as its times name it, in whole words, as the
    /// reader shows its speed: "500 words a minute".
    static func wordsAMinute(_ wordsPerMinute: Double) -> String {
        let words = wholeWords(wordsPerMinute)
        // Translators: Text-book reading speed. %lld: words per minute (such as 500).
        return InterfaceText.line("readerTime.wordsAMinute", "\(number: words) words a minute")
    }

    /// Whether `multiple` plays at the recording's own speed, as the player
    /// would snap it.
    private static func isNormal(_ multiple: Double) -> Bool {
        AudioSpeed.normalized(multiple) == AudioSpeed.normal
    }

    /// `wordsPerMinute`'s whole words, its fraction dropped; 0 for a speed
    /// that is no number or too large for one, so no label can trap.
    private static func wholeWords(_ wordsPerMinute: Double) -> Int {
        Int(exactly: wordsPerMinute.rounded(.towardZero)) ?? 0
    }
}
