import Foundation
import TextMouthBase

// PlaybackPlaces.swift: which places' own voice, speed, and pitch count for a
// book, and in what order (FR23). One rule for the readers, the rows' time
// left, the exports, and the sheets.

/// A place that can have a voice, speed, and pitch of its own.
enum PlaybackPlace: Hashable, Sendable {
    /// The Reading List, for the books opened from it.
    case readingList
    /// The feed of this ID, for its items and any other book in its folder.
    case feed(UUID)
    /// The folder of this ID, for the books in it and in the folders inside it.
    case folder(UUID)
}

/// What one place chooses for one kind of playback, as it counts for a book.
struct PlaybackLayer: Equatable, Sendable {
    /// The place.
    let place: PlaybackPlace
    /// The feed's title or the folder's name; empty for the Reading List,
    /// which the wording names itself.
    let name: String
    /// What the place chooses; it may leave any of the three to the next one.
    let choices: PlaybackChoices
}

extension [PlaybackLayer] {
    /// The value of `choice` nearest to the book, and the place it is from;
    /// nil when no place sets it, so the global setting counts.
    func nearest<Value>(_ choice: KeyPath<PlaybackChoices, Value?>) -> (value: Value, layer: PlaybackLayer)? {
        for layer in self {
            if let value = layer.choices[keyPath: choice] { return (value, layer) }
        }
        return nil
    }
}

/// Every place with settings of its own, arranged so that those around a book
/// are found at once: `layers(around:fromReadingList:)`.
///
/// The nearest place counts first, and each of the three values is looked up
/// by itself: the Reading List's for a book opened from it, then the feed's
/// or the folder's that holds the book, then those of the folders above,
/// innermost first. A book's own settings come before all of these, and the
/// global ones after.
struct PlaybackPlaces: Equatable, Sendable {
    /// What counts here of a feed: nothing that a download or a refresh
    /// changes, so neither makes the places anew (`PlaybackScopes`).
    struct FeedPlace: Codable, Equatable, Sendable {
        let title: String
        let folderID: UUID
        let scope: PlaybackScope?

        /// What counts of `feed`.
        init(_ feed: Feed) {
            title = feed.title
            folderID = feed.folderID
            scope = feed.playbackScope
        }
    }

    /// One place that has settings of its own switched on, for either kind.
    private struct Entry: Equatable, Sendable {
        let place: PlaybackPlace
        let name: String
        let scope: PlaybackScope
    }

    /// The Reading List's own, if it has any.
    private var readingList: Entry?
    /// The places around the books directly in each folder, innermost first,
    /// by the folder's path as its row spells it and as folders are compared.
    /// Empty while no feed or folder has settings of its own.
    private var byFolder: [String: [Entry]] = [:]
    /// The places around each feed's items, innermost first, by feed ID.
    private var byFeed: [UUID: [Entry]] = [:]

    /// No place has settings of its own.
    static let none = PlaybackPlaces(folders: [], feeds: [:])

