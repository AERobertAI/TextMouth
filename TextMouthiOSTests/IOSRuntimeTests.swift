import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// `TextMouthRuntime` as only the iPhone app compiles it. Its home is the
/// app's own container, never the home the user database names, which in the
/// simulator is the Mac user's, whose ~/.TextMouth is the Mac app's live
/// library. A process hosting tests, and the debug build launched by a UI test
/// that asks (`PhoneLaunchRequest`), run in a sandbox in the temporary folder.
/// Nothing here reads a library: the tests compare paths, and write only stores of their own.
final class IOSRuntimeTests: XCTestCase {

    /// The temporary folder, as the runtime is given it.
    private let temporary = FileManager.default.temporaryDirectory

    /// This process hosts the tests, so its runtime is a sandbox in the
    /// temporary folder, and so is the library's default place: the tests
    /// never reach the app's own library in its container.
    func testThisHostingProcessRunsInASandbox() {
        let current = TextMouthRuntime.current
        XCTAssertTrue(current.isHostedTest)
        XCTAssertTrue(current.hostsTestBundle)
        XCTAssertTrue(
            current.homeDirectory.standardizedFileURL.path.hasPrefix(temporary.standardizedFileURL.path),
            "\(current.homeDirectory.path) is outside \(temporary.path)"
        )
        XCTAssertTrue(TextMouthPaths.defaultRoot.path.hasPrefix(current.homeDirectory.path))
    }

    // MARK: - The Hosted Tests' Preferences

    /// The store has a plain name, never a path (Q76): the system would read a store named by a path a second time, as the
    /// settings an administrator manages, and an old value of that copy can cover every later write. The name is the
    /// launch's own, and its file lies in the app's container beside the app's real settings, not in them.
    func testTheHostedStoreHasAPlainNameOfItsOwn() throws {
        let current = TextMouthRuntime.current
        let place = try XCTUnwrap(current.preferencesPlace)

        XCTAssertFalse(place.domain.contains("/"), place.domain)
        XCTAssertTrue(place.domain.hasPrefix(current.homeDirectory.lastPathComponent + "."), place.domain)
        XCTAssertFalse(current.preferences === UserDefaults.standard)
        XCTAssertNotEqual(place.domain, Bundle.main.bundleIdentifier)
        XCTAssertEqual(place.file, TextMouthRuntime.containerPreferencesFolder.appendingPathComponent("\(place.domain).plist"))
        // The same holds for the stores that single tests make.
        XCTAssertFalse(SandboxedPreferences("plain-name").place.domain.contains("/"))
    }

    /// What a hosted test writes is in its store and in the file `PreferencesPlace` names, and not in the app's settings;
    /// nothing in it counts as managed by an administrator, which is what Q76's stores did wrongly.
    @MainActor
    func testAWriteStaysInTheHostedStore() throws {
        let store = SandboxedPreferences("stays")
        addTeardownBlock { store.discard() }
        let key = "hostedIsolationProbe-\(UUID().uuidString)"

        store.defaults.set("kept apart", forKey: key)

        XCTAssertEqual(store.defaults.persistentDomain(forName: store.place.domain)?[key] as? String, "kept apart")
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
        XCTAssertNil(TextMouthRuntime.current.preferences.object(forKey: key))
        // The daemon writes the file a moment later, on a busy machine a long one.
        let file = store.place.file.path
        let written = expectation(for: NSPredicate { _, _ in FileManager.default.fileExists(atPath: file) }, evaluatedWith: nil)
        wait(for: [written], timeout: 60)
        XCTAssertFalse(store.defaults.objectIsForced(forKey: key), "the store's own value is read as a managed one")
    }

    /// Two launches have stores of different names, so neither sees what the other wrote.
    func testTwoLaunchesShareNoStore() throws {
        // Counted from this process's own number: with a fixed one, a host that happened to have it would lose its store below.
        let runtimes = [1, 2].map { step in
            TextMouthRuntime.detect(
                environment: [TextMouthRuntime.testConfigurationVariable: "/tmp/Run.xctestconfiguration"],
                processIdentifier: ProcessInfo.processInfo.processIdentifier + step,
                temporaryDirectory: temporary
            )
        }
        let first = try XCTUnwrap(runtimes.first)
        let second = try XCTUnwrap(runtimes.last)
        let domain = try XCTUnwrap(first.preferencesPlace).domain
        let key = "hostedIsolationProbe-\(UUID().uuidString)"
        defer { first.preferences.removePersistentDomain(forName: domain) }

        first.preferences.set("the first launch's", forKey: key)

        XCTAssertNotEqual(domain, second.preferencesPlace?.domain)
        XCTAssertEqual(first.preferences.string(forKey: key), "the first launch's")
        XCTAssertNil(second.preferences.object(forKey: key))
    }

