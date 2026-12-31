import Combine
import Foundation

/// Follows which feeds, folders, and reading list have a voice, speed, and
/// pitch of their own (FR23), and publishes only when that changes: never for
/// a reading position, a download, or a refresh, which change the library and
/// the feeds many times a minute. Every open reader follows `places`.
@MainActor
final class PlaybackScopes: ObservableObject {
    /// The places with settings of their own, as the library and the feeds
    /// have them now.
    @Published private(set) var places = PlaybackPlaces.none

    /// Which folder is which feed's, followed as the lists follow it.
    private let feedFolders: LibraryFeedFolders
    /// Where the device keeps `keptFeeds`.
    private let preferences: UserDefaults
    /// What the device keeps of the feeds, which counts until their records
    /// are read (`PlaybackFeedPlaces`).
    private var keptFeeds: PlaybackFeedPlaces?
    /// Hears the library and the feeds change, and tells of the places.
    private var subscriptions = Set<AnyCancellable>()

    /// What counts here of the library.
    private struct Arrangement: Equatable {
        let folders: [BookFolder]
        let readingList: PlaybackScope?
    }

    /// Follows `library` and its feeds from now on.
    init(library: LibraryViewModel) {
        feedFolders = .following(library.feeds)
        preferences = library.feeds.environment.preferences
        keptFeeds = PlaybackFeedPlaces.preference.read(from: preferences)
        // Each publisher sends its new value before it is stored, so the
        // places are made from the values sent.
        let arrangement = library.libraryPublisher
            .map { Arrangement(folders: $0.folders, readingList: $0.readingList.playbackScope) }
            .removeDuplicates()
        let store = library.feeds.store
        let feeds = store.$records
            .map { $0.mapValues { PlaybackPlaces.FeedPlace($0.feed) } }
            .removeDuplicates()
            .combineLatest(feedFolders.$feedIDsByFolderID.removeDuplicates()) {
                PlaybackFeedPlaces(feeds: $0, idsByFolderID: $1)
            }
        arrangement
            .combineLatest(feeds, store.$hasLoaded)
            .sink { [weak self, weak store] arrangement, feeds, hasLoaded in
                self?.follow(arrangement, feeds: feeds, areAllRead: hasLoaded && store?.readIsComplete == true)
            }
            .store(in: &subscriptions)
        // The Library shows times left at these speeds (`PlaybackPlaces
        // .speeds`), so it redraws when a feed's alone change, which is no
        // change of the library's own.
        $places.dropFirst()
            .sink { [weak library] _ in library?.objectWillChange.send() }
            .store(in: &subscriptions)
    }

    /// Makes the places of a library arranged so, and keeps what they take of
    /// the feeds for the next launch, while there are any places.
    /// - Parameter areAllRead: Whether every feed's record has been read. Until
    ///   then a feed whose record hasn't counts as the device kept it.
    private func follow(_ arrangement: Arrangement, feeds: PlaybackFeedPlaces, areAllRead: Bool) {
        let feeds = areAllRead ? feeds : keptFeeds.map(feeds.adding) ?? feeds
        let now = PlaybackPlaces(
            folders: arrangement.folders, feeds: feeds.feeds,
            feedIDsByFolderID: feeds.idsByFolderID, readingList: arrangement.readingList
        )
        if places != now { places = now }
        let kept = now.isEmpty ? nil : feeds
        guard areAllRead, kept != keptFeeds else { return }
        keptFeeds = kept
        PlaybackFeedPlaces.preference.write(kept, to: preferences)
    }
}

/// The voice, speed, and pitch that a feed, a folder, or the Reading List has
/// of its own (FR23): one way to read them and one to save them, whichever
/// record keeps them.
extension LibraryViewModel {
    /// The settings `place` has of its own; nil while they are switched off,
    /// or when there is no such place.
    func playbackScope(of place: PlaybackPlace) -> PlaybackScope? {
        switch place {
        case .readingList: library.readingList.playbackScope
        case .feed(let feedID): feeds.store.record(of: feedID)?.feed.playbackScope
        case .folder(let folderID): library.folders.first { $0.id == folderID }?.playbackScope
        }
    }

    /// Gives `place` settings of its own, or none when `scope` is nil or off,
    /// and saves them once; what it already has changes and saves nothing.
    func setPlaybackScope(_ scope: PlaybackScope?, of place: PlaybackPlace) {
        switch place {
        case .readingList:
            setReadingListPlaybackScope(scope)
        case .feed(let feedID):
            feeds.setPlaybackScope(scope, of: feedID)
        case .folder(let folderID):
            guard let index = library.folders.firstIndex(where: { $0.id == folderID }),
                  library.folders[index].playbackScope != scope?.stored else { return }
            library.folders[index].playbackScope = scope?.stored
            save()
        }
    }

    /// The places around `place` whose settings of `kind` count where it
    /// chooses nothing, nearest first. The Reading List lies in none: a book
    /// opened from it follows its own folder or feed there.
    func playbackLayers(outside place: PlaybackPlace, for kind: PlaybackKind) -> [PlaybackLayer] {
        let folderID: UUID? = switch place {
        case .readingList: nil
        case .feed(let feedID): feeds.store.record(of: feedID)?.feed.folderID
        case .folder(let folderID): folderID
        }
        guard let folderID, let folder = library.folders.first(where: { $0.id == folderID }) else { return [] }
        return playbackScopes.places.layers(inFolderAt: folder.parentPath, for: kind)
    }

    // MARK: Books With Settings of Their Own

    /// The books in `place` that keep a voice, speed, or pitch of their own,
    /// and so don't follow the place's: only those of a kind it has settings
    /// switched on for.
    func booksKeepingTheirOwn(in place: PlaybackPlace) -> [Book] {
        let places = playbackScopes.places
        let isReadingList = place == .readingList
        return (isReadingList ? readingListBooks : library.books).filter { book in
            // The quick question first: few books keep any.
            book.keepsOwnPlayback
                && places.layers(around: book, fromReadingList: isReadingList).contains { $0.place == place }
        }
    }

    /// Takes the voice, speed, and pitch each of the books `bookIDs` keeps of
    /// its own from it, so that it follows the places around it, in the
    /// readers that have it open too, and saves the library once.
    /// - Returns: The books that had any.
    func removeOwnPlayback(ofBooks bookIDs: Set<UUID>) -> [Book] {
        var changed = library
        var followers: [Book] = []
        for index in changed.books.indices where bookIDs.contains(changed.books[index].id) {
            guard changed.books[index].keepsOwnPlayback else { continue }
            changed.books[index].clearLocalVoiceSettings()
            followers.append(changed.books[index])
        }
        guard !followers.isEmpty else { return [] }
        library = changed
        save()
        for book in followers {
            LibraryPersistenceService.saveBookInfo(for: book)
            bookUpdates.ownPlaybackRemoved(bookID: book.id)
        }
        return followers
    }
}
