import Foundation
import TextMouthBase
import TextMouthParsers

/// Every word that Book Settings (FR112) says of its own: its name, its
/// headings, and the sliders and buttons of a book's voice, speed, and pitch.
/// The rows about the book's file have the words they always had
/// (`MetadataEditorWording`, `LibrarySheetWording`).
///
/// The playback bar's save button and the sheet's Save to Global Settings
/// both run `BookPlayback.saveSettingsToGlobal()`, which copies the book's
/// voice, speed, and pitch, so both name all three (TODO A10). The sheet's
/// Reset to Global Settings, which clears all three, says so too.
enum BookSettingsWording {
    // MARK: The sheet

    /// The sheet's heading, and the title of what opens it: the reader's
    /// button, the menu's command, and a book row's action.
    static var name: String {
        // Translators: Name of the sheet that holds everything about one book: its voice and speed, its title and author, and its file. Also the title of the commands and buttons that open it, and the name of their keyboard shortcut. Title case.
        InterfaceText.line("bookSettings.name", "Book Settings")
    }

    /// The sheet's title, naming the book: "Book Settings: Dune".
    static func title(of bookTitle: String) -> String {
        SentenceWording.labelled(name, bookTitle)
    }

    /// The heading of `part` for `book`.
    static func heading(of part: BookSettingsLayout.Part, for book: Book) -> String {
        switch part {
        case .playback:
            book.format.isAudio
                // Translators: Heading in Book Settings over an audiobook's speed and pitch: how it sounds.
                ? InterfaceText.line("bookSettings.audioHeading", "Audio")
                // Translators: Heading in Book Settings over the voice, speed and pitch a book is read aloud with. Title case.
                : InterfaceText.line("bookSettings.voiceHeading", "Voice and Speed")
        case .details:
            // Translators: Heading in Book Settings over what the book is: its title, author, series and so on.
            InterfaceText.line("speechRefusal.detailsLabel", "Details")
        case .kind:
            kindHeading(of: book.format)
        case .file:
            // Translators: Heading in Book Settings over the facts about the book's file: its format, when it was added, and where it is kept.
            InterfaceText.line("audioEditor.fileLabel", "File")
        }
    }

    /// The heading over what only one kind of file has: the kind's name, as
    /// "Braille". An audiobook's isn't "Audio", which is the first heading's.
    private static func kindHeading(of format: BookFormat) -> String {
        switch format {
        case .audio:
            // Translators: Heading in Book Settings over the choices that only an audiobook has.
            InterfaceText.line("bookSettings.audiobookHeading", "Audiobook")
        case .html, .webarchive:
            // Translators: Heading in Book Settings over the choices that only a web page has: its address, how it is read, and Reload. Title case.
            InterfaceText.line("bookSettings.webPageHeading", "Web Page")
        default:
            format.displayName
        }
    }

    // MARK: Details

    /// Why an episode's or article's details can't be changed, and the way out
    /// (FR11, branch D): "An episode's details come from its feed; Move to
    /// Library… makes it a book you can edit."
    static func whyReadOnly(isArticle: Bool) -> String {
        let moveName = ShortcutAction.moveToLibrary.title
        return isArticle
            // Translators: The first line under Details in an article's Book Settings: why nothing there can be changed, and the way out. %@ is the name of the Move to Library command.
            ? InterfaceText.line("feedItemBookInfo.whyReadOnly.article", "An article's details come from its feed; \(moveName) makes it a book you can edit.")
            // Translators: The first line under Details in an episode's Book Settings: why nothing there can be changed, and the way out. %@ is the name of the Move to Library command.
            : InterfaceText.line("feedItemBookInfo.whyReadOnly.episode", "An episode's details come from its feed; \(moveName) makes it a book you can edit.")
    }

    /// The row that names the feed an episode or article came from.
    static var feedLabel: String {
        // Translators: Name of the row in Book Settings that shows the feed an episode or article came from.
        InterfaceText.line("feed.feedNote", "Feed")
    }

    /// The heading of the sheet with the text fields for a book's details.
    static var editDetails: String {
        // Translators: Name of the sheet in which a book's title, author and other details are typed. The button that opens it has the same name with an ellipsis. Title case.
        InterfaceText.line("bookSettings.editDetails", "Edit Details")
    }

    /// The button that opens it: "Edit Details…".
    static var editDetailsButton: String { RemovalText.withEllipsis(editDetails) }

    // MARK: Voice, speed, and pitch

    /// What stands in place of the voices where none is installed.
    /// **Unverified:** the path's wording on an iPhone.
    static var noVoices: String {
        // Translators: What the iPhone's voice list says once the voices have loaded and none is installed. "Settings, Accessibility, Read & Speak" is the path in iOS's own Settings app, so keep those names as iOS shows them in the language.
        InterfaceText.line("phoneVoice.noVoices", "No voices are installed. Add voices in Settings, Accessibility, Read & Speak.")
    }

    /// What Preview Voice says, in the voice, speed, and pitch in use.
    static let previewSentence = "Hello! This is how I'll read for you." // l10n: no (spoken by the previewed voice, not read in the interface language)

