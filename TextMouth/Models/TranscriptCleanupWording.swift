import Foundation
import TextMouthBase
import TextMouthParsers

/// The words of the experimental transcript cleanup (FR05): its command,
/// the Clean Up sheet, and what VoiceOver hears as a cleanup is applied or
/// undone, each built once for the screen and VoiceOver alike.
///
/// Every text is localized (FR34): each is a computed property or a function
/// that reads the String Catalog when it is asked, with a comment for its
/// translators. The rules' own patterns and replacements are the user's
/// content and are shown as they are.
enum TranscriptCleanupWording {
    // MARK: The Command

    /// The command that opens the Clean Up sheet for a transcribed
    /// audiobook, beside Transcribe Audio… in the library's context menu,
    /// its VoiceOver actions, and the reader's Book menu.
    static var commandTitle: String {
        // Translators: Menu item and VoiceOver action: clean up transcript. Ellipsis: opens sheet.
        InterfaceText.line("transcriptCleanup.commandTitle", "Clean Up Transcript (Experimental)…")
    }

    // MARK: The Sheet

    /// The sheet's heading: "Clean Up the Transcript of Moby-Dick".
    static func sheetTitle(bookTitle: String) -> String {
        // Translators: Heading of Clean Up Transcript sheet. %@: audiobook title.
        InterfaceText.line("transcriptCleanup.sheetTitle", "Clean Up the Transcript of \(bookTitle)")
    }

    /// What the sheet says while it reads the transcript and the rules.
    static var checking: String {
        // Translators: Status in Clean Up Transcript sheet while loading.
        InterfaceText.line("transcriptCleanup.checking", "Reading the transcript and the rules…")
    }

    /// The line saying what the cleanup is, and that it can be undone.
    static var experimentalLine: String {
        // Translators: Top note in Clean Up Transcript sheet. Undo Cleanup is a button.
        InterfaceText.line("transcriptCleanup.experimentalLine", "Experimental. These rules correct words the recognizer writes differently from books read aloud. Check the changes before you apply them; Undo Cleanup puts the transcript back.")
    }

    /// The line naming the rules in use: "Rules: TextMouth's own, version 1
    /// of October 4, 2026, 6 rules."
    static func rulesLine(_ rules: TranscriptCleanupRuleSet, source: TranscriptCleanupRuleSource) -> String {
        // The version is a number that names the rules, so it is written
        // without digit grouping; the count of rules is a count.
        let version = String(rules.version)
        let count = rules.rules.count
        switch source {
        case .user:
            // Translators: Clean Up Transcript user rules line. %1$@: version (no digit grouping). %2$@: date, such as "October 4, 2026". %3$lld: rule count.
            return InterfaceText.line("transcriptCleanup.rulesLine.user", "Rules: your copy, version \(version) of \(rules.dayName), \(number: count) rules.")
        case .builtIn:
            // Translators: Clean Up Transcript built-in rules line. %1$@: version (no digit grouping). %2$@: date, such as "October 4, 2026". %3$lld: rule count.
            return InterfaceText.line("transcriptCleanup.rulesLine.builtIn", "Rules: TextMouth's own, version \(version) of \(rules.dayName), \(number: count) rules.")
        }
    }

    /// The line saying the user's copy of the rules waits in the cloud.
    static var userCopyInCloud: String {
        // Translators: Clean Up Transcript sheet line when user's rules file is only in cloud.
        InterfaceText.line("transcriptCleanup.userCopyInCloud", "Your copy of the rules is only in the cloud, so TextMouth asked for it and uses its own meanwhile.")
    }

    /// The line saying the user's copy of the rules can't be used, why, and,
    /// when one line of the file is at fault, which (FR116).
    static func userCopyUnusable(_ copy: TranscriptCleanupRuleSet.Unusable) -> String {
        guard let line = copy.line else {
            // Translators: Clean Up Transcript sheet line when rules file is damaged. %@: short English technical reason.
            return InterfaceText.line("transcriptCleanup.userCopyUnusable", "Your rules file can't be used: \(copy.reason). TextMouth keeps it and a copy, and uses its own rules until you correct it.")
        }
        // Translators: Clean Up Transcript damaged-rule line. First %@: line number (no grouping). Second %@: English reason, such as "it is not valid JSON".
        return InterfaceText.line("transcriptCleanup.userCopyUnusable.atLine", "Your rules file can't be used because of line \(String(line)): \(copy.reason). TextMouth keeps it and a copy, and uses its own rules until you correct it.")
    }

    /// The line saying the rules in use hold no rule, and how to add some:
    /// TextMouth's own list is empty, as its measurements found no
    /// correction right in every book
    /// (TRANSCRIPT-CLEANUP-RESEARCH-2026-10-04.md).
    static func noRules(source: TranscriptCleanupRuleSource) -> String {
        switch source {
        case .builtIn:
            // Translators: Clean Up Transcript sheet line when built-in rules are empty. Edit Rules… is a button.
            return InterfaceText.line("transcriptCleanup.noRules.builtIn", "TextMouth has no rules of its own: none was right in every book tested. Edit Rules… opens your copy, where you can add rules, such as a name the recognizer always spells another way.")
        case .user:
            // Translators: Clean Up Transcript sheet line when user's rules are empty. Edit Rules… is a button.
            return InterfaceText.line("transcriptCleanup.noRules.user", "Your copy of the rules is empty. Edit Rules… opens it to add some.")
        }
    }

