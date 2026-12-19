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
        // Translators: Title of the iPhone's Settings screen.
        InterfaceText.line("common.settings", "Settings")
    }

    // MARK: Navigation

    /// The row choosing what a text book moves by until it has a unit of its
    /// own.
    static var textNavigationUnit: String {
        // Translators: Label and title of the iPhone Settings row that chooses what a text book moves by until it has a unit of its own.
        InterfaceText.line("phoneSettings.textNavigationUnit", "Navigation unit for text books")
    }
    /// The row choosing what an audiobook moves by until it has a unit of its
    /// own.
    static var audioNavigationUnit: String {
        // Translators: Label and title of the iPhone Settings row that chooses what an audiobook moves by until it has a unit of its own.
        InterfaceText.line("phoneSettings.audioNavigationUnit", "Navigation unit for audiobooks")
    }
    /// What both rows do.
    static var navigationUnitHint: String {
        // Translators: Hint of the two iPhone Settings rows that choose a navigation unit, one for text books and one for audiobooks.
        InterfaceText.line("phoneSettings.navigationUnitHint", "What a book of this kind moves by until it has a unit of its own.")
    }

    /// The additional skips on the reader's buttons.
    static var secondSkip: String {
        // Translators: Heading for the second pair of steps on the iPhone reader's skip buttons.
        InterfaceText.line("phoneSettings.secondSkip", "Second skip")
    }

    /// Explain that the second pair is shared across the kind and how to reach it.
    static var secondSkipHelp: String {
        // Translators: Footer under Second skip in iPhone Settings. The second pair has no per-book choice and is reached through each skip button's VoiceOver actions or by touch and hold.
        InterfaceText.line("phoneSettings.secondSkipHelp", "Applies to all books of this kind. Use the skip button’s VoiceOver actions or touch and hold the button.")
    }

    // MARK: Sleep Timer

    /// The switch that lets a shake start an ended sleep timer again (FR55).
    static var shakeToRestartTimer: String {
        // Translators: Switch in the Sleep Timer section of iPhone Settings: shaking the iPhone soon after a sleep timer ends starts the same timer again.
        InterfaceText.line("phoneSettings.shakeToRestartTimer", "Shake to restart the timer")
    }
    /// What the switch does.
    static var shakeToRestartTimerHint: String {
        // Translators: Hint of the Shake to restart the timer switch in iPhone Settings.
        InterfaceText.line("phoneSettings.shakeToRestartTimerHint", "For a minute after a sleep timer ends, shaking iPhone starts it again.")
    }

    // MARK: Reading

    /// The section holding how the book's text is read: the settings of
    /// following the speech, Book content's height, and the skip buttons.
    static var readingSection: String {
        // Translators: Heading of the iPhone Settings section that holds the settings of how the book's text is shown and read on the reader screen.
        InterfaceText.line("phoneSettings.readingSection", "Reading")
    }
    /// What the Braille code row does, spoken after its label and value: the iPhone only reads braille files, so unlike the
    /// Mac's pop-up it says nothing of writing.
    static var brailleCodeHint: String {
        // Translators: The hint of the Braille code row in the iPhone's Settings, which opens the list of braille codes used to read braille files.
        InterfaceText.line("phoneSettings.brailleCodeHint", "The braille code for reading braille files.")
    }
    /// The caption under the Braille code row (FR32): which books it applies to and what a book keeps.
    static var brailleCaption: String {
        // Translators: The caption under the Braille code row in the iPhone's Settings. A book keeps the braille code it was added with.
        InterfaceText.line("phoneSettings.brailleCaption", "TextMouth reads braille files you add from now on with this code. A book keeps the code it was added with.")
    }
    /// The row choosing how tall the reader's Book content stands (FR54).
    static var bookContentHeight: String {
        // Translators: Label and title of the iPhone Settings row that chooses how tall the reader's Book content (the book's text area) stands. "Book content" is the element's name as VoiceOver reads it.
        InterfaceText.line("phoneSettings.bookContentHeight", "Book content height")
    }

    /// The switch that hides Skip backward and Skip forward from VoiceOver
    /// (FR54).
    static var hideSkipButtons: String {
        // Translators: Switch in the Reading section of iPhone Settings: VoiceOver passes over the reader's Skip backward and Skip forward buttons. VoiceOver is Apple's screen reader; keep its name.
        InterfaceText.line("phoneSettings.hideSkipButtons", "Hide skip buttons from VoiceOver")
    }
    /// What the switch does.
    static var hideSkipButtonsHint: String {
        // Translators: Hint of the Hide skip buttons from VoiceOver switch in iPhone Settings. Adjusting Play is VoiceOver's swipe up or down on the Play button.
        InterfaceText.line("phoneSettings.hideSkipButtonsHint", "Adjusting Play makes the same moves.")
    }

    // MARK: Feeds (FR53, phases F2 and F3)

    /// What the refresh interval does on an iPhone, where iOS picks the
    /// moment of a refresh in the background: the stepper's hint, in place
    /// of the Mac's.
    static var feedRefreshIntervalHint: String {
        // Translators: Hint of the "Refresh feeds every" stepper in the Feeds section of iPhone Settings. iOS, not TextMouth, decides when an app may refresh in the background; the hours are only the shortest wait.
        InterfaceText.line("phoneSettings.feedRefreshIntervalHint", "iOS refreshes no sooner than this, when it allows.")
    }
    /// What the Feeds section says, as text VoiceOver and braille read, while
    /// Background App Refresh is off for TextMouth in the iPhone's own
    /// Settings: iOS then runs no refresh in the background at all.
    static var backgroundRefreshOff: String {
        // Translators: A note in the Feeds section of iPhone Settings, shown while the iPhone's own "Background App Refresh" setting is off for TextMouth. "Background App Refresh" is the name of Apple's setting; use Apple's translation of it. "Settings" here is the iPhone's Settings app.
        InterfaceText.line("phoneSettings.backgroundRefreshOff", "Background App Refresh is off for TextMouth in the iPhone's Settings, so feeds refresh only while TextMouth is open.")
    }
    /// What the Feeds section says in its place while Low Power Mode is on,
    /// which turns Background App Refresh off for every app until it ends.
    static var lowPowerModeStopsBackgroundRefresh: String {
        // Translators: A note in the Feeds section of iPhone Settings, shown while the iPhone's Low Power Mode is on, which stops every app's refresh in the background. "Low Power Mode" is the name of Apple's setting; use Apple's translation of it.
        InterfaceText.line("phoneSettings.lowPowerModeStopsBackgroundRefresh", "Low Power Mode is on, so feeds refresh only while TextMouth is open.")
    }
    /// The switch that lets episodes download over cellular data.
    static var downloadOnCellular: String {
        // Translators: Switch in the Feeds section of iPhone Settings: whether podcast episodes may download over cellular (mobile) data.
        InterfaceText.line("phoneSettings.downloadOnCellular", "Download on cellular")
    }
    /// What the switch does.
    static var downloadOnCellularHint: String {
        // Translators: Hint of the Download on cellular switch in iPhone Settings. On, a podcast episode the listener asks for may download over cellular (mobile) data. Off, its download waits until the iPhone is on Wi-Fi. Episodes TextMouth downloads automatically wait for Wi-Fi either way.
        InterfaceText.line("phoneSettings.downloadOnCellularHint", "Lets an episode you ask for download over cellular data. While this is off, it waits for Wi-Fi, as the episodes TextMouth downloads by itself always do.")
    }

    // MARK: Transcription

    /// What the Transcription language row does, spoken after its label and value. Nothing downloads from the row itself.
    static var transcriptionLanguageHint: String {
        // Translators: Hint of the Transcription language row in iPhone Settings, which opens the list of languages. "needs download" is the status word a language shows when its speech model is not on this iPhone; Download is the name of a button.
        InterfaceText.line("phoneSettings.transcriptionLanguageHint", "Sets the language of the speech model. A language marked needs download downloads only when you press Download.")
    }
    /// What the Download button does, in the words of the Mac's (`TranscriptionWording.downloadHint`) for an iPhone.
    static var speechModelDownloadHint: String {
        // Translators: VoiceOver hint of the button in iPhone Settings that downloads a language's speech model. iOS is Apple's system name; keep it.
        InterfaceText.line("phoneSettings.speechModelDownloadHint", "Downloads the speech model from Apple, kept and shared by iOS. Nothing else is downloaded, and the book's audio never leaves this iPhone.")
    }
    /// The caption under the Transcription section: what the model is for, Transcribe Audio… in the language the section
    /// chooses (DR27) and the naming of a talking book's chapters at import (FU54), and that nothing downloads by itself.
    static var speechModelFooter: String {
        SentenceWording.joined([
            // Translators: The first sentence of the caption at the end of the Transcription section in iPhone Settings. Transcribe Audio is the name of a command; "here" is this section, whose Transcription language row chooses the language.
            InterfaceText.line("phoneSettings.speechModelFooterTranscribe", "Transcribe Audio uses the speech model of the language chosen here."),
            // Translators: The caption at the end of the Transcription section in iPhone Settings, after the sentence on Transcribe Audio. A talking book is an audiobook whose chapters are numbered placeholders such as "Section 3"; Download is the name of a button.
            InterfaceText.line("phoneSettings.speechModelFooter", "TextMouth names a talking book's numbered chapters from their audio, with the speech model for the book's language. Nothing downloads until you press Download."),
        ])
    }
    /// What VoiceOver hears once a speech model has downloaded: the first sentence of the Mac sheet's
    /// (`TranscriptionWording.downloaded`), whose second says the book can be transcribed, and Settings has no book.
    static func speechModelDownloaded(languageName: String) -> String {
        // Translators: What VoiceOver hears in iPhone Settings when a language's speech model has finished downloading. %@ is the language's name, such as "English".
        InterfaceText.line("phoneSettings.speechModelDownloaded", "The \(languageName) model is downloaded.")
    }
    /// Why the Transcription section cannot offer a model, on an iPhone that cannot run the recognizer.
    static var speechModelUnavailable: String {
        // Translators: Line of the Transcription section in iPhone Settings when this iPhone cannot run the speech model that names a talking book's chapters.
        InterfaceText.line("phoneSettings.speechModelUnavailable", "This iPhone can't run the speech model that transcription uses.")
    }

    // MARK: Text

    /// What the Text row opens, as its hint: the row's name alone does not say.
    static var textRowHint: String {
        // Translators: VoiceOver hint of the Text row in iPhone Settings, which opens the screen of text substitution rules. Names what that screen holds.
        InterfaceText.line("phoneSettings.textRowHint", "Text rules, repeated symbols, and pronunciation lexicons")
    }
    /// The heading over the list of rules on the Text screen.
    static var textRulesHeading: String {
        // Translators: Heading over the list of text substitution rules on the iPhone's Text screen, which VoiceOver's Headings rotor stops at.
        InterfaceText.line("phoneSettings.textRulesHeading", "Rules")
    }

    // MARK: Statistics and About

    /// The section holding Reading Statistics.
    static var statisticsSection: String {
        // Translators: Heading of the iPhone Settings section that holds the row for Reading Statistics.
        InterfaceText.line("phoneSettings.statisticsSection", "Statistics")
    }
    /// The row that pushes the reading statistics, and the title of what it
    /// pushes.
    static var readingStatistics: String {
        // Translators: Row in iPhone Settings that opens the reading statistics, and the title of the screen it opens.
        InterfaceText.line("phoneSettings.readingStatistics", "Reading Statistics")
    }
    /// The section holding the version and the logs.
    static var aboutSection: String {
        // Translators: Heading of the iPhone Settings section that holds the app's version and its logs.
        InterfaceText.line("phoneSettings.aboutSection", "About")
    }
    /// The row naming the app's version.
    static var version: String {
        // Translators: Label of the iPhone Settings row that names the app's version.
        InterfaceText.line("phoneSettings.version", "Version")
    }
    /// The button that shares the logs.
    static var shareLogs: String {
        // Translators: Button in iPhone Settings that shares TextMouth's recent logs as a text file. The ellipsis means the share sheet opens.
        InterfaceText.line("phoneSettings.shareLogs", "Share Logs…")
    }
    /// What sharing the logs does.
    static var shareLogsHint: String {
        // Translators: Hint of the Share Logs button in iPhone Settings.
        InterfaceText.line("phoneSettings.shareLogsHint", "Shares recent logs as a text file. They hold no book text.")
    }
}
