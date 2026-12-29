import Foundation
import TextMouthBase

/// Every word about the voice, speed, and pitch that a feed, a folder, or the
/// Reading List has of its own (FR23): what a reader says as one changes, and
/// the controls that switch them on, on both apps.
///
/// What is said names the new value first and then the place it was changed
/// for, so a listener stepping the speed hears the speed at once.
enum PlaybackScopeWording {

    // MARK: While Reading

    /// `change`, the new voice, speed, or pitch as the reader says it, with
    /// where it was changed: "1.5 times speed, for this feed". No layer is
    /// the book itself, which keeps its own while a place around it has some.
    /// On the iPhone it is also the value of the reader's Speed.
    static func said(_ change: String, for layer: PlaybackLayer?) -> String {
        switch layer?.place {
        case nil:
            // Translators: Announced when open book changes its own setting. %@: new value ("1.5 times speed").
            return InterfaceText.line("playbackScope.said.book", "\(change), for this book only")
        case .feed:
            // Translators: Announced when a change applies to the whole feed. %@: new value ("1.5 times speed").
            return InterfaceText.line("playbackScope.said.feed", "\(change), for this feed")
        case .folder:
            // Translators: Announced when a change applies to the folder. %1$@: value ("275 words per minute"). %2$@: folder name.
            return InterfaceText.line("playbackScope.said.folder", "\(change), for the folder \(layer?.name ?? "")")
        case .readingList:
            // Translators: Announced when a change applies to Reading List. %@: value ("Pitch 1.2").
            return InterfaceText.line("playbackScope.said.readingList", "\(change), for the Reading List")
        }
    }

    /// The line at the top of a book's voice and speed sheet that says what
    /// changes made there are for.
    static func changesAreFor(_ layer: PlaybackLayer?) -> String {
        switch layer?.place {
        case nil:
            // Translators: Line in book voice/speed/pitch sheet when book keeps its own settings.
            return InterfaceText.line("playbackScope.changesAreFor.book", "Changes here are for this book only")
        case .feed:
            // Translators: Line in voice/speed/pitch sheet: edits whole feed. %@: feed title.
            return InterfaceText.line("playbackScope.changesAreFor.feed", "Changes here are for the feed \(layer?.name ?? "")")
        case .folder:
            // Translators: Line in voice/speed/pitch sheet: edits whole folder. %@: folder name.
            return InterfaceText.line("playbackScope.changesAreFor.folder", "Changes here are for the folder \(layer?.name ?? "")")
        case .readingList:
            // Translators: Line in voice/speed/pitch sheet: edits all books opened from Reading List.
            return InterfaceText.line("playbackScope.changesAreFor.readingList", "Changes here are for the Reading List")
        }
    }

    // MARK: The Switches

    /// The switch that gives a place, or with nil the open book, a voice,
    /// speed, and pitch of its own, or an audio speed and pitch.
    static func ownSwitch(_ place: PlaybackPlace?, _ kind: PlaybackKind) -> String {
        switch (place, kind) {
        case (nil, .speech):
            // Translators: Switch in book voice/speed sheet overriding feed, folder, or Reading List.
            return InterfaceText.line("playbackScope.own.book.speech", "This book has its own voice, speed, and pitch")
        case (nil, .audio):
            // Translators: Switch in audiobook Book Settings overriding feed, folder, or Reading List.
            return InterfaceText.line("playbackScope.own.book.audio", "This book has its own audio speed and pitch")
        case (.feed, .speech):
            // Translators: Switch in Feed Settings giving articles their own voice, speed, and pitch.
            return InterfaceText.line("playbackScope.own.feed.speech", "This feed has its own voice, speed, and pitch")
        case (.feed, .audio):
            // Translators: Switch in Feed Settings giving episodes their own audio speed and pitch.
            return InterfaceText.line("playbackScope.own.feed.audio", "This feed has its own audio speed and pitch")
        case (.folder, .speech):
            // Translators: Switch in Folder Settings giving books their own voice, speed, and pitch.
            return InterfaceText.line("playbackScope.own.folder.speech", "This folder has its own voice, speed, and pitch")
        case (.folder, .audio):
            // Translators: Switch in Folder Settings giving audiobooks their own speed and pitch.
            return InterfaceText.line("playbackScope.own.folder.audio", "This folder has its own audio speed and pitch")
        case (.readingList, .speech):
            // Translators: Switch in Reading List settings giving books their own voice, speed, and pitch.
            return InterfaceText.line("playbackScope.own.readingList.speech", "The Reading List has its own voice, speed, and pitch")
        case (.readingList, .audio):
            // Translators: Switch in Reading List settings giving audiobooks their own speed and pitch.
            return InterfaceText.line("playbackScope.own.readingList.audio", "The Reading List has its own audio speed and pitch")
        }
    }

    /// The switch's hint: which books follow the place's settings, or, with
    /// nil, what the open book follows while it has none of its own.
    static func ownHint(_ place: PlaybackPlace?) -> String {
        switch place {
        case nil:
            // Translators: Hint of switch letting one book keep its own voice, speed, and pitch.
            return InterfaceText.line("playbackScope.ownHint.book", "While it is off, the book follows its feed, its folder, or the Reading List")
        case .feed:
            // Translators: Hint of Feed Settings switch for per-feed voice, speed, and pitch.
            return InterfaceText.line("playbackScope.ownHint.feed", "They count for every item of this feed that has none of its own")
        case .folder:
            // Translators: Hint of Folder Settings switch for per-folder voice, speed, and pitch.
            return InterfaceText.line("playbackScope.ownHint.folder", "They count for every book in this folder, and in the folders inside it, that has none of its own")
        case .readingList:
            // Translators: Hint of Reading List switch for per-list voice, speed, and pitch.
            return InterfaceText.line("playbackScope.ownHint.readingList", "They count for every book opened from the Reading List that has none of its own")
        }
    }