    /// The line saying TextMouth's own rules are newer than the user's copy.
    static func newerBuiltInRules(version: Int) -> String {
        // Translators: Clean Up Transcript sheet line. %@: version number (no digit grouping).
        InterfaceText.line("transcriptCleanup.newerBuiltInRules", "TextMouth's own rules are newer, version \(String(version)). To use them, delete your copy or copy their rules into it.")
    }

    /// `count` corrections: "1 correction", "23 corrections".
    private static func corrections(_ count: Int) -> String {
        // Translators: Correction count in Clean Up Transcript. %lld: count.
        InterfaceText.line("transcriptCleanup.corrections", "\(number: count) corrections")
    }

    /// The summary of what would change: "23 corrections in 19 sentences."
    static func summary(corrections: Int, sentences: Int) -> String {
        // Translators: Changed sentence count in Clean Up Transcript. %lld: count.
        let changed = InterfaceText.line("transcriptCleanup.summary.sentences", "\(number: sentences) sentences")
        // Translators: Summary in Clean Up Transcript. %1$@: corrections, such as "23 corrections". %2$@: sentences, such as "19 sentences".
        return InterfaceText.line("transcriptCleanup.summary.value", "\(Self.corrections(corrections)) in \(changed).")
    }

    /// The summary when the rules change nothing.
    static var nothingToChange: String {
        // Translators: Summary line and Apply error in Clean Up Transcript when rules change nothing.
        InterfaceText.line("common.noRuleChangesThisTranscript", "No rule changes this transcript.")
    }

    /// One rule's line: "“alright” becomes “all right”: 4 corrections."
    /// A rule matching inside words says so.
    static func ruleLine(_ rule: TranscriptCleanupRule, corrections: Int) -> String {
        let count = Self.corrections(corrections)
        if rule.wholeWord {
            // Translators: Rule heading in Clean Up Transcript. %1$@: find text. %2$@: replacement. %3$@: count, such as "4 corrections".
            return InterfaceText.line("transcriptCleanup.ruleLine.becomes", "“\(rule.pattern)” becomes “\(rule.replacement)”: \(count).")
        }
        // Translators: Rule heading in Clean Up Transcript (also inside words). %1$@: find text. %2$@: replacement. %3$@: count, such as "4 corrections".
        return InterfaceText.line("transcriptCleanup.ruleLine.inside", "“\(rule.pattern)” becomes “\(rule.replacement)”, inside words too: \(count).")
    }

    /// An example's line, before and after: "Before: …he felt alright
    /// then. After: …he felt all right then."
    static func exampleLine(_ example: TranscriptCleanup.Example) -> String {
        // Translators: Example change in Clean Up Transcript sheet. %1$@: text before. %2$@: text after.
        InterfaceText.line("transcriptCleanup.exampleLine", "Before: \(example.before) After: \(example.after)")
    }

    /// The line saying the transcript was cleaned up already: "Cleaned up on
    /// October 4, 2026, with rules version 1: 23 corrections. Undo Cleanup
    /// puts back the transcript from before."
    static func alreadyCleanedUp(_ note: TranscriptCleanupNote, canUndo: Bool) -> String {
        var sentences = [
            // Translators: Clean Up Transcript sheet line. %1$@: date, such as "October 4, 2026". %2$@: version (no digit grouping). %3$@: count, such as "23 corrections".
            InterfaceText.line("transcriptCleanup.alreadyCleanedUp.version", "Cleaned up on \(TranscriptionWording.day(note.cleanedAt)), with rules version \(String(note.rulesVersion)): \(corrections(note.corrections)).")
        ]
        if canUndo {
            // Translators: Last sentence in Clean Up Transcript sheet. Undo Cleanup is a button.
            sentences.append(InterfaceText.line("transcriptCleanup.alreadyCleanedUp.before", "Undo Cleanup puts back the transcript from before."))
        }
        return SentenceWording.joined(sentences)
    }

    /// The line warning that undoing the cleanup undoes the user's later
    /// edits too.
    static func editedSinceCleanup(on date: Date) -> String {
        // Translators: Warning in Clean Up Transcript sheet. %@: date, such as "October 5, 2026". Undo Cleanup is a button.
        InterfaceText.line("transcriptCleanup.editedSinceCleanup", "You edited the transcript on \(TranscriptionWording.day(date)), after the cleanup. Undo Cleanup undoes those edits too.")
    }

    /// The sheet's buttons.
    static var undoTitle: String {
        // Translators: Button in Clean Up Transcript sheet: restores earlier transcript.
        InterfaceText.line("transcriptCleanup.undoTitle", "Undo Cleanup")
    }
    static var editRulesTitle: String {
        // Translators: Button in Clean Up Transcript sheet: opens rules file in editor.
        InterfaceText.line("transcriptCleanup.editRulesTitle", "Edit Rules…")
    }

