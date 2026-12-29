import Foundation
import TextMouthBase
import TextMouthParsers

/// The words of the phone's Settings screen that the Mac doesn't have, as the
/// iPhone interface spec gives them (under "Settings" and "One vocabulary"),
/// with the changes its outside reviews made on November 7. The Mac's own
/// words are in `PhoneSettingsVocabulary`.
enum PhoneSettingsWording {
    /// The screen's title.
    static var screenTitle: String {
        // Translators: iPhone Settings button/screen title; app menu Settings name in shortcut conflict.
        InterfaceText.line("common.settings", "Settings")
    }

    // MARK: Navigation

    /// The row choosing what a text book moves by until it has a unit of its
    /// own.
    static var textNavigationUnit: String {
        // Translators: iPhone Settings row label and title for default text-book navigation unit.
        InterfaceText.line("phoneSettings.textNavigationUnit", "Navigation unit for text books")
    }
    /// The row choosing what an audiobook moves by until it has a unit of its
    /// own.
    static var audioNavigationUnit: String {
        // Translators: iPhone Settings row label and title for default audiobook navigation unit.
        InterfaceText.line("phoneSettings.audioNavigationUnit", "Navigation unit for audiobooks")
    }
    /// What both rows do.
    static var navigationUnitHint: String {
        // Translators: Hint of text-book and audiobook navigation unit rows in iPhone Settings.
        InterfaceText.line("phoneSettings.navigationUnitHint", "What a book of this kind moves by until it has a unit of its own.")
    }

    /// The additional skips on the reader's buttons.
    static var secondSkip: String {
        // Translators: Heading for second skip-step pair in iPhone Settings.
        InterfaceText.line("phoneSettings.secondSkip", "Second skip")
    }

    /// Explain that the second pair is shared across the kind and how to reach it.
    static var secondSkipHelp: String {
        // Translators: Footer under Second skip in iPhone Settings.
        InterfaceText.line("phoneSettings.secondSkipHelp", "Applies to all books of this kind. Use the skip button’s VoiceOver actions or touch and hold the button.")
    }

    // MARK: Sleep Timer

    /// The switch that lets a shake start an ended sleep timer again (FR55).
    static var shakeToRestartTimer: String {
        // Translators: Switch in iPhone Settings, Sleep Timer.
        InterfaceText.line("phoneSettings.shakeToRestartTimer", "Shake to restart the timer")
    }
    /// What the switch does.
    static var shakeToRestartTimerHint: String {
        // Translators: Hint of Shake to restart the timer switch in iPhone Settings.
        InterfaceText.line("phoneSettings.shakeToRestartTimerHint", "For a minute after a sleep timer ends, shaking iPhone starts it again.")
    }

    // MARK: Reading

    /// The section holding how the book's text is read: the settings of
    /// following the speech, Book content's height, and the skip buttons.
    static var readingSection: String {
        // Translators: iPhone Settings section heading for reader text and reading options.
        InterfaceText.line("phoneSettings.readingSection", "Reading")
    }
    /// What the Braille code row does, spoken after its label and value: the iPhone only reads braille files, so unlike the
    /// Mac's pop-up it says nothing of writing.
    static var brailleCodeHint: String {
        // Translators: Hint of Braille code row in iPhone Settings.
        InterfaceText.line("phoneSettings.brailleCodeHint", "The braille code for reading braille files.")
    }
    /// The caption under the Braille code row (FR32): which books it applies to and what a book keeps.
    static var brailleCaption: String {
        // Translators: Caption under Braille code row in iPhone Settings.
        InterfaceText.line("phoneSettings.brailleCaption", "TextMouth reads braille files you add from now on with this code. A book keeps the code it was added with.")
    }
    /// The row choosing how tall the reader's Book content stands (FR54).
    static var bookContentHeight: String {
        // Translators: iPhone Settings row label and title for reader text height. Match "Book content" label.
        InterfaceText.line("phoneSettings.bookContentHeight", "Book content height")
    }

    /// The switch that hides Skip backward and Skip forward from VoiceOver
    /// (FR54).
    static var hideSkipButtons: String {
        // Translators: Switch in iPhone Settings, Reading. Keep VoiceOver (Apple's screen reader).
        InterfaceText.line("phoneSettings.hideSkipButtons", "Hide skip buttons from VoiceOver")
    }
    /// What the switch does.
    static var hideSkipButtonsHint: String {
        // Translators: Hint of Hide skip buttons switch. Adjusting Play means swiping up/down on Play.
        InterfaceText.line("phoneSettings.hideSkipButtonsHint", "Adjusting Play makes the same moves.")
    }

    // MARK: Feeds (FR53, phases F2 and F3)

