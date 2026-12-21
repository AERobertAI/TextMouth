import Foundation
import XCTest
@testable import TextMouth

// MARK: - A Config Service of a Test's Own
//
// Built into the Mac's tests and the iPhone's alike, as the maker of feed
// engines is (`FeedEngineTestSupport.swift`), so a test of either app leaves
// no save waiting.

extension XCTestCase {
    /// A config service on `fileURL` of the test's own, whose waiting save is
    /// dropped as the test ends. Every config service a test makes besides
    /// the shared one comes from here (`ConfigTestWorldTeardownTests` checks
    /// the test sources): a settings change asks its service for a save that
    /// waits a moment for more changes (`ConfigService.scheduleSave()`; a
    /// reader opening saves through `ConfigService.shared` instead, which
    /// `ConfigSaveFlush` writes as each test ends), the
    /// folders the test made are deleted as it ends, and a save still
    /// waiting then fired after them, failed with "The folder "config.json"
    /// doesn't exist", and had its failure announced into whichever test
    /// ran next (`ReaderCloudDownloadTests`, Q-flake). The parameters are
    /// the service's own.
    @MainActor
    func makeConfigService(
        fileURL: URL,
        fileOperations: ConfigService.FileOperations = .system,
        coalescingDelay: Duration = .milliseconds(200),
        saveDelay: Duration = ConfigService.defaultSaveDelay
    ) -> ConfigService {
        let service = ConfigService(
            fileURL: fileURL,
            fileOperations: fileOperations,
            coalescingDelay: coalescingDelay,
            saveDelay: saveDelay
        )
        // Teardown blocks run last registered first. The service needs its
        // file's URL, so the folder that holds it was made, and its removal
        // registered, before this block: this one runs first, and the save
        // is dropped while nothing has been deleted. (Dropping it needs no
        // folder, so one made some other way is no harm either, as long as
        // the block runs before the next test starts.)
        addTeardownBlock { service._dropScheduledSaveForTesting() }
        return service
    }
}
