import XCTest
@testable import TextMouth

/// The phone edits the same folder the open reader consults at the end
/// of a book. Run against both apps, without loading or playing any file.
@MainActor
final class PhoneFolderSettingsTests: XCTestCase {
    /// A folder choice made after opening the reader beats the global setting.
    /// The nearest finished book only takes the hand-over when skipping is off.
    func testFolderChoicesReachTheHandOver() {
        // Each real finish records a book. Leave the hosted test library's
        // statistics as they were before these five finishes.
        let statistics = ReadingStatsService.shared
        let saved = statistics.stats
        defer {
            statistics.stats = saved
            statistics.save()
        }
        checkEnd(.playBookAbove, skip: true, expected: "First")
        checkEnd(.playBookAbove, skip: false, expected: "Second")
        checkEnd(.playBookBelow, skip: true, expected: "Fourth")
        checkEnd(.stop, skip: true, expected: nil)
        checkEnd(nil, skip: true, expected: "Fourth")
    }

    /// Finish the third book in manual order. Use a private global setting
    /// opposed to the chosen action and preserve the window set on the Mac.
    private func checkEnd(_ choice: ReadingList.Continuation?, skip: Bool, expected: String?) {
        // Seed the private store directly. The settings setter would also
        // mirror the value to the host's shared configuration.
        let defaults = makeSandboxedPreferences("PhoneFolderSettings")
        let global: EndOfBookBehavior = choice == .stop || choice == nil ? .continueNext : .stop
        defaults.set(global.rawValue, forKey: SettingsPolicy.endOfBookBehavior.key)
        let settings = SettingsViewModel(initializeServices: false, userDefaults: defaults)

        var folder = BookFolder(name: "Lectures")
        folder.listeningOptions = ListeningOptions(
            continuation: choice == .stop ? .playBookAbove : .stop, nextBookWindow: .newWindow
        )
        let current = PhoneLibraryFixture.book("Third", in: folder.fullPath, order: 3)
        let library = PhoneLibraryFixture.model(books: [
            PhoneLibraryFixture.book("First", in: folder.fullPath, order: 1),
            PhoneLibraryFixture.book("Second", in: folder.fullPath, percent: 100, order: 2),
            current,
            PhoneLibraryFixture.book("Fourth", in: folder.fullPath, order: 4),
        ], folders: [folder])
        // A stopped reader on a private notification center. No session
        // listens to it and it has no loaded content to play.
        func makeReader() -> ReaderViewModel {
            ReaderViewModel(
                book: current, libraryViewModel: library, settingsViewModel: settings,
                notificationCenter: NotificationCenter()
            )
        }
        let reader = makeReader()
        // Inspect the pending request synchronously and cancel it before
        // the main queue can ask for another reader.
        defer {
            reader.cancelPendingMoves()
            reader.close()
        }
        let model = FolderSettingsModel(
            folderID: folder.id, library: library, feedFolders: .following(library.feeds),
            wordsPerMinute: 200, defaultAudioSpeed: AudioSpeed.normal, defaults: defaults
        )
        model.continuation = choice
        model.skipsFinished = skip
        XCTAssertEqual(model.nextBookWindow, .newWindow)
        XCTAssertEqual(model.globalEndOfBookBehavior, global)
        XCTAssertEqual(settings.endOfBookBehavior, global)
        reader.handleEndOfBook()
        XCTAssertEqual(reader.nextBookHandOver?.nextBookTitle, expected)
        XCTAssertEqual(reader.hasFinishedBook, expected == nil)
    }
}
