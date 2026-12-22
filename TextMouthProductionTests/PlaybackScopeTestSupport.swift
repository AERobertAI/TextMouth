import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A library whose folder "Fiction" has settings of its own and holds one
/// book, in a world of readers of the test's own. The global settings are
/// 180 words a minute at pitch 1.2, and 1.2 times speed at pitch 0.9.
@MainActor
struct PlaybackScopeShelf {
    let world: IntegrationWorld
    let place: PlaybackPlace
    let book: Book

    var library: LibraryViewModel { world.library }
    var settings: SettingsViewModel { world.settings }

    init(_ test: XCTestCase, _ format: BookFormat = .txt, scope: PlaybackScope) throws {
        world = try test.makeIntegrationWorld("PlaybackScopeReader")
        world.settings.wordsPerMinute = 180
        world.settings.pitchMultiplier = 1.2
        world.settings.defaultAudioSpeed = 1.2
        world.settings.defaultAudioPitch = 0.9
        var folder = BookFolder(name: "Fiction", parentPath: "")
        folder.playbackScope = scope
        place = .folder(folder.id)
        book = Self.book("First Book", format, in: "Fiction")
        world.library.library = Library(books: [book], folders: [folder])
    }

    /// A book with no file, in the folder at `path`.
    static func book(_ title: String, _ format: BookFormat = .txt, in path: String) -> Book {
        Book(
            title: title, format: format, filePath: "/tmp/\(UUID().uuidString)", md5Hash: UUID().uuidString,
            folderPath: path
        )
    }

    /// Adds a text book to the library, in the folder at `path`.
    func add(_ title: String, in path: String) -> Book {
        let book = Self.book(title, in: path)
        library.library.books.append(book)
        return book
    }

    /// A reader of `added`, or of the shelf's first book as the library
    /// has it now, closed when the test ends.
    func open(_ added: Book? = nil, requests: ReadingListOpenRequests? = nil) -> ReaderViewModel {
        world.openReader(for: added ?? library.library.books[0], readingListRequests: requests)
    }
}