    /// What each button does.
    static var applyHint: String {
        // Translators: Hint of Apply in Clean Up Transcript sheet. Undo Cleanup is a button.
        InterfaceText.line("transcriptCleanup.applyHint", "Makes these corrections. The transcript from before is kept, so Undo Cleanup can put it back.")
    }
    static var undoHint: String {
        // Translators: Hint of Undo Cleanup in Clean Up Transcript sheet.
        InterfaceText.line("transcriptCleanup.undoHint", "Puts back the transcript as it was before the last cleanup.")
    }
    static var editRulesHint: String {
        // Translators: Hint of Edit Rules in Clean Up Transcript. Keep transcript-cleanup.json unchanged.
        InterfaceText.line("transcriptCleanup.editRulesHint", "Opens your copy of the rules, transcript-cleanup.json, in your text editor, made from TextMouth's own rules the first time. Changes apply when you return to TextMouth.")
    }
    static var cancelHint: String {
        // Translators: Hint of Cancel in Clean Up Transcript sheet.
        InterfaceText.line("transcriptCleanup.cancelHint", "Closes this without changing the transcript.")
    }

    /// The heading of the list of changes, which VoiceOver reads as a group.
    static var changesLabel: String {
        // Translators: Heading and VoiceOver label of change list in Clean Up Transcript sheet.
        InterfaceText.line("transcriptCleanup.changesLabel", "Changes by rule")
    }

    /// What the sheet says while it saves the cleanup.
    static var applyingLine: String {
        // Translators: Status in Clean Up Transcript sheet while saving.
        InterfaceText.line("transcriptCleanup.applyingLine", "Cleaning up the transcript…")
    }
    /// What the sheet says while it puts back the transcript from before.
    static var undoingLine: String {
        // Translators: Status in Clean Up Transcript sheet while undoing.
        InterfaceText.line("transcriptCleanup.undoingLine", "Putting back the transcript from before…")
    }

    /// What VoiceOver hears as the sheet appears, after its focus lands:
    /// its lines in one go, the heading first.
    static func sheetAnnouncement(lines: [String]) -> String {
        SentenceWording.joined(lines)
    }

    // MARK: Refusals

    /// Why the sheet does nothing for a book whose transcript is being made.
    static func busyTranscribing(bookTitle: String) -> String {
        // Translators: Alert when Clean Up Transcript is chosen during transcription. %@: audiobook title.
        InterfaceText.line("transcriptCleanup.busyTranscribing", "\(bookTitle) is being transcribed. Clean up its transcript once that finishes.")
    }

    /// Why the sheet does nothing for a book without a transcript.
    static func noTranscript(bookTitle: String) -> String {
        // Translators: Alert when audiobook has no transcript. %@: audiobook title.
        InterfaceText.line("transcriptCleanup.noTranscript", "\(bookTitle) has no transcript to clean up. Transcribe its audio first.")
    }

    /// Why the sheet does nothing for a transcript it can't read.
    static func unreadableTranscript(bookTitle: String) -> String {
        // Translators: Alert when transcript is unreadable. %@: audiobook title.
        InterfaceText.line("transcriptCleanup.unreadableTranscript", "The transcript of \(bookTitle) can't be read. If the book is only in the cloud, download it and try again.")
    }

    // MARK: What VoiceOver Hears

    /// A cleanup was applied: "Cleaned up the transcript of Moby-Dick: 23
    /// corrections."
    static func applied(bookTitle: String, corrections: Int) -> String {
        // Translators: Announced after cleanup. %1$@: audiobook title. %2$@: count, such as "23 corrections".
        InterfaceText.line("transcriptCleanup.applied", "Cleaned up the transcript of \(bookTitle): \(Self.corrections(corrections)).")
    }

    /// A cleanup was undone.
    static func undone(bookTitle: String) -> String {
        // Translators: Announced after undoing cleanup. %@: audiobook title.
        InterfaceText.line("transcriptCleanup.undone", "Undid the cleanup of the transcript of \(bookTitle).")
    }

    /// Why a cleanup failed.
    static func applyFailed(bookTitle: String, reason: String) -> String {
        // Translators: Alert and announcement on cleanup failure. %1$@: audiobook title. %2$@: reason sentence.
        InterfaceText.line("transcriptCleanup.applyFailed", "Couldn't clean up the transcript of \(bookTitle): \(reason)")
    }

    /// Why an undo failed.
    static func undoFailed(bookTitle: String, reason: String) -> String {
        // Translators: Alert and announcement on undo failure. %1$@: audiobook title. %2$@: reason sentence.
        InterfaceText.line("transcriptCleanup.undoFailed", "Couldn't undo the cleanup of the transcript of \(bookTitle): \(reason)")
    }

    /// Why the rules could not be opened.
    static func editRulesFailed(reason: String) -> String {
        // Translators: Alert when rules file can't open in editor. %@: reason sentence.
        InterfaceText.line("transcriptCleanup.editRulesFailed", "Couldn't open the rules: \(reason)")
    }
}
