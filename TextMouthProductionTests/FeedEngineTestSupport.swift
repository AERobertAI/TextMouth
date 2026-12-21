import Foundation
import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

// MARK: - A Feed Engine of a Test's Own
//
// Built into the Mac's tests and the iPhone's alike, so a test of either app
// makes its engine the same way: one that is never left writing once the
// test's folders are gone.

extension XCTestCase {
    /// A feed engine on `environment`, not started. When the test ends it is
    /// stopped, and every write it asked for lands, before the folders that
    /// the test made earlier go: teardown blocks run last in, first out.
    ///
    /// `FeedTestWorldTeardownTests` refuses an engine made any other way. One
    /// whose teardown only stopped it left its last record write to fail once
    /// the sandbox was gone, and the failure was announced into a later test.
    @MainActor
    func makeFeedEngine(on environment: FeedEnvironment) -> FeedCenter {
        let made = FeedCenter(environment: environment)
        addTeardownBlock { await made.finishForTest() }
        return made
    }
}

extension FeedCenter {
    /// Stops this engine and waits for every write it asked for so far: its
    /// records, and the store's hearing of how each went
    /// (`FeedStore.flush()`); its fetch details, whose writes make their
    /// folder again when it is gone; and every statistics save, whose
    /// failure the app's failure center announces.
    ///
    /// Its download work stops first, as quitting stops it, and its own
    /// work, a sweep or a pass of the newest-N rule, is let end, as is any
    /// refresh under way, whose merge writes the record, so no write any of
    /// them asks for lands once the flush is done, as a stray save once did
    /// for a test ending with work in flight (feed review item 22). A
    /// refresh leaves `refreshingFeedIDs` only once its merge is in the
    /// store, so the flush that follows lands it. The wait gives up after
    /// 15 seconds, so a teardown never hangs.
    func finishForTest() async {
        stop()
        await downloads.stopForQuit()
        let deadline = Date().addingTimeInterval(15)
        while isSweeping || downloads.current != nil || !refreshingFeedIDs.isEmpty,
              Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        await store.flush()
        await fetchStates.flush()
        ReadingStatsService.waitForQueuedSaves()
    }
}