    /// The audiobook speed slider's label, which VoiceOver reads before the
    /// speed: "Audio speed, 1.25 times speed".
    static var audioSpeedLabel: String {
        // Translators: Label of an audiobook's speed slider; VoiceOver reads it before the speed.
        InterfaceText.line("bookSettings.audioSpeedLabel", "Audio speed")
    }

    /// The audiobook pitch slider's label, which VoiceOver reads before the
    /// pitch: "Audio pitch, 1.25 times pitch" (FR81).
    static var audioPitchLabel: String {
        // Translators: Label of an audiobook's pitch slider, under its speed slider; VoiceOver reads it before the pitch. The pitch is the recording's own, raised or lowered.
        InterfaceText.line("bookSettings.audioPitchLabel", "Audio pitch")
    }

    // MARK: Saving and resetting

    /// The sheet's Save to Global Settings button's title, for a text book
    /// and an audiobook alike (FR71).
    static var saveButtonTitle: String {
        // Translators: Button of a text book's Book Settings that saves its voice, speed and pitch as the settings for every book.
        InterfaceText.line("bookSettings.saveButtonTitle", "Save to Global Settings")
    }

    /// The save buttons' VoiceOver label.
    static var saveAsDefaultsLabel: String {
        // Translators: What VoiceOver calls the buttons that save a text book's voice, speed and pitch as the settings for every book.
        InterfaceText.line("bookSettings.saveAsDefaultsLabel", "Save this book's voice, speed, and pitch as the global defaults")
    }

    /// The save buttons' hint, and the bar's tooltip: what saving does.
    static var saveAsDefaultsHint: String {
        // Translators: Hint and tooltip of the buttons that save a text book's voice, speed and pitch as the settings for every book.
        InterfaceText.line("bookSettings.saveAsDefaultsHint", "Updates the default voice, speed, and pitch for every book without settings of its own.")
    }

    /// What VoiceOver calls the save buttons: an audiobook's names the two
    /// settings it copies (FR81), a text book's is `saveAsDefaultsLabel`
    /// (FR71).
    static func saveLabel(isAudioBook: Bool) -> String {
        isAudioBook
            // Translators: What VoiceOver calls the buttons that save an audiobook's speed and pitch as the ones for every audiobook.
            ? InterfaceText.line("bookSettings.saveAsDefaultsLabel.speedAndPitch", "Save this book's audio speed and pitch as the global defaults")
            : saveAsDefaultsLabel
    }

    /// The save buttons' hint, and the bar's tooltip: an audiobook's says
    /// what saving does to its speed and pitch, a text book's is
    /// `saveAsDefaultsHint`.
    static func saveHint(isAudioBook: Bool) -> String {
        isAudioBook
            // Translators: Hint and tooltip of the buttons that save an audiobook's speed and pitch as the ones for every audiobook without its own.
            ? InterfaceText.line("bookSettings.saveAsDefaultsHint.speedAndPitch", "Updates the default audio speed and pitch for every audiobook without settings of its own.")
            : saveAsDefaultsHint
    }

    /// The sheet's Reset button's title: an audiobook's "Reset to Normal
    /// Speed and Pitch", or a text book's "Reset to Global Settings".
    ///
    /// An audiobook's says "Normal Speed and Pitch" while the global audio
    /// speed (`audioDefault`) and pitch (`pitchDefault`) are the normal ones,
    /// and "Global Settings" once either is another (FR71, FR81), since it
    /// then sets the book to that.
    static func resetButtonTitle(
        isAudioBook: Bool,
        audioDefault: Double = AudioSpeed.normal,
        pitchDefault: Double = AudioPitch.normal
    ) -> String {
        resetsToNormal(isAudioBook: isAudioBook, audioDefault: audioDefault, pitchDefault: pitchDefault)
            // Translators: Button of an audiobook's Book Settings that sets its speed and pitch back to normal.
            ? InterfaceText.line("bookSettings.resetTitle.normalSpeedAndPitch", "Reset to Normal Speed and Pitch")
            // Translators: Button of Book Settings that removes the book's own voice, speed and pitch, or an audiobook's own speed and pitch, once the speed or pitch for every audiobook is not the normal one.
            : InterfaceText.line("bookSettings.resetButtonTitle.global", "Reset to Global Settings")
    }

    /// Whether an audiobook's reset goes to the normal speed and pitch: it
    /// is an audiobook, and the global audio speed (`audioDefault`) and pitch
    /// (`pitchDefault`) are the normal ones.
    private static func resetsToNormal(isAudioBook: Bool, audioDefault: Double, pitchDefault: Double) -> Bool {
        isAudioBook && AudioSpeed.normalized(audioDefault) == AudioSpeed.normal && !AudioPitch.isShifted(pitchDefault)
    }

    /// The VoiceOver label of a text book's Reset to Global Settings.
    static var resetToDefaultsLabel: String {
        // Translators: What VoiceOver calls the button that removes a text book's own voice, speed and pitch.
        InterfaceText.line("bookSettings.resetToDefaultsLabel", "Reset this book's voice, speed, and pitch to the global defaults")
    }