    /// What the refresh interval does on an iPhone, where iOS picks the
    /// moment of a refresh in the background: the stepper's hint, in place
    /// of the Mac's.
    static var feedRefreshIntervalHint: String {
        // Translators: Hint of "Refresh feeds every" stepper in iPhone Settings, Feeds.
        InterfaceText.line("phoneSettings.feedRefreshIntervalHint", "iOS refreshes no sooner than this, when it allows.")
    }
    /// What the Feeds section says, as text VoiceOver and braille read, while
    /// Background App Refresh is off for TextMouth in the iPhone's own
    /// Settings: iOS then runs no refresh in the background at all.
    static var backgroundRefreshOff: String {
        // Translators: iPhone Settings, Feeds note. Use Apple's "Background App Refresh"; Settings is iPhone's app.
        InterfaceText.line("phoneSettings.backgroundRefreshOff", "Background App Refresh is off for TextMouth in the iPhone's Settings, so feeds refresh only while TextMouth is open.")
    }
    /// What the Feeds section says in its place while Low Power Mode is on,
    /// which turns Background App Refresh off for every app until it ends.
    static var lowPowerModeStopsBackgroundRefresh: String {
        // Translators: iPhone Settings, Feeds note. Use Apple's translation of "Low Power Mode".
        InterfaceText.line("phoneSettings.lowPowerModeStopsBackgroundRefresh", "Low Power Mode is on, so feeds refresh only while TextMouth is open.")
    }
    /// The switch that lets episodes download over cellular data.
    static var downloadOnCellular: String {
        // Translators: Switch in iPhone Settings, Feeds (cellular/mobile data).
        InterfaceText.line("phoneSettings.downloadOnCellular", "Download on cellular")
    }
    /// What the switch does.
    static var downloadOnCellularHint: String {
        // Translators: Hint of Download on cellular switch in iPhone Settings (mobile data or Wi-Fi).
        InterfaceText.line("phoneSettings.downloadOnCellularHint", "Lets an episode you ask for download over cellular data. While this is off, it waits for Wi-Fi, as the episodes TextMouth downloads by itself always do.")
    }

    // MARK: Transcription

    /// What the Transcription language row does, spoken after its label and value. Nothing downloads from the row itself.
    static var transcriptionLanguageHint: String {
        // Translators: Hint of iPhone Transcription language row. Match "needs download" status and Download button.
        InterfaceText.line("phoneSettings.transcriptionLanguageHint", "Sets the language of the speech model. A language marked needs download downloads only when you press Download.")
    }
    /// What the Download button does, in the words of the Mac's (`TranscriptionWording.downloadHint`) for an iPhone.
    static var speechModelDownloadHint: String {
        // Translators: Hint of speech-model download button in iPhone Settings. Keep "iOS".
        InterfaceText.line("phoneSettings.speechModelDownloadHint", "Downloads the speech model from Apple, kept and shared by iOS. Nothing else is downloaded, and the book's audio never leaves this iPhone.")
    }
    /// The caption under the Transcription section: what the model is for, Transcribe Audio… in the language the section
    /// chooses (DR27) and the naming of a talking book's chapters at import (FU54), and that nothing downloads by itself.
    static var speechModelFooter: String {
        SentenceWording.joined([
            // Translators: Starts iPhone Transcription footer. Match Transcribe Audio command; "here" is this section.
            InterfaceText.line("phoneSettings.speechModelFooterTranscribe", "Transcribe Audio uses the speech model of the language chosen here."),
            // Translators: iPhone Transcription footer. Talking book: numbered chapters. Match Download button.
            InterfaceText.line("phoneSettings.speechModelFooter", "TextMouth names a talking book's numbered chapters from their audio, with the speech model for the book's language. Nothing downloads until you press Download."),
        ])
    }
    /// What VoiceOver hears once a speech model has downloaded: the first sentence of the Mac sheet's
    /// (`TranscriptionWording.downloaded`), whose second says the book can be transcribed, and Settings has no book.
    static func speechModelDownloaded(languageName: String) -> String {
        // Translators: Announced in iPhone Settings when a speech model downloads. %@: language name.
        InterfaceText.line("phoneSettings.speechModelDownloaded", "The \(languageName) model is downloaded.")
    }
    /// Why the Transcription section cannot offer a model, on an iPhone that cannot run the recognizer.
    static var speechModelUnavailable: String {
        // Translators: Note in iPhone Settings, Transcription when this iPhone cannot run the model.
        InterfaceText.line("phoneSettings.speechModelUnavailable", "This iPhone can't run the speech model that transcription uses.")
    }

    // MARK: Text

    /// What the Text row opens, as its hint: the row's name alone does not say.
    static var textRowHint: String {
        // Translators: Hint of Text row in iPhone Settings, listing what that screen holds.
        InterfaceText.line("phoneSettings.textRowHint", "Text rules, repeated symbols, and pronunciation lexicons")
    }
    /// The heading over the list of rules on the Text screen.
    static var textRulesHeading: String {
        // Translators: Heading over text substitution rules on iPhone Text screen.
        InterfaceText.line("phoneSettings.textRulesHeading", "Rules")
    }

    // MARK: Statistics and About

    /// The section holding Reading Statistics.
    static var statisticsSection: String {
        // Translators: iPhone Settings section heading for Reading Statistics.
        InterfaceText.line("phoneSettings.statisticsSection", "Statistics")
    }
    /// The row that pushes the reading statistics, and the title of what it
    /// pushes.
    static var readingStatistics: String {
        // Translators: iPhone Settings row label and screen title.
        InterfaceText.line("phoneSettings.readingStatistics", "Reading Statistics")
    }
    /// The section holding the version and the logs.
    static var aboutSection: String {
        // Translators: iPhone Settings section heading for version and logs.
        InterfaceText.line("phoneSettings.aboutSection", "About")
    }
    /// The row naming the app's version.
    static var version: String {
        // Translators: Label of the app version row in iPhone Settings.
        InterfaceText.line("phoneSettings.version", "Version")
    }
    /// The button that shares the logs.
    static var shareLogs: String {
        // Translators: Button in iPhone Settings sharing recent logs. Ellipsis: opens share sheet.
        InterfaceText.line("phoneSettings.shareLogs", "Share Logs…")
    }
    /// What sharing the logs does.
    static var shareLogsHint: String {
        // Translators: Hint of the Share Logs button in iPhone Settings.
        InterfaceText.line("phoneSettings.shareLogsHint", "Shares recent logs as a text file. They hold no book text.")
    }
}