    /// The places of a library with these folders, feeds, and Reading List.
    /// - Parameters:
    ///   - feeds: Every feed, by its ID.
    ///   - feedIDsByFolderID: The feed whose folder each is, as Feed Info and
    ///     the lists have it (`LibraryFeedFolders`). Such a folder's settings
    ///     are its feed's: the listener finds them in Feed Info, and any the
    ///     folder kept from before it held a feed wait until it holds none.
    init(
        folders: [BookFolder],
        feeds: [UUID: FeedPlace],
        feedIDsByFolderID: [UUID: UUID] = [:],
        readingList: PlaybackScope? = nil
    ) {
        if let readingList, readingList.isOn {
            self.readingList = Entry(place: .readingList, name: "", scope: readingList)
        }
        // Most libraries stop here, so the paths below are not even compared.
        guard folders.contains(where: { $0.playbackScope?.isOn == true })
            || feeds.values.contains(where: { $0.scope?.isOn == true }) else { return }

        var aboveByFolderID: [UUID: [Entry]] = [:]
        // A folder's parent comes before it, so its own chain is ready.
        for folder in folders.sortedStably(by: { $0.depth < $1.depth }) {
            let above = chain(ofFolderAt: folder.parentPath) ?? []
            aboveByFolderID[folder.id] = above
            let around: [Entry]
            if let feedID = feedIDsByFolderID[folder.id], let feed = feeds[feedID] {
                around = Self.adding(.feed(feedID), named: feed.title, scope: feed.scope, to: above)
            } else {
                around = Self.adding(.folder(folder.id), named: folder.name, scope: folder.playbackScope, to: above)
            }
            // The first row wins, as it does wherever a path is looked up.
            for path in [folder.fullPath, Self.comparisonKey(for: folder.fullPath)] where byFolder[path] == nil {
                byFolder[path] = around
            }
        }
        // A feed's items follow their own feed, though another shares its folder.
        for (feedID, feed) in feeds {
            let above = aboveByFolderID[feed.folderID] ?? []
            let around = Self.adding(.feed(feedID), named: feed.title, scope: feed.scope, to: above)
            if !around.isEmpty { byFeed[feedID] = around }
        }
    }

    /// `above` with `place` before it, if `place` has settings of its own.
    private static func adding(_ place: PlaybackPlace, named name: String, scope: PlaybackScope?, to above: [Entry]) -> [Entry] {
        guard let scope, scope.isOn else { return above }
        return [Entry(place: place, name: name, scope: scope)] + above
    }

    /// The form in which the library's volume compares `path`.
    private static func comparisonKey(for path: String) -> String {
        FolderPathEquivalence.library.comparisonKey(for: path)
    }

    /// The places around the books directly in the folder at `path`,
    /// innermost first: none for the top of the library, and nil for a path
    /// that is no folder's, while any folder or feed has settings.
    private func chain(ofFolderAt path: String) -> [Entry]? {
        guard !byFolder.isEmpty, !path.isEmpty else { return [] }
        return byFolder[path] ?? byFolder[Self.comparisonKey(for: path)]
    }

    // MARK: - What Counts for a Book

    /// Whether no place has settings of its own, as in most libraries.
    var isEmpty: Bool { readingList == nil && byFolder.isEmpty && byFeed.isEmpty }

    /// The places whose settings count for `book`, nearest first: only those
    /// switched on for the kind of playback it is.
    /// - Parameter fromReadingList: Whether the book is read from the Reading
    ///   List, whose settings then come before its folder's or feed's. A book
    ///   opened any other way follows its folder or feed, on the list or not.
    func layers(around book: Book, fromReadingList: Bool = false) -> [PlaybackLayer] {
        guard !isEmpty else { return [] }
        // An item whose feed's record is gone lies in no place.
        var chain = book.feedLink.map { byFeed[$0.feedID] ?? [] } ?? self.chain(ofFolderAt: book.folderPath) ?? []
        if fromReadingList, let readingList { chain.insert(readingList, at: 0) }
        return Self.layers(of: chain, for: PlaybackKind(of: book))
    }

    /// Whether the folder `book` says it lies in is there to give it settings.
    /// It isn't for a moment while a folder is renamed or moved, when a
    /// reader's copy of its book still has the old path, and never for a
    /// folder whose row this version can't read.
    func hasFolder(of book: Book) -> Bool {
        book.feedLink != nil || chain(ofFolderAt: book.folderPath) != nil
    }

    /// The places whose settings count in the folder at `path`, nearest
    /// first: what a folder or a feed in it follows where it chooses nothing.
    func layers(inFolderAt path: String, for kind: PlaybackKind) -> [PlaybackLayer] {
        Self.layers(of: chain(ofFolderAt: path) ?? [], for: kind)
    }