    /// A text book's Reset hint: what resetting does.
    static var resetToDefaultsHint: String {
        // Translators: Hint of the button that removes a text book's own voice, speed and pitch.
        InterfaceText.line("bookSettings.resetToDefaultsHint", "Removes this book's own voice, speed, and pitch, so it uses the global defaults.")
    }

    /// What VoiceOver calls the sheet's Reset button: an audiobook's "Reset
    /// to normal audio speed and pitch", or a text book's
    /// `resetToDefaultsLabel`.
    static func resetLabel(
        isAudioBook: Bool,
        audioDefault: Double = AudioSpeed.normal,
        pitchDefault: Double = AudioPitch.normal
    ) -> String {
        guard isAudioBook else { return resetToDefaultsLabel }
        return resetsToNormal(isAudioBook: true, audioDefault: audioDefault, pitchDefault: pitchDefault)
            // Translators: What VoiceOver calls the button that sets an audiobook's speed and pitch back to normal.
            ? InterfaceText.line("bookSettings.resetLabel.normalSpeedAndPitch", "Reset to normal audio speed and pitch")
            // Translators: What VoiceOver calls the button that removes an audiobook's own speed and pitch, so it plays at the ones for every audiobook, which are not both the normal ones.
            : InterfaceText.line("bookSettings.resetLabel.globalSpeedAndPitch", "Reset this book's audio speed and pitch to the global defaults")
    }

    /// The sheet's Reset button's hint: an audiobook's names the speed and
    /// pitch it resets to, a text book's is `resetToDefaultsHint`.
    static func resetHint(
        isAudioBook: Bool,
        audioDefault: Double = AudioSpeed.normal,
        pitchDefault: Double = AudioPitch.normal
    ) -> String {
        guard isAudioBook else { return resetToDefaultsHint }
        let speed = AudioSpeed.spokenLabel(for: audioDefault)
        let pitch = AudioPitch.spokenLabel(for: pitchDefault)
        // Translators: Hint of the button that sets an audiobook's speed and pitch back to the ones for every audiobook. %1$@ names that speed, such as "1.0 times speed"; %2$@ names that pitch, such as "1.0 times pitch".
        return InterfaceText.line("bookSettings.resetHint.speedAndPitch", "Resets this book to \(speed), \(pitch)")
    }

    /// What VoiceOver is told once a text book's reset has run; it names
    /// all three settings the reset clears, as the button does.
    static var resetDone: String {
        // Translators: Announcement after a text book's own voice, speed and pitch were removed, so it uses the settings for every book.
        InterfaceText.line("bookSettings.resetDone", "Using global voice, speed, and pitch settings")
    }

    // MARK: A talking book's chapter names (FMT63)

    /// The button that names a talking book's placeholder chapters from what
    /// is spoken in them.
    static var nameChaptersTitle: String {
        // Translators: Button in Book Settings for an audiobook whose chapters are named only with numbers: names each from what the narrator says at its start. Title case.
        InterfaceText.line("bookSettings.nameChapters", "Name Chapters from the Speech")
    }

    /// The hint of that button.
    static var nameChaptersHint: String {
        // Translators: Hint of the button that names an audiobook's chapters from what the narrator says.
        InterfaceText.line("bookSettings.nameChaptersHint", "Listens to the start of each chapter named only with a number, and names it from what is said. Nothing plays aloud.")
    }

    /// The button that puts the book's own chapter names back.
    static var restoreNamesTitle: String {
        // Translators: Button in Book Settings that replaces the chapter names heard in an audiobook's speech with the names the book itself had. Title case.
        InterfaceText.line("bookSettings.restoreNames", "Use the Book’s Own Chapter Names")
    }

    /// The hint of that button.
    static var restoreNamesHint: String {
        // Translators: Hint of the button that puts an audiobook's own chapter names back.
        InterfaceText.line("bookSettings.restoreNamesHint", "Puts back the names the book had. A name typed since stays.")
    }

    /// Said once the book's own names are back.
    static var namesRestored: String {
        // Translators: VoiceOver announcement once an audiobook's own chapter names are back.
        InterfaceText.line("bookSettings.namesRestored", "The book’s own chapter names are back.")
    }

    /// Said, and shown, when no speech model for the book's language is on
    /// this device: nothing is downloaded from here.
    static func noSpeechModel(languageName: String) -> String {
        // Translators: Shown and announced when the chapters of an audiobook can't be named because the speech model for its language is not installed. %@ is the language's name, such as "English".
        InterfaceText.line("bookSettings.noSpeechModel", "No speech model for \(languageName) is installed. Download it with Transcribe Audio, then try again.")
    }

    /// Said, and shown, when the names could not be saved. `reason` is why.
    static func namesNotSaved(_ reason: String) -> String {
        // Translators: Shown and announced when new chapter names could not be saved. %@ is why, a sentence from the system or the app.
        InterfaceText.line("bookSettings.namesNotSaved", "The chapter names could not be saved. \(reason)")
    }
}
