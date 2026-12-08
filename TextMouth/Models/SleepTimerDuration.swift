import Foundation
import TextMouthBase

/// What a sleep timer waits for before it pauses playback: a number of
/// minutes of listening, or a place the book reaches: the end of the
/// heading playing, or the end of the book.
///
/// The places are one concept, headings, for every kind of document, as
/// the user decided on October 6, 2026 ("I really want those two things to
/// be under one concept called Headings to not just apply to normal books
/// but to any document"). Every parser makes headings: an EPUB's h1 to h6
/// and the labels its navigation document gives chapters without one, a
/// Markdown or HTML file's headings, the headings a plain-text file's
/// structure gives it, a DAISY book's NCC, and in an audiobook one heading
/// at the start of each chapter, track, or marker segment
/// (`AudioBookParser`). So "the end of the heading" is the same place in a
/// novel, a Markdown file, and an audiobook: where the next heading of any
/// level begins, as Next Heading finds it, or where the book ends.
enum SleepTimerDuration: Hashable {
    case minutes(Int)
    /// The end of the heading current where the timer was set: where the
    /// next heading begins, of any level, or the end of the book after the
    /// last heading (finding #787). The reader that set it finds that place,
    /// and stops playback when its cursor gets there: within a chapter,
    /// where the next heading begins; at a chapter's end, when the next
    /// chapter opens with the next heading, as every audiobook chapter does;
    /// and at the book's end, which ends the last heading. It took the place
    /// of End of chapter (October 6, 2026), which a saved preference may
    /// still name (`SleepTimerService`). Where the two differed, the
    /// heading's meaning holds: a chapter with more than one heading stops
    /// at the next heading rather than at the chapter's end, and a next
    /// chapter that has text before its first heading, or no heading at all,
    /// goes on under the heading playing, so playback goes on into it
    /// (`ReaderViewModel.chapterEnding(beforeChapter:)`).
    case endOfHeading
    /// The end of the book: the end of its last chapter, before the book
    /// starts again or the next book starts, whatever its end-of-book
    /// behavior.
    case endOfBook

    /// The timer's name, as its preset button, the custom minutes' value,
    /// and the reader's status show it: its minutes counted (TODO A10; it
    /// said "1 minutes"), or the place it stops at. Localized (FR35): the
    /// minutes are one string with its plural forms in the String Catalog.
    var displayName: String {
        switch self {
        case .minutes(let m):
            // Translators: A sleep timer's length, as its preset button and the custom minutes' value say it, such as "10 minutes". %lld is the number of minutes.
            return InterfaceText.line("common.countMinutes", "\(number: m) minutes")
        case .endOfHeading:
            // Translators: Name of the sleep timer that stops where the heading playing ends: its button in the sleep timer sheet, and the timer's state in the reader.
            return InterfaceText.line("sleepTimerDuration.displayName.endOfHeading", "End of heading")
        case .endOfBook:
            // Translators: Name of the sleep timer that stops where the book ends: its button in the sleep timer sheet, and the timer's state in the reader.
            return InterfaceText.line("sleepTimerDuration.displayName.endOfBook", "End of book")
        }
    }

    /// The timer as the debug log names it: "10 min", "end-of-heading",
    /// "end-of-book". Never localized, since the log stays English for bug
    /// reports whatever the interface's language; `displayName` is the
    /// interface's (FR35).
    var logName: String {
        switch self {
        case .minutes(let m): return "\(m) min" // l10n: no (the debug log's name for the timer)
        case .endOfHeading: return "end-of-heading" // l10n: no (the debug log's name for the timer)
        case .endOfBook: return "end-of-book" // l10n: no (the debug log's name for the timer)
        }
    }

    /// What a timer set for a place in the book does, as VoiceOver reads it
    /// after "Sleep timer:" ("stops at the end of this heading"); nil for a
    /// timer counting minutes, which is read as the time it has left.
    var spokenStop: String? {
        switch self {
        case .minutes:
            return nil
        case .endOfHeading:
            // Translators: The state of a sleep timer set to End of heading, as VoiceOver reads it after "Sleep timer:". Lowercase, since it follows a colon.
            return InterfaceText.line("sleepTimerDuration.spokenStop.endOfHeading", "stops at the end of this heading")
        case .endOfBook:
            // Translators: The state of a sleep timer set to End of book, as VoiceOver reads it after "Sleep timer:". Lowercase, since it follows a colon.
            return InterfaceText.line("sleepTimerDuration.spokenStop.endOfBook", "stops at the end of the book")
        }
    }

    /// Whether a timer set for this stops playback where a chapter ends,
    /// before anything after that chapter plays (TODO P01). End of heading
    /// stops there when the heading it waits for ends there too, as when the
    /// next chapter begins with the next heading, which every audiobook
    /// chapter does, and where the book ends, which ends the last heading
    /// (finding #787); End of book only at the end of the book's last
    /// chapter; a timer counting minutes stops at no chapter's end.
    ///
    /// - Parameters:
    ///   - endingTheHeading: Whether the heading an End of heading timer
    ///     waits for ends where the chapter does.
    ///   - endingTheBook: Whether the chapter ending is the book's last, with
    ///     nothing after it to play, so that its end is the book's.
    func stopsPlaybackAtChapterEnd(endingTheHeading: Bool, endingTheBook: Bool) -> Bool {
        switch self {
        case .endOfHeading:
            return endingTheHeading || endingTheBook
        case .endOfBook:
            return endingTheBook
        case .minutes:
            return false
        }
    }

    /// What the sleep timer sheet offers: its minute presets, then the
    /// timers of its Stop At section, End of heading before End of book.
    static let presets: [SleepTimerDuration] = [
        .minutes(10), .minutes(15), .minutes(30),
        .minutes(45), .minutes(60),
        .endOfHeading, .endOfBook
    ]
}
