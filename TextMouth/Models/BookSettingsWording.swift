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
        // Translators: Sheet title, menu/button title, and Library shortcut action for one book's settings. Title case.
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
                // Translators: Heading in Book Settings for audiobook speed and pitch.
                ? InterfaceText.line("bookSettings.audioHeading", "Audio")
                // Translators: Heading in Book Settings for voice, speed, and pitch. Title case.
                : InterfaceText.line("bookSettings.voiceHeading", "Voice and Speed")
        case .details:
            // Translators: Heading in Book Settings; VoiceOver label of speech refusal report text area.
            InterfaceText.line("speechRefusal.detailsLabel", "Details")
        case .kind:
            kindHeading(of: book.format)
        case .file:
            // Translators: Book Settings heading (file details); file name label in Audio Info.
            InterfaceText.line("audioEditor.fileLabel", "File")
        }
    }

    /// The heading over what only one kind of file has: the kind's name, as
    /// "Braille". An audiobook's isn't "Audio", which is the first heading's.
    private static func kindHeading(of format: BookFormat) -> String {
        switch format {
        case .audio:
            // Translators: Heading in Book Settings for audiobook-only options.
            InterfaceText.line("bookSettings.audiobookHeading", "Audiobook")
        case .html, .webarchive:
            // Translators: Heading in Book Settings for web-page options. Title case.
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
            // Translators: First line under Details in article's Book Settings. %@: Move to Library command.
            ? InterfaceText.line("feedItemBookInfo.whyReadOnly.article", "An article's details come from its feed; \(moveName) makes it a book you can edit.")
            // Translators: First line under Details in episode's Book Settings. %@: Move to Library command.
            : InterfaceText.line("feedItemBookInfo.whyReadOnly.episode", "An episode's details come from its feed; \(moveName) makes it a book you can edit.")
    }

    /// The row that names the feed an episode or article came from.
    static var feedLabel: String {
        // Translators: Book Settings source-feed row label; also tag on feed rows in Library and Folders. Title case.
        InterfaceText.line("feed.feedNote", "Feed")
    }

    /// The heading of the sheet with the text fields for a book's details.
    static var editDetails: String {
        // Translators: Sheet title for editing book details; opening button adds ellipsis. Title case.
        InterfaceText.line("bookSettings.editDetails", "Edit Details")
    }

    /// The button that opens it: "Edit Details…".
    static var editDetailsButton: String { RemovalText.withEllipsis(editDetails) }

    // MARK: Voice, speed, and pitch

    /// What stands in place of the voices where none is installed.
    /// **Unverified:** the path's wording on an iPhone.
    static var noVoices: String {
        // Translators: Empty iPhone voice list. Use Apple's names for Settings, Accessibility, Read & Speak.
        InterfaceText.line("phoneVoice.noVoices", "No voices are installed. Add voices in Settings, Accessibility, Read & Speak.")
    }

    /// What Preview Voice says, in the voice, speed, and pitch in use.
    static let previewSentence = "Hello! This is how I'll read for you." // l10n: no (spoken by the previewed voice, not read in the interface language)

    /// The audiobook speed slider's label, which VoiceOver reads before the
    /// speed: "Audio speed, 1.25 times speed".
    static var audioSpeedLabel: String {
        // Translators: VoiceOver label of audiobook speed slider.
        InterfaceText.line("bookSettings.audioSpeedLabel", "Audio speed")
    }

    /// The audiobook pitch slider's label, which VoiceOver reads before the
    /// pitch: "Audio pitch, 1.25 times pitch" (FR81).
    static var audioPitchLabel: String {
        // Translators: VoiceOver label of audiobook pitch slider (recording's pitch).
        InterfaceText.line("bookSettings.audioPitchLabel", "Audio pitch")
    }

    // MARK: Saving and resetting

    /// The sheet's Save to Global Settings button's title, for a text book
    /// and an audiobook alike (FR71).
    static var saveButtonTitle: String {
        // Translators: Button in Book Settings saving text book's voice, speed, and pitch as global.
        InterfaceText.line("bookSettings.saveButtonTitle", "Save to Global Settings")
    }

    /// The save buttons' VoiceOver label.
    static var saveAsDefaultsLabel: String {
        // Translators: VoiceOver label of buttons saving text book's voice, speed, and pitch as global.
        InterfaceText.line("bookSettings.saveAsDefaultsLabel", "Save this book's voice, speed, and pitch as the global defaults")
    }

    /// The save buttons' hint, and the bar's tooltip: what saving does.
    static var saveAsDefaultsHint: String {
        // Translators: Hint and tooltip of buttons saving text book's voice, speed, and pitch as global.
        InterfaceText.line("bookSettings.saveAsDefaultsHint", "Updates the default voice, speed, and pitch for every book without settings of its own.")
    }

    /// What VoiceOver calls the save buttons: an audiobook's names the two
    /// settings it copies (FR81), a text book's is `saveAsDefaultsLabel`
    /// (FR71).
    static func saveLabel(isAudioBook: Bool) -> String {
        isAudioBook
            // Translators: VoiceOver label of buttons saving audiobook's speed and pitch as global.
            ? InterfaceText.line("bookSettings.saveAsDefaultsLabel.speedAndPitch", "Save this book's audio speed and pitch as the global defaults")
            : saveAsDefaultsLabel
    }

    /// The save buttons' hint, and the bar's tooltip: an audiobook's says
    /// what saving does to its speed and pitch, a text book's is
    /// `saveAsDefaultsHint`.
    static func saveHint(isAudioBook: Bool) -> String {
        isAudioBook
            // Translators: Hint and tooltip of buttons saving audiobook's speed and pitch as global.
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
            // Translators: Button in Book Settings resetting audiobook speed and pitch to normal.
            ? InterfaceText.line("bookSettings.resetTitle.normalSpeedAndPitch", "Reset to Normal Speed and Pitch")
            // Translators: Button in Book Settings to clear book's overrides (audiobooks: when global defaults are changed).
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
        // Translators: VoiceOver label of button resetting text book's voice, speed, and pitch.
        InterfaceText.line("bookSettings.resetToDefaultsLabel", "Reset this book's voice, speed, and pitch to the global defaults")
    }

    /// A text book's Reset hint: what resetting does.
    static var resetToDefaultsHint: String {
        // Translators: Hint of button resetting text book's voice, speed, and pitch.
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
            // Translators: VoiceOver label of button resetting audiobook speed and pitch to normal.
            ? InterfaceText.line("bookSettings.resetLabel.normalSpeedAndPitch", "Reset to normal audio speed and pitch")
            // Translators: VoiceOver label of button resetting audiobook to changed global speed and pitch.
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
        // Translators: Hint of button resetting audiobook speed and pitch to global. %1$@: speed, such as "1.0 times speed". %2$@: pitch, such as "1.0 times pitch".
        return InterfaceText.line("bookSettings.resetHint.speedAndPitch", "Resets this book to \(speed), \(pitch)")
    }

    /// What VoiceOver is told once a text book's reset has run; it names
    /// all three settings the reset clears, as the button does.
    static var resetDone: String {
        // Translators: Announced after text book's voice, speed, and pitch are reset to global.
        InterfaceText.line("bookSettings.resetDone", "Using global voice, speed, and pitch settings")
    }

    // MARK: A talking book's chapter names (FMT63)

    /// The button that names a talking book's placeholder chapters from what
    /// is spoken in them.
    static var nameChaptersTitle: String {
        // Translators: Button in Book Settings for numbered audiobook chapters. Title case.
        InterfaceText.line("bookSettings.nameChapters", "Name Chapters from the Speech")
    }

    /// The hint of that button.
    static var nameChaptersHint: String {
        // Translators: Hint of Name Chapters from the Speech button.
        InterfaceText.line("bookSettings.nameChaptersHint", "Listens to the start of each chapter named only with a number, and names it from what is said. Nothing plays aloud.")
    }

    /// The button that puts the book's own chapter names back.
    static var restoreNamesTitle: String {
        // Translators: Button in Book Settings restoring audiobook's original chapter names. Title case.
        InterfaceText.line("bookSettings.restoreNames", "Use the Book’s Own Chapter Names")
    }

    /// The hint of that button.
    static var restoreNamesHint: String {
        // Translators: Hint of Use the Book's Own Chapter Names button.
        InterfaceText.line("bookSettings.restoreNamesHint", "Puts back the names the book had. A name typed since stays.")
    }

    /// Said once the book's own names are back.
    static var namesRestored: String {
        // Translators: Announced after audiobook's own chapter names are restored.
        InterfaceText.line("bookSettings.namesRestored", "The book’s own chapter names are back.")
    }

    /// Said, and shown, when no speech model for the book's language is on
    /// this device: nothing is downloaded from here.
    static func noSpeechModel(languageName: String) -> String {
        // Translators: Shown and announced if chapter-naming speech model is missing. %@: language name, such as "English".
        InterfaceText.line("bookSettings.noSpeechModel", "No speech model for \(languageName) is installed. Download it with Transcribe Audio, then try again.")
    }

    /// Said, and shown, when the names could not be saved. `reason` is why.
    static func namesNotSaved(_ reason: String) -> String {
        // Translators: Shown and announced if chapter names fail to save. %@: reason sentence.
        InterfaceText.line("bookSettings.namesNotSaved", "The chapter names could not be saved. \(reason)")
    }
}
