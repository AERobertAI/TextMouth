import CoreGraphics
import CryptoKit
import Darwin
import XCTest
@testable import TextMouthBase

// MARK: - The Machine's Speed

/// How much longer than on the development Mac a test that times the app may let it take, for the few timing tests
/// that cannot compare the app with itself on the same machine (the cancel tests do, and need no scale).
///
/// The factor is 1 everywhere except on a GitHub runner, whose script (`Scripts/agents/run-on-runner.py`) hands
/// `TEXTMOUTH_TEST_TIME_SCALE` to the test host as `TEST_RUNNER_TEXTMOUTH_TEST_TIME_SCALE`: a limit that holds on this
/// Mac with room to spare, and a virtual machine's slower cores (a hostile index read took 1.35 s there against
/// its limit of 1.0) would otherwise fail a test that checks only that the app does not run away. A value below 1, or one that is
/// not a number, is read as 1, so the scale can only widen a limit, and nothing on the development Mac sets it.
enum TestMachine {
    /// The factor the limits of timing tests are multiplied by. The iPhone's tests run on GitHub alone, and the script that
    /// starts them hands over no factor: they take the one that run-on-runner.py names (`RUNNER_TIME_SCALE`).
    static let timeScale: Double = {
        let given = ProcessInfo.processInfo.environment["TEXTMOUTH_TEST_TIME_SCALE"]
        #if os(macOS)
        return scale(from: given)
        #else
        return scale(from: given ?? "2.5")
        #endif
    }()

    /// The factor `text` (the environment's value, or nil) stands for: the number when it is one of 1 or more, else 1.
    static func scale(from text: String?) -> Double {
        guard let text, let scale = Double(text), scale.isFinite, scale >= 1 else { return 1 }
        return scale
    }

    /// `seconds` as a limit on this machine: the same on the development Mac, longer where the scale says.
    static func allowed(_ seconds: TimeInterval) -> TimeInterval {
        seconds * timeScale
    }

    /// Whether this test host runs on one of GitHub's runners, and not on the user's Mac.
    ///
    /// It keys on `TEXTMOUTH_TEST_TIME_SCALE`, which `Scripts/agents/run-on-runner.py` hands to every test
    /// host it starts, on GitHub's runners only, and which nothing sets on the development Mac. The iPhone
    /// tests share this file and run only on GitHub, so there it is always true.
    static var isGitHubRunner: Bool {
        #if os(macOS)
        return ProcessInfo.processInfo.environment["TEXTMOUTH_TEST_TIME_SCALE"] != nil
        #else
        return true
        #endif
    }

    /// Skips the test that calls it anywhere but on a GitHub runner: the one way every test that may crash
    /// the test host, or a helper process, is kept off the user's Mac.
    ///
    /// A test that raises an Objective-C exception on purpose leaves only the code under test to catch it.
    /// Were that code broken by a later change, the exception would end the host, and macOS would put a
    /// crash report on the user's screen; on a runner the same crash is only a failed run. So such a test
    /// proves its catch on GitHub, and the Mac's suite runs the rest.
    ///
    /// On a runner a line in the log says that the test is one of these: an alert sound in it, as for Escape
    /// at an alert that must not close, is meant, and the user never hears it (`alert_sounds.py`, TL105).
    ///
    /// - Parameter reason: Why the test runs on GitHub only, as the skip says it.
    /// - Throws: `XCTSkip` on the development Mac.
    static func skipUnlessGitHubRunner(_ reason: String) throws {
        guard isGitHubRunner else { throw XCTSkip("\(reason), so it runs on GitHub's runner only") }
        #if os(macOS)
        // Where XCTest writes the lines around it, so that they stay in order
        FileHandle.standardError.write(Data("GITHUB_ONLY_TEST\n".utf8))
        #endif
    }
}

// MARK: - Thread Processor Time

