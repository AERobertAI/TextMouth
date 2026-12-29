import XCTest
@testable import TextMouth

/// A test's config saves are over before its folders go (Q-flake).
///
/// A settings change asks its `ConfigService` for a save that waits 250
/// milliseconds for more changes (`scheduleSave()`). A test that ended inside
/// that wait deleted its folders first, so the save fired after them, failed
/// with "The folder "config.json" doesn't exist", and the failure center
/// announced "Settings could not be saved" into whichever test was running
/// then: `ReaderCloudDownloadTests` on a subset's runs, as the feed tests'
/// last writes were once heard in `LibraryFeedMoveToFolderTests`.
///
/// The fix is in the tests: every config service a test makes comes from
/// `makeConfigService(fileURL:)`, whose teardown drops the save still
/// waiting (`ConfigService._dropScheduledSaveForTesting()`), and these tests check
/// that, and that the sources keep to it. The app stays as it was: a config
/// folder that is missing there is a failure the user must hear, and one
/// test here pins that.
@MainActor
final class ConfigTestWorldTeardownTests: XCTestCase {

    // MARK: - Dropping a waiting save

    /// A waiting save that is dropped never writes: the file is not made, no
    /// failure is reported, and the service has nothing waiting. A save
    /// asked for afterwards still works.
    func testADroppedSaveNeverWrites() throws {
        // A clean shared center, and cleaned again as the test ends, so the
        // checks see only this test's own file and no other test's failure.
        let center = cleanSharedFailureCenter()
        let file = try makeConfigFileURL()
        let service = makeConfigService(fileURL: file, saveDelay: .milliseconds(50))
        service.config.wordsPerMinute = 321
        service.scheduleSave()
        XCTAssertTrue(service.hasScheduledSave)

        service._dropScheduledSaveForTesting()
        XCTAssertFalse(service.hasScheduledSave)
        spinMainRunLoop(for: 0.4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "a dropped save wrote the file")
        XCTAssertEqual(center.outstandingFailures().filter { $0.path == file.path }.map(\.subject), [])

        // Dropping when nothing waits changes nothing.
        service._dropScheduledSaveForTesting()
        service.scheduleSave()
        XCTAssertTrue(eventually(within: 5) { FileManager.default.fileExists(atPath: file.path) }, "a later save never wrote")
        XCTAssertEqual(try ConfigService.decode(Data(contentsOf: file)).wordsPerMinute, 321)
    }

    /// In the app a config folder that is missing as a save fires is a real
    /// failure, reported for the user to hear and retry; only the test's own
    /// teardown drops a save. The failure is reported and announced, and the
    /// shared center is cleaned as the test ends, so no other test hears it.
    func testASaveWhoseFolderIsGoneIsStillAFailureTheUserHears() throws {
        let center = cleanSharedFailureCenter()
        let announced = VoiceOverAnnouncer.recordedAnnouncements.count
        let file = try makeConfigFileURL()
        let service = makeConfigService(fileURL: file, saveDelay: .milliseconds(50))
        service.config.wordsPerMinute = 322
        service.scheduleSave()
        try FileManager.default.removeItem(at: file.deletingLastPathComponent())

        XCTAssertTrue(
            eventually(within: 5) { center.outstandingFailures().contains { $0.path == file.path && $0.subject == .configuration } },
            "the save into a missing folder was not reported"
        )
        XCTAssertTrue(
            eventually(within: 5) {
                VoiceOverAnnouncer.recordedAnnouncements.dropFirst(announced).contains {
                    $0.message.contains("Settings could not be saved")
                }
            },
            "the user was not told the settings could not be saved"
        )
    }

    // MARK: - The Helper's Teardown

    /// The helper's teardown drops the save a test leaves waiting. This test
    /// registers its check first, so it runs after the helper's own teardown
    /// block (blocks run last registered first): once the test is over, the
    /// service has no save left to fire after the test's folders are gone.
    func testTheHelpersTeardownDropsASaveLeftWaiting() throws {
        let made = MadeService()
        addTeardownBlock {
            XCTAssertEqual(made.service?.hasScheduledSave, false, "the helper's teardown left a save waiting")
        }
        let service = makeConfigService(fileURL: try makeConfigFileURL())
        made.service = service
        service.config.wordsPerMinute = 333
        service.scheduleSave()
        XCTAssertTrue(service.hasScheduledSave, "the test has no save waiting to be dropped")
    }

    /// The same end with a service made by hand, as tests made them before
    /// the helper, leaves its save waiting past the teardown: it would fire
    /// after the folders were deleted. This keeps the test above honest,
    /// since it shows that without the helper's block the check finds a save
    /// waiting. The save is dropped afterwards, so it fires nowhere.
    func testAServiceMadeByHandLeavesItsSaveWaitingPastTheTeardown() throws {
        let made = MadeService()
        // Registered first, so it runs last: it drops what the check found.
        addTeardownBlock { made.service?._dropScheduledSaveForTesting() }
        addTeardownBlock {
            XCTAssertEqual(made.service?.hasScheduledSave, true, "a service made by hand had no save waiting")
        }
        // Made by hand, as the guard below forbids everywhere else.
        let service = ConfigService(fileURL: try makeConfigFileURL())
        made.service = service
        service.config.wordsPerMinute = 333
        service.scheduleSave()
        XCTAssertTrue(service.hasScheduledSave)
    }

    /// The service a test made, held where a teardown block registered
    /// before the service existed can look at it.
    @MainActor
    private final class MadeService {
        var service: ConfigService?
    }
}
