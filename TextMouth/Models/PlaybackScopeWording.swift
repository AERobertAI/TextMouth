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
            // Translators: Said after the open book's voice, speed, or pitch changes, when the book keeps its own although its feed, its folder, or the Reading List has settings of its own. %@ is the new setting, such as "1.5 times speed".
            return InterfaceText.line("playbackScope.said.book", "\(change), for this book only")
        case .feed:
            // Translators: Said after the voice, speed, or pitch changes while an item of a feed that has settings of its own is open: the change is for the whole feed. %@ is the new setting, such as "1.5 times speed".
            return InterfaceText.line("playbackScope.said.feed", "\(change), for this feed")
        case .folder:
            // Translators: Said after the voice, speed, or pitch changes while a book of a folder that has settings of its own is open: the change is for the whole folder. %1$@ is the new setting, such as "275 words per minute"; %2$@ is the folder's name.
            return InterfaceText.line("playbackScope.said.folder", "\(change), for the folder \(layer?.name ?? "")")
        case .readingList:
            // Translators: Said after the voice, speed, or pitch changes while a book opened from the Reading List is open and the list has settings of its own: the change is for every book opened from the list. %@ is the new setting, such as "Pitch 1.2".
            return InterfaceText.line("playbackScope.said.readingList", "\(change), for the Reading List")
        }
    }

    /// The line at the top of a book's voice and speed sheet that says what
    /// changes made there are for.
    static func changesAreFor(_ layer: PlaybackLayer?) -> String {
        switch layer?.place {
        case nil:
            // Translators: A line in the sheet with a book's voice, speed, and pitch, shown when its feed, its folder, or the Reading List has settings of its own but this book keeps its own.
            return InterfaceText.line("playbackScope.changesAreFor.book", "Changes here are for this book only")
        case .feed:
            // Translators: A line in the sheet with a book's voice, speed, and pitch: changing them changes the whole feed's. %@ is the feed's title.
            return InterfaceText.line("playbackScope.changesAreFor.feed", "Changes here are for the feed \(layer?.name ?? "")")
        case .folder:
            // Translators: A line in the sheet with a book's voice, speed, and pitch: changing them changes the whole folder's. %@ is the folder's name.
            return InterfaceText.line("playbackScope.changesAreFor.folder", "Changes here are for the folder \(layer?.name ?? "")")
        case .readingList:
            // Translators: A line in the sheet with a book's voice, speed, and pitch: changing them changes those of every book opened from the Reading List.
            return InterfaceText.line("playbackScope.changesAreFor.readingList", "Changes here are for the Reading List")
        }
    }

    // MARK: The Switches

    /// The switch that gives a place, or with nil the open book, a voice,
    /// speed, and pitch of its own, or an audio speed and pitch.
    static func ownSwitch(_ place: PlaybackPlace?, _ kind: PlaybackKind) -> String {
        switch (place, kind) {
        case (nil, .speech):
            // Translators: A switch in a book's voice and speed sheet, shown when the book's feed, its folder, or the Reading List has settings of its own. On: this book keeps its own instead.
            return InterfaceText.line("playbackScope.own.book.speech", "This book has its own voice, speed, and pitch")
        case (nil, .audio):
            // Translators: A switch in an audiobook's Book Settings, shown when its feed, its folder, or the Reading List has settings of its own. On: this audiobook keeps its own instead.
            return InterfaceText.line("playbackScope.own.book.audio", "This book has its own audio speed and pitch")
        case (.feed, .speech):
            // Translators: A switch in Feed Settings. On: the feed's articles are read aloud with a voice, speed, and pitch kept for this feed, not the global ones.
            return InterfaceText.line("playbackScope.own.feed.speech", "This feed has its own voice, speed, and pitch")
        case (.feed, .audio):
            // Translators: A switch in Feed Settings. On: the feed's episodes play at a speed and pitch kept for this feed, not the global ones.
            return InterfaceText.line("playbackScope.own.feed.audio", "This feed has its own audio speed and pitch")
        case (.folder, .speech):
            // Translators: A switch in Folder Settings. On: the folder's books are read aloud with a voice, speed, and pitch kept for this folder, not the global ones.
            return InterfaceText.line("playbackScope.own.folder.speech", "This folder has its own voice, speed, and pitch")
        case (.folder, .audio):
            // Translators: A switch in Folder Settings. On: the folder's audiobooks play at a speed and pitch kept for this folder, not the global ones.
            return InterfaceText.line("playbackScope.own.folder.audio", "This folder has its own audio speed and pitch")
        case (.readingList, .speech):
            // Translators: A switch in the Reading List's settings. On: books opened from the list are read aloud with a voice, speed, and pitch kept for the list, not the global ones.
            return InterfaceText.line("playbackScope.own.readingList.speech", "The Reading List has its own voice, speed, and pitch")
        case (.readingList, .audio):
            // Translators: A switch in the Reading List's settings. On: audiobooks opened from the list play at a speed and pitch kept for the list, not the global ones.
            return InterfaceText.line("playbackScope.own.readingList.audio", "The Reading List has its own audio speed and pitch")
        }
    }

    /// The switch's hint: which books follow the place's settings, or, with
    /// nil, what the open book follows while it has none of its own.
    static func ownHint(_ place: PlaybackPlace?) -> String {
        switch place {
        case nil:
            // Translators: VoiceOver hint of the switch that lets one book keep its own voice, speed, and pitch although its feed, its folder, or the Reading List has settings of its own.
            return InterfaceText.line("playbackScope.ownHint.book", "While it is off, the book follows its feed, its folder, or the Reading List")
        case .feed:
            // Translators: VoiceOver hint of the switch in Feed Settings that gives a feed its own voice, speed, and pitch.
            return InterfaceText.line("playbackScope.ownHint.feed", "They count for every item of this feed that has none of its own")
        case .folder:
            // Translators: VoiceOver hint of the switch in Folder Settings that gives a folder its own voice, speed, and pitch.
            return InterfaceText.line("playbackScope.ownHint.folder", "They count for every book in this folder, and in the folders inside it, that has none of its own")
        case .readingList:
            // Translators: VoiceOver hint of the switch in the Reading List's settings that gives the list its own voice, speed, and pitch.
            return InterfaceText.line("playbackScope.ownHint.readingList", "They count for every book opened from the Reading List that has none of its own")
        }
    }

    // MARK: Values From Further Out

    /// `value`, a speed or pitch that a book or a place does not set itself,
    /// with where it is set: "200 words per minute, the global setting".
    static func value(_ value: String, setBy layer: PlaybackLayer?) -> String {
        switch layer?.place {
        case nil:
            // Translators: The value of a speed or pitch slider in Feed Settings, Folder Settings, or the Reading List's settings, while the feed, the folder, or the list has not set one and the global setting counts. %@ is the value, such as "200 words per minute".
            return InterfaceText.line("playbackScope.value.global", "\(value), the global setting")
        case .readingList:
            // Translators: What VoiceOver says for the speed shown in a reader window's toolbar while the book is read at the Reading List's own speed. %@ is the speed, such as "1.5 times speed".
            return InterfaceText.line("playbackScope.value.readingList", "\(value), set for the Reading List")
        case .feed:
            // Translators: What VoiceOver says for the speed shown in a reader window's toolbar while the item is read at its feed's own speed; also the value of a speed or pitch slider in Folder Settings while the folder has not set one and that of the feed around it counts. %1$@ is the value, such as "1.5 times speed"; %2$@ is the feed's title.
            return InterfaceText.line("playbackScope.value.feed", "\(value), set for the feed \(layer?.name ?? "")")
        case .folder:
            // Translators: What VoiceOver says for the speed shown in a reader window's toolbar while the book is read at its folder's own speed; also the value of a speed or pitch slider in Feed Settings or Folder Settings while the feed or the folder has not set one and that of a folder around it counts. %1$@ is the value, such as "1.5 times speed"; %2$@ is the folder's name.
            return InterfaceText.line("playbackScope.value.folder", "\(value), set for the folder \(layer?.name ?? "")")
        }
    }

    /// The first choice of a place's Voice pop-up button: no voice of its
    /// own, so the one set further out reads. `voice` is that voice's name.
    static func unsetVoice(_ voice: String, setBy layer: PlaybackLayer?) -> String {
        switch layer?.place {
        case nil, .readingList:
            // Translators: The first choice of the Voice pop-up button in Feed Settings, Folder Settings, and the Reading List's settings: use the voice chosen in Settings. %@ is that voice's name.
            return InterfaceText.line("common.useTheGlobalSettingValue", "Use the global setting (\(voice))")
        case .feed:
            // Translators: The first choice of the Voice pop-up button in Folder Settings: use the voice set for the feed around the folder. %1$@ is the feed's title; %2$@ is the voice's name.
            return InterfaceText.line("playbackScope.unsetVoice.feed", "Use the voice of the feed \(layer?.name ?? "") (\(voice))")
        case .folder:
            // Translators: The first choice of the Voice pop-up button in Feed Settings and Folder Settings: use the voice set for a folder around it. %1$@ is that folder's name; %2$@ is the voice's name.
            return InterfaceText.line("playbackScope.unsetVoice.folder", "Use the voice of the folder \(layer?.name ?? "") (\(voice))")
        }
    }

    /// The place's own voice among its choices, on a device that has not
    /// installed it. It is kept, and reads where it is installed.
    static var missingVoice: String {
        // Translators: A choice of the Voice pop-up button in Feed Settings, Folder Settings, and the Reading List's settings. It stands for the voice already chosen there, on another device or before it was deleted, whose name isn't known because it isn't installed on this device.
        InterfaceText.line("playbackScope.missingVoice", "A voice that isn't installed here")
    }

    /// The global voice's name in `unsetVoice(_:setBy:)`, where none was
    /// chosen or the one chosen is not installed.
    static var systemVoice: String {
        // Translators: Stands for a voice's name inside "Use the global setting (…)", when no voice was chosen in Settings or the one chosen isn't installed on this device: the system then reads with its own default voice. Lowercase in English.
        InterfaceText.line("playbackScope.systemVoice", "the system's default voice")
    }

    // MARK: Books With Settings of Their Own

    /// The line that counts the books that keep their own settings and so
    /// don't follow the place's. `count` is the count in words, "12 episodes".
    static func keepTheirOwn(_ count: String) -> String {
        // Translators: A line in Feed Settings, Folder Settings, and the Reading List's settings, above the button that removes these settings: how many books or feed items have a voice, speed, or pitch of their own, and so don't follow the feed's, the folder's, or the list's. %@ is the count, such as "12 episodes" or "1 book".
        InterfaceText.line("playbackScope.keepTheirOwn", "With settings of their own: \(count)")
    }

    /// The button that removes them, which asks first.
    static var removeTitle: String {
        // Translators: Button in Feed Settings, Folder Settings, and the Reading List's settings, under the line that counts the books or items with a voice, speed, or pitch of their own. It asks before it removes them.
        InterfaceText.line("playbackScope.removeTitle", "Remove Their Own Settings…")
    }

    /// The question's title.
    static var removeQuestion: String {
        // Translators: Title of the question asked before books or feed items lose the voice, speed, and pitch each keeps of its own.
        InterfaceText.line("playbackScope.removeQuestion", "Remove their own settings?")
    }

    /// The question's message.
    static func removeMessage(_ count: String) -> String {
        // Translators: Message of the question asked before books or feed items lose the voice, speed, and pitch each keeps of its own. %@ is how many, such as "12 episodes" or "1 book".
        InterfaceText.line("playbackScope.removeMessage", "This removes the voice, speed, and pitch kept for each alone, so they follow the settings here: \(count). You can't undo it.")
    }

    /// The question's button that removes them.
    static var removeConfirmation: String {
        // Translators: Button of the question about the voice, speed, and pitch that books or feed items keep of their own: removes them.
        InterfaceText.line("common.remove", "Remove")
    }

    /// Said once they are removed.
    static func removed(_ count: String) -> String {
        // Translators: Announcement after books or feed items lost the voice, speed, and pitch each kept of its own. %@ is how many, such as "12 episodes" or "1 book".
        InterfaceText.line("playbackScope.removed", "Own settings removed: \(count)")
    }
}
