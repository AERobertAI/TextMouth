import Combine
import SwiftUI
import TextMouthBase

extension EndOfBookBehavior {
    /// Both sheets read the preference synchronously. Invalidate an open
    /// sheet when that particular preference changes, even when no folder
    /// or feed was edited. Defaults can post on a background queue.
    @MainActor
    static func globalChanges(in defaults: UserDefaults) -> AnyPublisher<EndOfBookBehavior, Never> {
        let rule = SettingsPolicy.endOfBookBehavior
        return NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .receive(on: DispatchQueue.main)
            .map { _ in rule.storedValue(in: defaults) }
            .prepend(rule.storedValue(in: defaults))
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
}

/// The model of the Folder Settings sheet (FR19): one plain folder of the
/// library, its facts, and its two listening options. Nothing is kept here:
/// every value is read from the library each time, so a rename or a choice
/// made in another window shows, and every choice is saved through the
/// library at once, which stores nothing for the standard choices.
@MainActor
final class FolderSettingsModel: ObservableObject, Identifiable {
    /// The folder shown.
    let folderID: UUID
    /// The library holding the folder.
    let library: LibraryViewModel
    /// Which feeds have their folders inside the folder, for its facts.
    let feedFolders: LibraryFeedFolders
    /// The reading speed its time remaining is worked out at.
    let wordsPerMinute: Double
    /// The speed an audiobook with none of its own plays at, which its time
    /// remaining is worked out at (FU33).
    let defaultAudioSpeed: Double
    /// The preferences the global settings are read from: "When book ends",
    /// and the voice, speed, and pitch (FR23).
    let defaults: UserDefaults
    /// Publish changes for SwiftUI. Direct callers still read defaults
    /// synchronously, including before the main queue receives the change.
    @Published private var lastPublishedEnd: EndOfBookBehavior = .stop

    /// Folder Settings for the folder `folderID` of `library`.
    init(
        folderID: UUID,
        library: LibraryViewModel,
        feedFolders: LibraryFeedFolders,
        wordsPerMinute: Double,
        defaultAudioSpeed: Double,
        defaults: UserDefaults = .standard
    ) {
        self.folderID = folderID
        self.library = library
        self.feedFolders = feedFolders
        self.wordsPerMinute = wordsPerMinute
        self.defaultAudioSpeed = defaultAudioSpeed
        self.defaults = defaults
        EndOfBookBehavior.globalChanges(in: defaults).assign(to: &$lastPublishedEnd)
    }

    /// The folder as the library holds it now, so a rename shows; nil once
    /// it is gone.
    var folder: BookFolder? {
        library.library.folders.first { $0.id == folderID }
    }

    /// The folder's facts as Speak Info gathers them; nil once it is gone.
    var facts: FolderInfoFacts? {
        folder.map {
            FolderInfoFacts(
                $0, library: library, feedFolders: feedFolders,
                wordsPerMinute: wordsPerMinute, defaultAudioSpeed: defaultAudioSpeed
            )
        }
    }

    /// The folder's options as they are saved: the standard ones for a
    /// folder with none of its own.
    private var options: ListeningOptions {
        library.listeningOptions(ofFolder: folderID) ?? .standard
    }

    /// What happens when a book of the folder ends; nil is "Use the global
    /// setting". A choice is saved at once.
    var continuation: ReadingList.Continuation? {
        get { options.continuation }
        set {
            var changed = options
            changed.continuation = newValue
            library.setListeningOptions(changed, ofFolder: folderID)
        }
    }

    /// Whether listening passes over the folder's finished books when it
    /// goes on to another. A choice is saved at once.
    var skipsFinished: Bool {
        get { options.skipsFinished }
        set {
            var changed = options
            changed.skipsFinished = newValue
            library.setListeningOptions(changed, ofFolder: folderID)
        }
    }

    /// Where the next book opens when listening goes on from one of the
    /// folder's books to another; nil is "Use the global setting" (0.2.5).
    /// A choice is saved at once.
    var nextBookWindow: NextBookWindow? {
        get { options.nextBookWindow }
        set {
            var changed = options
            changed.nextBookWindow = newValue
            library.setListeningOptions(changed, ofFolder: folderID)
        }
    }

    /// The global "Open the next book in" setting, which "Use the global
    /// setting" follows and names.
    var globalNextBookWindow: NextBookWindow {
        SettingsPolicy.nextBookWindow.storedValue(in: defaults)
    }

    /// The global "When book ends" setting, which "Use the global setting"
    /// follows and names.
    var globalEndOfBookBehavior: EndOfBookBehavior {
        SettingsPolicy.endOfBookBehavior.storedValue(in: defaults)
    }