    /// The speed `book` plays at when it keeps none of its own, from the
    /// nearest place that sets one; nil for the global speed.
    func speed(around book: Book, fromReadingList: Bool = false) -> Double? {
        layers(around: book, fromReadingList: fromReadingList).nearest(\.speed)?.value
    }

    /// The two speeds, in words a minute and as an audio multiple, that the
    /// time left in `book` is figured at where it has none of its own. The
    /// nearest place's stands for both, since it is in the unit of the
    /// book's kind and only that one is used; else they are the global ones
    /// given.
    func speeds(
        around book: Book, fromReadingList: Bool = false, wpm: Double, defaultAudioSpeed: Double
    ) -> (wpm: Double, audio: Double) {
        let speed = self.speed(around: book, fromReadingList: fromReadingList)
        return (speed ?? wpm, speed ?? defaultAudioSpeed)
    }

    /// The entries of `chain` switched on for `kind`, in its order.
    private static func layers(of chain: [Entry], for kind: PlaybackKind) -> [PlaybackLayer] {
        chain.compactMap { entry in
            entry.scope[kind].map { PlaybackLayer(place: entry.place, name: entry.name, choices: $0) }
        }
    }
}

/// What `PlaybackPlaces` takes of the feeds. The device keeps it in its
/// preferences while any place has settings of its own, for what plays before
/// the feeds' records are read: a Play on the lock screen that wakes the
/// iPhone app, or an episode opened as TextMouth opens. Its first words are
/// then at its feed's voice and speed, not at the global ones.
struct PlaybackFeedPlaces: Codable, Equatable, Sendable {
    /// Every feed, by its ID.
    var feeds: [UUID: PlaybackPlaces.FeedPlace]
    /// The feed whose folder each is, by the folder's ID.
    var idsByFolderID: [UUID: UUID]

    /// These with whatever is only in `kept` added.
    func adding(_ kept: PlaybackFeedPlaces) -> PlaybackFeedPlaces {
        PlaybackFeedPlaces(
            feeds: feeds.merging(kept.feeds) { own, _ in own },
            idsByFolderID: idsByFolderID.merging(kept.idsByFolderID) { own, _ in own }
        )
    }

    /// Where the device keeps them; nil while no place has settings.
    static let preference = StoredPreference<PlaybackFeedPlaces?>(
        key: "feedPlaybackPlaces",
        read: { store, key in
            store.data(forKey: key).flatMap { try? JSONDecoder().decode(PlaybackFeedPlaces.self, from: $0) }
        },
        write: { places, store, key in
            // Nil takes the key away.
            let data: Data? = places.flatMap { try? JSONEncoder().encode($0) }
            store.set(data, forKey: key)
        }
    )
}

/// A voice, speed, or pitch the listener chose while the record of the feed
/// it may belong to wasn't read yet: just after TextMouth opened, or while
/// the record is only in the cloud. The book keeps the value meanwhile, so it
/// is saved and heard, and the device keeps this note. Once the record is
/// read, the value goes where it belongs (`PlaybackScopes.settlePending()`).
struct PendingPlaybackChoice: Codable, Equatable, Sendable {
    /// Everything the book kept of its own right after the change. A book
    /// that keeps anything else by then was changed since, and is left alone.
    var choices: PlaybackChoices
    /// Whether the book was being read from the Reading List.
    var fromReadingList: Bool

    /// Where the device keeps the notes, by book ID; none takes the key away.
    static let preference = StoredPreference<[UUID: PendingPlaybackChoice]>(
        key: "pendingPlaybackChoices",
        read: { store, key in
            store.data(forKey: key)
                .flatMap { try? JSONDecoder().decode([UUID: PendingPlaybackChoice].self, from: $0) } ?? [:]
        },
        write: { notes, store, key in
            let data: Data? = notes.isEmpty ? nil : try? JSONEncoder().encode(notes)
            store.set(data, forKey: key)
        }
    )
}