/// Processor time used by the calling thread (`CLOCK_THREAD_CPUTIME_ID`).
///
/// Timing a single-threaded reader on the wall clock fails when a shared Mac
/// pauses or runs another job; this clock advances only while the calling
/// thread runs on a processor. Never use it where a limit guards against
/// waiting (a pipe, a child process, a lock, Cancel, or another thread's
/// work), because a waiting thread spends no processor time.
enum ThreadCPUClock {
    /// Processor time the calling thread has used so far, in nanoseconds,
    /// kept in one place so every test and benchmark reads the same clock.
    static func nanoseconds() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    }

    /// Processor seconds the calling thread spent since `start`, clamped at
    /// zero so an out-of-order reading can never trap a test host.
    static func seconds(since start: UInt64) -> TimeInterval {
        let now = nanoseconds()
        guard now >= start else { return 0 }
        return Double(now - start) / 1_000_000_000
    }

    /// Runs `body` and returns its result alongside the processor seconds the
    /// calling thread spent in it, so a reader's speed test is immune to a
    /// paused machine while still catching a reader that does too much work.
    static func measure<T>(_ body: () throws -> T) rethrows -> (result: T, seconds: TimeInterval) {
        let start = nanoseconds()
        let result = try body()
        return (result, seconds(since: start))
    }
}

// MARK: - The User's Real Account

