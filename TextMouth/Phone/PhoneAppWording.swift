import Foundation
import TextMouthBase

/// The words of the iPhone app's frame: its first screen, its bare reader, and
/// the app-wide alert. Each is the Mac's word, which sits inside a Mac view, or
/// a word the spec gives. `PhoneAppWordingTests` reads the Mac's sources, so a
/// change on the Mac cannot leave the phone saying something else.
///
/// The buttons shared by both apps live in `CommonWording`. All of these
/// words are computed, so no language is cached.
enum PhoneAppWording {
    // MARK: The App-Wide Alert (the Mac's, in ContentView)

    /// The alert's title, when the library names no kind of problem.
    static var errorTitle: String {
        // Translators: Generic alert title for errors in the app or reader.
        InterfaceText.line("common.error", "Error")
    }

    /// The alert's message, when the library gives none.
    static var unknownError: String {
        // Translators: Alert message when no details are known about an error.
        InterfaceText.line("common.anUnknownErrorOccurred", "An unknown error occurred.")
    }

    // MARK: The First Screen (the spec's)

    /// The navigation title of the Library.
    static var libraryTitle: String {
        // Translators: Library menu, main/Settings tab title, shortcut group, top-level name (spoken and Record save-in).
        InterfaceText.line("common.library", "Library")
    }

    /// The one row of a library with no books.
    static var emptyLibrary: String {
        // Translators: Empty library row. Match the "Add to Library" button label.
        InterfaceText.line("phoneApp.emptyLibrary", "Your library is empty. Add to Library adds a book.")
    }

    // MARK: The Bare Reader

    /// The Play button's label, by the Mac's words in PlaybackControlsView.
    static func playButton(isPlaying: Bool) -> String {
        isPlaying
            // Translators: Button pausing playback in reader or pausing recording in Record window.
            ? InterfaceText.line("common.pause", "Pause")
            // Translators: Play button in reader; Play media-key event (Sleep Timer) and Sound Effects event.
            : InterfaceText.line("common.play", "Play")
    }

    /// The Play button's value while the book loads (the spec's).
    static var loading: String {
        // Translators: VoiceOver value of the Play button while a book loads.
        InterfaceText.line("phoneApp.loading", "Loading")
    }

    // MARK: Reopening at Launch

    /// Said with low priority at a launch after the app ended while opening the
    /// book `title`, which is therefore not opened again (the engineering
    /// review's F4, in its words).
    static func closedWhileOpening(_ title: String) -> String {
        // Translators: Announced at launch after app closed opening a book. %@: book title.
        InterfaceText.line("phoneApp.closedWhileOpening", "TextMouth closed while opening \(title), so it wasn't reopened.")
    }
}
