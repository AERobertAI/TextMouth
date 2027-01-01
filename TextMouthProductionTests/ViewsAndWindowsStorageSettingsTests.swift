import AppKit
import SwiftUI
import XCTest
@testable import TextMouth

/// The Storage settings pane observes the library, so it draws again for
/// every change to it, once a second while a book played. Its Status line
/// asked the disk whether the data directory exists twice at each of those
/// draws, on the main thread, which a network or unplugged volume can hold
/// up. The pane now checks off the main thread when it appears and when the
/// answer can have changed, and draws the answer it got (PERF32).
@MainActor
final class ViewsAndWindowsStorageSettingsTests: XCTestCase {

    /// The pane checks the data directory once as it appears, off the main
    /// thread, and not again for changes to the library, which it still
    /// draws.
    func testDataDirectoryIsCheckedOffTheMainThreadOnlyWhenItCanHaveChanged() throws {
        let checks = DirectoryCheckRecorder()
        let savedCheck = StorageSettingsView.directoryCheck
        StorageSettingsView.directoryCheck = { path in
            checks.record(path, onMainThread: Thread.isMainThread)
            return true
        }
        defer { StorageSettingsView.directoryCheck = savedCheck }
        let model = LibraryViewModel(initializeServices: false)
        model.library = ViewsAndWindowsFixtures.shapedLibrary(bookCount: 30, manualCount: 10)
        let changing = try XCTUnwrap(model.library.books.first?.id)
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false)
        // A Form must not keep growing to match its hosting window.
        let size = NSSize(width: 600, height: 1_400)
        let hosted = hostOffscreen(
            StorageSettingsView().environmentObject(model).environmentObject(settings)
                .frame(width: size.width, height: size.height),
            size: size
        )
        defer { takeDown(hosted.window) }

        XCTAssertTrue(waitUntil { checks.count == 1 }, "The pane never checked the data directory")
        let watched = ["StorageSettingsView"]
        XCTAssertTrue(settleUntilQuiet(hosted.hostingView, watching: watched, longerThan: 0))
        var offset = 1_000

        /// Publish a book change that should draw the pane without checking the directory.
        func changeBook() {
            offset += 1
            ViewsAndWindowsFixtures.move(changing, to: offset, in: model)
        }
        XCTAssertTrue(publishUntilSteady(of: watched, in: hosted.hostingView, isSteady: {
            $0["StorageSettingsView", default: 0] > 0
        }, changeBook))
        let runs = bodyRuns(of: watched, in: hosted.hostingView) { _ in changeBook() }
        // A second directory check, if started by a redraw, runs off the main thread.
        XCTAssertTrue(settleUntilQuiet(hosted.hostingView, watching: watched, longerThan: 0))