/// Facts about the real user account running the suite, looked up without
/// `TextMouthRuntime`, so isolation checks never trust the code they check.
enum RealUserAccount {
    /// The account's home directory, from the user database.
    static var homeDirectory: URL {
        let path = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory()
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

/// Fingerprints of the user's real TextMouth preferences, read without
/// writing anything.
///
/// The test host shares its bundle identifier with the developer's own copy
/// of TextMouth, so its persistent preferences domain is the developer's
/// real settings. Each value is fingerprinted by the SHA-256 digest of its
/// binary property list, so two readings are equal exactly when every value
/// is byte-for-byte the same, absent values included.
struct UserPreferenceFingerprint: Equatable, CustomStringConvertible {
    /// The keys TextMouth itself saves outside its settings window: the ones
    /// a test exercising the data directory, sounds, feeds, substitutions,
    /// repeated symbols, window restoration, the sleep timer, shortcuts,
    /// recording, or where the logs are written would change if it reached
    /// the user's preferences.
    static let textMouthKeys = [
        "textMouthDataDirectory",
        "textMouthDataDirectoryBookmark",
        "textMouthLibraryIdentity",
        "textMouthSessionMacID",
        "soundEffectsEnabled",
        "soundEffectsVolume",
        "soundEffectAssignments",
        "feedRefreshAtLaunch",
        "feedRefreshIntervalHours",
        "feedKeepEntries",
        "feedAutoDownload",
        "feedItems",
        "feedNewestCount",
        "feedDeleteDownloadsDaysAfterPlayed",
        "feedRefreshAlert",
        "feedNotifications",
        "substitutionsEnabled",
        "repeatedSymbolStyle",
        "repeatedSymbolThreshold",
        "repeatedSymbolSet",
        "recordingInputDeviceID",
        "recordingAnnouncesLevel",
        "recordingLevelAnnouncementSeconds",
        "recordingOriginalPolicy",
        "recordingOriginalDays",
        "recordingOriginalPolicyOfOlderBooks",
        "NSQuitAlwaysKeepsWindows",
        "sleepTimer.lastUsedDuration",
        "customKeyboardBindings",
        "keyboardShortcutEdits",
        "logLocation",
        "transcriptionLocale",
        "offerTranscriptionAfterImport",
        "brailleTable",
        "brailleGuessesTable",
        "leadingArticles",
        "pictureReading",
        "pictureDescriptionInstructions",
        "namesSpreadsheetColumns",
        "keepsSealedText",
        "showsNarratorInLibraryRows",
        "spreadsheetColumnNamesProgress",
        "bookColumnNamesProgress",
        "readsHeadersAndFooters",
        "readsDocumentComments",
        "readsSlideNumbers",
        "documentReadingProgress"
    ]

    /// Each key's digest, or "absent" when the user has no value for it.
    let digests: [String: String]

    /// Reads `keys` from the persistent domain the developer's app uses.
    init(_ keys: [String] = textMouthKeys) {
        let domain = Bundle.main.bundleIdentifier
            .flatMap { UserDefaults.standard.persistentDomain(forName: $0) } ?? [:]
        var digests: [String: String] = [:]
        for key in keys {
            digests[key] = domain[key].map(Self.digest) ?? "absent"
        }
        self.digests = digests
    }

    /// One line per key, for assertion messages.
    var description: String {
        digests.keys.sorted().map { "\($0): \(digests[$0] ?? "")" }.joined(separator: "\n")
    }

    /// The SHA-256 digest of `value`'s binary property list, in hexadecimal.
    private static func digest(_ value: Any) -> String {
        guard let bytes = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) else {
            return "not a property list"
        }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - The Sandbox

/// This process's sandbox, which stands for the user's home while the
/// hosted tests run.
enum HostedTestSandbox {
    /// The sandbox directory. Stops the run when this process is not
    /// isolated, so no fixture is ever made in the user's real home.
    static var home: URL {
        let runtime = TextMouthRuntime.current
        precondition(runtime.isHostedTest, "This process is not isolated; refusing to use the user's home")
        return runtime.homeDirectory
    }
}

extension XCTestCase {
    /// A new, empty directory inside this process's sandbox, removed when the
    /// test ends. `label` starts its name, for anyone reading the sandbox.
    func makeSandboxDirectory(_ label: String) throws -> URL {
        let directory = HostedTestSandbox.home
            .appendingPathComponent("Scratch", isDirectory: true)
            .appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    /// A PDF of one page that opens with the password "secret", in a sandbox
    /// directory of its own. Core Graphics writes it, on the Mac and the
    /// iPhone alike. Give it `words` for a test that reads the text: an empty
    /// page goes to text recognition, which GitHub's Macs don't have.
    func makeLockedPDF(holding words: String = "") throws -> URL {
        let file = try makeSandboxDirectory("LockedPDF").appendingPathComponent("Sealed.pdf")
        var page = CGRect(x: 0, y: 0, width: 300, height: 300)
        let passwords = [kCGPDFContextUserPassword: "secret", kCGPDFContextOwnerPassword: "owner"] as CFDictionary
        let context = try XCTUnwrap(CGContext(file as CFURL, mediaBox: &page, passwords))
        context.beginPDFPage(nil)
        if !words.isEmpty { PDFFixtures.drawText(words, size: 14, at: CGPoint(x: 20, y: 200), in: context) }
        context.endPDFPage()
        context.closePDF()
        return file
    }
}

// MARK: - Sandboxed Preferences

/// A preferences store for one test, one of this process's sandbox.
///
/// On the Mac, `UserDefaults(suiteName:)` with a plain name keeps its
/// property list in the user's real ~/Library/Preferences, and removing the
/// values afterwards still leaves an empty file there; earlier runs of this
/// suite left thousands. So a test never makes one itself:
/// `TextMouthRuntime.sandboxedPreferences(named:in:)` says where these are
/// kept on each system, and why.
///
/// `@unchecked Sendable` so teardown blocks can discard it: both properties
/// are constants, and `UserDefaults` is documented thread-safe.
struct SandboxedPreferences: @unchecked Sendable {
    /// The store.
    let defaults: UserDefaults
    /// The name the system knows it by, and the property list it is kept in.
    let place: TextMouthRuntime.PreferencesPlace

    /// A new, empty store whose name starts with `label`.
    init(_ label: String) {
        let store = TextMouthRuntime.sandboxedPreferences(
            named: "com.textmouth.tests.\(label).\(UUID().uuidString)",
            in: HostedTestSandbox.home
        )
        defaults = store.defaults
        place = store.place
    }

    /// Removes every value. The emptied property list stays until the sandbox
    /// goes, on the iPhone until the next launch with tests: the preferences
    /// daemon writes the removal itself, later, so deleting the file here
    /// could not keep it gone.
    func discard() {
        defaults.removePersistentDomain(forName: place.domain)
    }
}

extension XCTestCase {
    /// A new, empty sandboxed preferences store for this test, discarded when
    /// the test ends. `label` names it for anyone reading the sandbox.
    func makeSandboxedPreferences(_ label: String) -> UserDefaults {
        let store = SandboxedPreferences(label)
        addTeardownBlock { store.discard() }
        return store.defaults
    }
}

// MARK: - Preserving Preferences

/// The values some keys held in a preferences store at one moment, absent
/// keys included, so they can be put back exactly.
///
/// `@unchecked Sendable` so a teardown block can restore it: it is never
/// mutated after it is made, its values are property list objects, and
/// `UserDefaults` is documented thread-safe.
struct PreferenceSnapshot: @unchecked Sendable {
    /// The store the values came from.
    let store: UserDefaults
    /// Each key with its value then, or nil when it had none.
    let values: [(key: String, value: Any?)]

    /// Records the current values of `keys` in `store`.
    init(_ keys: [String], in store: UserDefaults) {
        self.store = store
        values = keys.map { ($0, store.object(forKey: $0)) }
    }

    /// Puts every recorded key back as it was, removing the ones that were absent.
    func restore() {
        for (key, value) in values {
            if let value {
                store.set(value, forKey: key)
            } else {
                store.removeObject(forKey: key)
            }
        }
    }
}

extension XCTestCase {
    /// Records `keys` in `store` (this process's preferences unless stated)
    /// and puts them back when the test ends.
    ///
    /// The hosted preferences store is shared by every test in the process, so
    /// a test that changes a key in it must leave it as it found it.
    func preservePreferences(_ keys: [String], in store: UserDefaults = TextMouthRuntime.current.preferences) {
        let snapshot = PreferenceSnapshot(keys, in: store)
        addTeardownBlock { snapshot.restore() }
    }
}

// MARK: - Settings Written and Read Back

/// What a preferences store holds for one key, for the message of a test
/// that wrote the key and did not get its value back.
enum StoredSettingReport {
    /// What the message of a lost write begins with, so that a log can be
    /// searched for every one.
    static let mark = "SETTINGS_STORE_LOST_WRITE"

    /// What `store`, kept at `place`, holds for `key`, asked
    /// in three ways, since they tell different faults apart: the store's
    /// answer, which the app acts on; the whole store read at once; and the
    /// file. The file may still hold the old value for a moment after a good
    /// write, since the preferences daemon writes it later.
    ///
    /// - Parameter place: Where the store is kept, or nil for a store that
    ///   is not a sandbox's, whose file is left alone.
    static func words(for key: String, in store: UserDefaults, at place: TextMouthRuntime.PreferencesPlace?) -> String {
        let answer = "the store returns \(quoted(store.object(forKey: key)))"
        guard let place else { return answer }
        let whole = store.persistentDomain(forName: place.domain)
        return [answer, "read whole it holds \(quoted(whole?[key]))", fileWords(for: key, in: place.file)]
            .joined(separator: ", ")
    }

    /// What the property list `file` holds for `key`, or which part of its
    /// path is missing.
    private static func fileWords(for key: String, in file: URL) -> String {
        guard FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) else {
            return "its folder is missing"
        }
        guard FileManager.default.fileExists(atPath: file.path) else { return "its file is missing" }
        guard let bytes = try? Data(contentsOf: file),
              let values = try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any] else {
            return "its file cannot be read"
        }
        return "its file holds \(quoted(values[key]))"
    }

    /// `value` in quotation marks, or "nothing" when there is none.
    private static func quoted(_ value: Any?) -> String {
        value.map { "\"\($0)\"" } ?? "nothing"
    }
}

extension XCTestCase {
    /// Writes `value` to `store` (this process's preferences unless stated)
    /// as the app writes `preference`, and checks that the store returns it.
    ///
    /// For a test of what a setting changes. In run 51591231088 three such
    /// tests failed on their lists' orders, and nothing said that the store
    /// had gone on returning what it held before the writes. The check fails
    /// the test at once and says what the store holds; it never writes twice
    /// or waits, which would hide the fault.
    func writeSetting<Value>(
        _ value: Value,
        as preference: StoredPreference<Value>,
        to store: UserDefaults = TextMouthRuntime.current.preferences,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        preference.write(value, to: store)
        let runtime = TextMouthRuntime.current
        XCTAssertEqual(
            preference.read(from: store),
            value,
            "\(StoredSettingReport.mark): \(preference.key): "
                + StoredSettingReport.words(
                    for: preference.key, in: store, at: store === runtime.preferences ? runtime.preferencesPlace : nil
                ),
            file: file,
            line: line
        )
    }
}

// MARK: - Sentinels at the Real Locations

/// Proof that the hosted tests leave the user's real data alone (TODO Q01).
///
/// Before TODO Q01 the hosted app computed real locations outside its data
/// root whatever it was doing: the user's ~/.TextMouth, the data directory an
/// old sandboxed release left in its container, and the oldest releases'
/// Application Support folder. `plant()` puts a sentinel file in each of
/// those that exists (named after this process, and created only where no
/// file of that name is), notes each that does not exist, and fingerprints
/// the user's real TextMouth preferences. After the work under test,
/// `verify()` checks that every sentinel is byte-for-byte unchanged, every
/// location exists exactly when it did, and the preferences are the same;
/// `remove()` deletes the sentinels.
///
/// Whole directories are never compared, and nothing in them but the
/// sentinel is read: the developer's own copy of TextMouth may be running and
/// writing to ~/.TextMouth at any moment.
///
/// `@unchecked Sendable` so a teardown block can remove the sentinels: it is
/// never mutated after `plant()` makes it.
struct RealLocationSentinels: @unchecked Sendable {
    /// One real location as `plant()` found it.
    struct Location {
        /// The directory.
        let directory: URL
        /// Whether anything was at `directory`.
        let existed: Bool
        /// The sentinel planted in it, when it was a directory.
        let sentinel: URL?
    }

    /// The real locations, spelled out from the account's home exactly as
    /// the code before TODO Q01 computed them, with none of the code under
    /// test: the default data directory, the old sandbox container and the
    /// data directory in it, and the oldest releases' folder.
    static var realLocations: [URL] {
        let home = RealUserAccount.homeDirectory
        return [
            home.appendingPathComponent(".TextMouth", isDirectory: true),
            home.appendingPathComponent("Library/Containers/com.textmouth.TextMouth", isDirectory: true),
            home.appendingPathComponent("Library/Containers/com.textmouth.TextMouth/Data/.TextMouth", isDirectory: true),
            home.appendingPathComponent("Library/Application Support/TextMouth", isDirectory: true)
        ]
    }

    /// What every sentinel holds.
    let sentinelBytes: Data
    /// Each real location, in the order of `realLocations`.
    let locations: [Location]
    /// The user's real TextMouth preferences when the sentinels were planted.
    let preferences: UserPreferenceFingerprint

    /// Plants the sentinels and records what is at each real location now.
    /// A failure removes any sentinel already planted before it throws.
    static func plant() throws -> RealLocationSentinels {
        let process = ProcessInfo.processInfo.processIdentifier
        let name = ".textmouth-test-sentinel-\(process)"
        let bytes = Data("TextMouth hosted-test sentinel for process \(process). Safe to delete.\n".utf8)
        var locations: [Location] = []
        do {
            for directory in realLocations {
                var isDirectory: ObjCBool = false
                let exists = FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory)
                guard exists, isDirectory.boolValue else {
                    locations.append(Location(directory: directory, existed: exists, sentinel: nil))
                    continue
                }
                let sentinel = directory.appendingPathComponent(name, isDirectory: false)
                // Created only when no file by that name exists, so a
                // sentinel can never replace anything.
                try bytes.write(to: sentinel, options: .withoutOverwriting)
                locations.append(Location(directory: directory, existed: true, sentinel: sentinel))
            }
        } catch {
            RealLocationSentinels(sentinelBytes: bytes, locations: locations, preferences: UserPreferenceFingerprint())
                .remove()
            throw error
        }
        return RealLocationSentinels(sentinelBytes: bytes, locations: locations, preferences: UserPreferenceFingerprint())
    }

    /// Fails the running test for every difference from what `plant()`
    /// recorded.
    func verify(file: StaticString = #filePath, line: UInt = #line) {
        for location in locations {
            let path = location.directory.path
            XCTAssertEqual(
                FileManager.default.fileExists(atPath: path),
                location.existed,
                location.existed ? "\(path) disappeared" : "\(path) was created",
                file: file,
                line: line
            )
            if let sentinel = location.sentinel {
                XCTAssertEqual(
                    try? Data(contentsOf: sentinel),
                    sentinelBytes,
                    "The sentinel in \(path) changed or disappeared",
                    file: file,
                    line: line
                )
            }
        }
        XCTAssertEqual(
            UserPreferenceFingerprint(),
            preferences,
            "The user's real TextMouth preferences changed",
            file: file,
            line: line
        )
    }

    /// Deletes the sentinels this process planted, and nothing else.
    func remove() {
        for location in locations {
            if let sentinel = location.sentinel {
                try? FileManager.default.removeItem(at: sentinel)
            }
        }
    }
}