    /// Whether listening would go on from one of the folder's books to
    /// another, which is when the choice of window can matter.
    var continuesToAnotherBook: Bool {
        options.goesOn(under: globalEndOfBookBehavior)
    }
}

/// The Folder Settings sheet (FR19): the folder's name as its heading, its
/// facts as read-only labelled values, the two listening options, the voice,
/// speed, and pitch its books can have of their own (FR23), and Done.
///
/// Each fact is one element to VoiceOver ("Books, 12 books, 3 unopened")
/// and plain text to a braille display. The pop-up button and the checkbox
/// are built as the Reading List's options bar builds its, so the keyboard
/// and VoiceOver reach them as they reach any other. Return and Escape both
/// press Done: nothing in the sheet takes typing, and every choice is
/// already saved.
struct FolderSettingsSheet: View {
    /// The folder shown.
    @ObservedObject var model: FolderSettingsModel
    /// The library, observed so a rename or a choice from another window
    /// shows.
    @ObservedObject private var library: LibraryViewModel
    /// The feeds' folders, observed so the count of feeds follows.
    @ObservedObject private var feedFolders: LibraryFeedFolders
    /// Closes the sheet.
    let onDone: () -> Void

    /// The sheet for `model`; `onDone` closes it.
    init(model: FolderSettingsModel, onDone: @escaping () -> Void) {
        _model = ObservedObject(wrappedValue: model)
        _library = ObservedObject(wrappedValue: model.library)
        _feedFolders = ObservedObject(wrappedValue: model.feedFolders)
        self.onDone = onDone
    }

    /// What the folder's items are called: books.
    private let noun = ListeningOptionsWording.Noun.book

    var body: some View {
        PlaceSettingsFrame(title: FolderSettingsWording.title, heading: model.folder?.name, onDone: onDone) {
            if let folder = model.folder, let facts = model.facts {
                ForEach(FolderSettingsWording.facts(of: facts, parentPath: folder.parentPath), id: \.label) { fact in
                    FeedInfoValue(label: fact.label, value: fact.value)
                }
                Divider()
                listeningOptions
                PlaybackScopeControls(place: .folder(folder.id), library: library, defaults: model.defaults)
            } else {
                Text(FolderSettingsWording.folderGone)
            }
        }
    }

    /// The "Listening" heading and the two options, each saved as it is
    /// chosen.
    private var listeningOptions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(FolderSettingsWording.listeningHeading)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            let label = ListeningOptionsWording.continuationLabel(noun)
            let hint = ListeningOptionsWording.continuationHint(noun)
            // The label is spoken from the control itself, as in the
            // Reading List's options bar: a pop-up button takes no label
            // from the picker's title.
            Picker(label, selection: Binding(
                get: { model.continuation },
                set: { model.continuation = $0 }
            )) {
                ForEach(ListeningOptions.continuationChoices, id: \.self) { choice in
                    Text(ListeningOptionsWording.continuationTitle(choice, noun: noun, global: model.globalEndOfBookBehavior))
                        .tag(choice)
                }
            }
            .pickerStyle(.menu)
            .fixedSize()
            .help(hint)
            .accessibilityLabel(label)
            .accessibilityHint(hint)

            // Where the next book opens (0.2.5), dimmed while listening does
            // not go on from one book to another.
            NextBookWindowPicker(
                noun: noun,
                selection: Binding(get: { model.nextBookWindow }, set: { model.nextBookWindow = $0 }),
                global: model.globalNextBookWindow,
                isAvailable: model.continuesToAnotherBook
            )

            let skipLabel = ListeningOptionsWording.skipFinishedLabel(noun)
            let skipHint = ListeningOptionsWording.skipFinishedHint(noun)
            Toggle(skipLabel, isOn: Binding(
                get: { model.skipsFinished },
                set: { model.skipsFinished = $0 }
            ))
            .checkboxToggleStyle()
            .help(skipHint)
            .accessibilityLabel(skipLabel)
            .accessibilityHint(skipHint)
        }
    }
}

/// The Reading List Settings sheet on the Mac (FR23): the voice, speed, and
/// pitch that the books opened from the list are read with, and Done. What a
/// book does when it ends stands above the list itself
/// (`ReadingListOptionsBar`); the iPhone has both in Reading List Options.
struct ReadingListSettingsSheet: View {
    /// The library whose Reading List it is.
    let library: LibraryViewModel
    /// The preferences the global settings are read from.
    var defaults = TextMouthRuntime.current.preferences
    /// Closes the sheet.
    let onDone: () -> Void

    var body: some View {
        let title = LibraryFolderSettingsWording.readingListButtonTitle
        PlaceSettingsFrame(title: title, heading: title, onDone: onDone) {
            PlaybackScopeControls(place: .readingList, library: library, defaults: defaults)
        }
    }
}

/// What Folder Settings and Reading List Settings are drawn in on the Mac: the
/// heading, the settings, and Done. Return and Escape both press Done: nothing
/// in these sheets takes typing, and every choice is already saved.
struct PlaceSettingsFrame<Content: View>: View {
    /// The sheet's title.
    let title: String
    /// What the settings are of, said as a heading; nil once that is gone.
    let heading: String?
    /// Closes the sheet.
    let onDone: () -> Void
    /// The settings.
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let heading {
                Text(heading)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            // A fixed frame with a scrolling body: a sheet that outgrows its
            // window would crash a hosted test.
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                // Return presses Done; Escape reaches it through the key
                // equivalent below, since a button carries one shortcut.
                Button(FolderSettingsWording.done, action: onDone)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 480, height: 420)
        .navigationTitle(title)
        .background(SilentKeyEquivalent(key: .escape, action: onDone))
    }
}