        XCTAssertGreaterThan(runs["StorageSettingsView", default: 0], 0, "The pane never drew a change to the library")
        XCTAssertEqual(checks.count, 1, "The pane checked the data directory again for changes to the library")
        XCTAssertEqual(checks.paths, [TextMouthPaths.rootPath])
        XCTAssertFalse(checks.ranOnTheMainThread, "The data directory was checked on the main thread")
    }

    /// The check reports what it finds, from off the main thread.
    func testDirectoryCheckRunsOffTheMainThread() async {
        let checks = DirectoryCheckRecorder()
        let savedCheck = StorageSettingsView.directoryCheck
        StorageSettingsView.directoryCheck = { path in
            checks.record(path, onMainThread: Thread.isMainThread)
            return path == "/present"
        }
        defer { StorageSettingsView.directoryCheck = savedCheck }

        let present = await StorageSettingsView.directoryExists(at: "/present")
        let missing = await StorageSettingsView.directoryExists(at: "/missing")

        XCTAssertTrue(present)
        XCTAssertFalse(missing)
        XCTAssertEqual(checks.paths, ["/present", "/missing"])
        XCTAssertFalse(checks.ranOnTheMainThread)
    }

    /// The Location row's text for VoiceOver keeps the label it had, and adds the line that the row shows under the path.
    func testTheLocationRowSaysWhetherTheFolderIsTheDefaultOne() {
        let path = "/Users/reader/.TextMouth"
        let label = "Data directory: /Users/reader/.TextMouth, "
        XCTAssertEqual(StorageSettingsWording.locationRowLabel(path: path, isCustom: false), label + "Default location")
        XCTAssertEqual(StorageSettingsWording.locationRowLabel(path: path, isCustom: true), label + "Custom location")
    }

    /// In the grouped form that the Settings window draws, an accessibility client finds the Location row's text once, and
    /// neither the path nor the line under it a second time (B502).
    func testTheLocationRowIsReadOnce() throws {
        try TestMachine.skipUnlessGitHubRunner("A label on a whole row of a grouped form can fill the stack (B500)")
        let path = TextMouthPaths.rootPath
        let row = StorageSettingsWording.locationRowLabel(path: path, isCustom: TextMouthPaths.isCustomPath)
        withGroupedPane(showing: LibraryViewModel(initializeServices: false)) { pane in
            let parts = [path, StorageSettingsWording.customLocation, StorageSettingsWording.defaultLocation]
            // The Logs section's line names a folder inside the library's.
            XCTAssertEqual(clientWords(saying: parts, in: pane).filter { !$0.contains(path + "/") }, [row])
        }
    }

    /// While Redo Text Extraction goes on, its progress is one element, the bar, whose label and value follow the work, so
    /// VoiceOver says them as they change. The numbers beside the bar are for the eye (B502).
    func testTheExtractionProgressIsOneBarThatFollowsTheWork() throws {
        try TestMachine.skipUnlessGitHubRunner("A label on a whole row of a grouped form can fill the stack (B500)")
        let library = LibraryViewModel(initializeServices: false)
        library.textExtraction.begin("Test", total: 4)
        withGroupedPane(showing: library) { pane in
            var values: [String] = []
            for done in 1...2 {
                library.textExtraction.advance()
                let line = StorageSettingsWording.extractionProgressLabel(current: done, total: 4)
                XCTAssertTrue(waitUntil { !clientWords(saying: [line], in: pane).isEmpty }, "Nothing says \(line)")
                let bars = clientElements(in: pane).filter { $0.role == "AXProgressIndicator" }
                XCTAssertEqual(bars.map(\.label), [line])
                values += bars.map(\.value)
                // Neither the line of the book before nor the numbers beside the bar.
                let parts = ["Text extraction progress", StorageSettingsWording.extractionProgress(current: done, total: 4)]
                XCTAssertEqual(clientWords(saying: parts, in: pane), [line])
            }
            XCTAssertEqual(Set(values).count, 2, "The bar's value doesn't follow the work: \(values)")
        }
    }

    /// Hosts the pane for `library` in the grouped form, and passes it to `body` once a client finds its Location row.
    private func withGroupedPane(showing library: LibraryViewModel, _ body: (NSView) throws -> Void) rethrows {
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false)
        // A Form must not keep growing to match its hosting window.
        let size = SettingsView.windowSize
        let pane = StorageSettingsView().environmentObject(library).environmentObject(settings)
            .formStyle(.grouped)
            .frame(width: size.width, height: size.height)
        try withHostedView(pane, size: size, until: { host in
            !clientWords(saying: [TextMouthPaths.rootPath], in: host).isEmpty
        }, body)
    }
}

/// Records each data directory check and whether it ran on the main thread.
///
/// `@unchecked Sendable`: its one stored array is read and written only
/// under its lock, from whichever thread a check runs on.
private final class DirectoryCheckRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var checks: [(path: String, onMainThread: Bool)] = []

    /// Notes a check of `path`, and whether it ran on the main thread.
    func record(_ path: String, onMainThread: Bool) {
        lock.withLock { checks.append((path, onMainThread)) }
    }

    /// How many checks ran.
    var count: Int {
        lock.withLock { checks.count }
    }

    /// The paths checked, in order.
    var paths: [String] {
        lock.withLock { checks.map(\.path) }
    }

    /// Whether any check ran on the main thread.
    var ranOnTheMainThread: Bool {
        lock.withLock { checks.contains { $0.onMainThread } }
    }
}