    /// A launch deletes the stores of earlier launches, and nothing else: not its own, not the app's settings, and no file
    /// whose name only looks like a sandbox's.
    func testALaunchDeletesTheStoresOfEarlierLaunches() throws {
        let folder = try makeSandboxDirectory("earlier-launches")
        let left = ["TextMouthTests-41.com.textmouth.TextMouth.hosted-test-41.plist", "TextMouthTests-43.com.textmouth.tests.a.b.plist"]
        let others = [
            "TextMouthTests-42.com.textmouth.TextMouth.hosted-test-42.plist", // this launch's
            "com.textmouth.TextMouth.plist", // the app's settings
            "TextMouthTests-.plist", "TextMouthTests-x1.a.plist", "TextMouthTests-41.a.txt", "MyTextMouthTests-41.a.plist"
        ]
        for name in left + others {
            try Data("values".utf8).write(to: folder.appendingPathComponent(name))
        }

        let deleted = TextMouthRuntime.removePreferencesOfEarlierLaunches(in: folder, currentProcess: 42)

        XCTAssertEqual(deleted.map(\.lastPathComponent).sorted(), left)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), others.sorted())
        // A container that never held a store has no such folder.
        XCTAssertEqual(
            TextMouthRuntime.removePreferencesOfEarlierLaunches(in: folder.appendingPathComponent("none"), currentProcess: 42), []
        )
    }

    // The next two tests read `PhoneLaunchRequest`, which debug builds alone hold.
    #if DEBUG

    /// A UI test's launch that asks runs as a hosted test does: in a sandbox
    /// named for its process, with preferences of its own.
    func testAUITestsLaunchThatAsksRunsInASandbox() {
        let runtime = TextMouthRuntime.detect(
            environment: [PhoneLaunchRequest.sandboxVariable: "1"],
            processIdentifier: 777,
            temporaryDirectory: temporary
        )
        XCTAssertTrue(runtime.isHostedTest)
        XCTAssertFalse(runtime.hostsTestBundle, "The launched app is not a process XCTest runs a bundle in: it keeps its launch language")
        XCTAssertEqual(runtime.homeDirectory.deletingLastPathComponent().standardizedFileURL, temporary.standardizedFileURL)
        XCTAssertTrue(runtime.homeDirectory.lastPathComponent.hasSuffix("777"), runtime.homeDirectory.lastPathComponent)
        XCTAssertEqual(runtime.preferencesPlace?.domain.hasPrefix("TextMouthTests-777."), true)
    }

    /// Without the request, or with any value but "1", the app's home is its
    /// container: on iOS `realHomeDirectory` is Apple's home for the app,
    /// whose path in the simulator and on a phone alike runs through the
    /// app's data container, never the Mac user's home.
    func testWithoutTheRequestTheHomeIsTheAppsContainer() {
        for environment in [[:], [PhoneLaunchRequest.sandboxVariable: "0"]] {
            let runtime = TextMouthRuntime.detect(environment: environment, processIdentifier: 778, temporaryDirectory: temporary)
            XCTAssertFalse(runtime.isHostedTest, "\(environment)")
            XCTAssertEqual(runtime.homeDirectory, TextMouthRuntime.realHomeDirectory)
            XCTAssertTrue(
                runtime.homeDirectory.path.contains("/Containers/Data/Application/"),
                "\(runtime.homeDirectory.path) is not an app's container"
            )
        }
    }

    #endif

    /// The library's default place in a container: Library/Application
    /// Support/.TextMouth, hidden from the Files app and backed up.
    func testTheLibraryLivesInApplicationSupport() {
        let home = URL(fileURLWithPath: "/Containers/Data/Application/0000", isDirectory: true)
        XCTAssertEqual(
            TextMouthPaths.defaultRoot(in: home).path,
            "/Containers/Data/Application/0000/Library/Application Support/.TextMouth"
        )
    }
}