    // MARK: Values From Further Out

    /// `value`, a speed or pitch that a book or a place does not set itself,
    /// with where it is set: "200 words per minute, the global setting".
    static func value(_ value: String, setBy layer: PlaybackLayer?) -> String {
        switch layer?.place {
        case nil:
            // Translators: VoiceOver value of inherited speed/pitch slider in Feed/Folder/Reading List settings. %@: value ("200 words per minute").
            return InterfaceText.line("playbackScope.value.global", "\(value), the global setting")
        case .readingList:
            // Translators: VoiceOver value for reader toolbar speed using Reading List's setting. %@: speed ("1.5 times speed").
            return InterfaceText.line("playbackScope.value.readingList", "\(value), set for the Reading List")
        case .feed:
            // Translators: VoiceOver value for reader toolbar speed or inherited Folder Settings slider. %1$@: value ("1.5 times speed"). %2$@: feed title.
            return InterfaceText.line("playbackScope.value.feed", "\(value), set for the feed \(layer?.name ?? "")")
        case .folder:
            // Translators: VoiceOver value for reader toolbar speed or inherited Feed/Folder Settings slider. %1$@: value ("1.5 times speed"). %2$@: folder name.
            return InterfaceText.line("playbackScope.value.folder", "\(value), set for the folder \(layer?.name ?? "")")
        }
    }

    /// The first choice of a place's Voice pop-up button: no voice of its
    /// own, so the one set further out reads. `voice` is that voice's name.
    static func unsetVoice(_ voice: String, setBy layer: PlaybackLayer?) -> String {
        switch layer?.place {
        case nil, .readingList:
            // Translators: Pop-up choice or checkbox following global setting (Feed/Folder/Reading List/Audio Info). %@: global value.
            return InterfaceText.line("common.useTheGlobalSettingValue", "Use the global setting (\(voice))")
        case .feed:
            // Translators: First Voice pop-up choice in Folder Settings: inherit feed's voice. %1$@: feed title. %2$@: voice name.
            return InterfaceText.line("playbackScope.unsetVoice.feed", "Use the voice of the feed \(layer?.name ?? "") (\(voice))")
        case .folder:
            // Translators: First Voice pop-up choice in Feed/Folder Settings: inherit parent folder's voice. %1$@: folder name. %2$@: voice name.
            return InterfaceText.line("playbackScope.unsetVoice.folder", "Use the voice of the folder \(layer?.name ?? "") (\(voice))")
        }
    }

    /// The place's own voice among its choices, on a device that has not
    /// installed it. It is kept, and reads where it is installed.
    static var missingVoice: String {
        // Translators: Choice in Feed/Folder/Reading List Voice pop-up for a saved voice not installed here.
        InterfaceText.line("playbackScope.missingVoice", "A voice that isn't installed here")
    }

    /// The global voice's name in `unsetVoice(_:setBy:)`, where none was
    /// chosen or the one chosen is not installed.
    static var systemVoice: String {
        // Translators: Voice name inside "Use the global setting (…)" when none is set. Lowercase in English.
        InterfaceText.line("playbackScope.systemVoice", "the system's default voice")
    }

    // MARK: Books With Settings of Their Own

    /// The line that counts the books that keep their own settings and so
    /// don't follow the place's. `count` is the count in words, "12 episodes".
    static func keepTheirOwn(_ count: String) -> String {
        // Translators: Line in Feed/Folder/Reading List settings above remove button. %@: count ("12 episodes", "1 book").
        InterfaceText.line("playbackScope.keepTheirOwn", "With settings of their own: \(count)")
    }

    /// The button that removes them, which asks first.
    static var removeTitle: String {
        // Translators: Button in Feed/Folder/Reading List settings clearing per-item settings; prompts first.
        InterfaceText.line("playbackScope.removeTitle", "Remove Their Own Settings…")
    }

    /// The question's title.
    static var removeQuestion: String {
        // Translators: Alert title before clearing per-book or per-episode playback settings.
        InterfaceText.line("playbackScope.removeQuestion", "Remove their own settings?")
    }

    /// The question's message.
    static func removeMessage(_ count: String) -> String {
        // Translators: Alert message before clearing per-book/episode settings. %@: count ("12 episodes", "1 book").
        InterfaceText.line("playbackScope.removeMessage", "This removes the voice, speed, and pitch kept for each alone, so they follow the settings here: \(count). You can't undo it.")
    }

    /// The question's button that removes them.
    static var removeConfirmation: String {
        // Translators: Button/action removing marker, bookmark, voice overrides, book/folder, or view filter.
        InterfaceText.line("common.remove", "Remove")
    }

    /// Said once they are removed.
    static func removed(_ count: String) -> String {
        // Translators: Announced after clearing per-book/episode settings. %@: count ("12 episodes", "1 book").
        InterfaceText.line("playbackScope.removed", "Own settings removed: \(count)")
    }
}
