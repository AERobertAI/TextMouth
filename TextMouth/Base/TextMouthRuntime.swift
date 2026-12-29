import Foundation

/// What TextMouth knows about the process it runs in, decided once at
/// launch: whether the process hosts the test suite, and the home directory
/// and preferences store that follow from that.
///
/// The hosted tests run inside the application itself. XCTest launches
/// TextMouth.app, which starts up exactly as the developer's own copy does
/// (loading the library, migrating legacy data, reading preferences) before
/// the test bundle is injected. Nothing in the app's bundle says it is under
/// test, and it shares its bundle identifier, and so its preferences, with
/// the developer's copy. Unless the app itself knows better, its startup and
/// everything a test exercises reach the developer's real library and
/// settings.
///
/// `isHostedTest` is that knowledge: the one isolation switch. Everything
/// that could reach the user's data follows from `current`:
/// - `homeDirectory` stands for the user's home. The default data directory
///   and every legacy location (the old sandbox container and the old
///   Application Support folder) are inside it.
/// - `preferences` holds every TextMouth preference.
///
/// In the app these are the user's real home and `UserDefaults.standard`.
/// In a process hosting tests they are a sandbox folder in the temporary
/// directory, named after the process, and a preferences store of its own
/// (`processPreferences(named:for:)`), so nothing a test does reaches the
/// real library, legacy data, or preferences. The sandbox lasts as long as its process: the
/// hosted tests delete it as they finish, and sweep away the sandboxes of
/// processes that ended without deleting theirs (see Sandbox Lifetime).
///
/// A runtime is an immutable value, and `current` never changes. A test that
/// checks how a decision goes in the app builds its own runtime with
/// `isHostedTest: false` and asks for that decision. The hosted process
/// itself never points at the user's data, not even briefly; that matters
/// because background work such as debounced library saves and logging reads
/// these locations on other threads at any moment.
///
/// `@unchecked Sendable`: every stored property is a constant, and the one
/// type that is not `Sendable`, `UserDefaults`, is documented thread-safe.
package struct TextMouthRuntime: @unchecked Sendable {
    #if os(macOS)
    /// Terminal owns no import staging area and will not live for a
    /// delayed cleanup. Readers may use private scratch space only for
    /// the duration of this call, without updating the app's caches.
    @TaskLocal package static var readsStandaloneFile = false
    #endif

    /// Whether this process runs in a sandbox of its own, as a process hosting the XCTest bundle does: the isolation
    /// switch. It is also true of the iPhone app a UI test launched (`PhoneLaunchRequest`), which is a real app launch
    /// in a sandbox; `hostsTestBundle` tells the two apart.
    package let isHostedTest: Bool

    /// Whether XCTest itself is in this process: it set `XCTestConfigurationFilePath`, and the test bundle runs here.
    /// False for the iPhone app a UI test launched, which is sandboxed (`isHostedTest`) but is an app launch whose
    /// launch language and locale are its own, so what reads the language (`InterfaceLanguage.systemState`) follows
    /// them there and speaks English only where a bundle's tests run.
    package let hostsTestBundle: Bool

    /// The directory standing for the user's home. The default data
    /// directory and the legacy data locations are inside it.
    package let homeDirectory: URL

    /// The store holding every TextMouth preference.
    package let preferences: UserDefaults

    /// Where `preferences` is kept when it is a hosted test's store
    /// (`processPreferences(named:for:)`). Nil in the app, whose preferences
    /// are the standard ones.
    package let preferencesPlace: PreferencesPlace?

    /// Whether `homeDirectory`, the sandbox of a process hosting tests, stays
    /// after the process finishes with it: only when `keepSandboxVariable`
    /// asks. Always false in the app, whose home is the user's.
    package let keepsSandbox: Bool

    /// A runtime made of exactly these parts. Tests build one to ask how a
    /// decision goes in the app, or under hosted tests, without touching
    /// `current`. `hostsTestBundle` is `isHostedTest` unless a test says otherwise.
    package init(
        isHostedTest: Bool,
        hostsTestBundle: Bool? = nil,
        homeDirectory: URL,
        preferences: UserDefaults,
        preferencesPlace: PreferencesPlace? = nil,
        keepsSandbox: Bool = false
    ) {
        self.isHostedTest = isHostedTest
        self.hostsTestBundle = hostsTestBundle ?? isHostedTest
        self.homeDirectory = homeDirectory
        self.preferences = preferences
        self.preferencesPlace = preferencesPlace
        self.keepsSandbox = isHostedTest && keepsSandbox
    }

    // MARK: - This Process

    /// The environment variable XCTest sets in a process that hosts tests.
    package static let testConfigurationVariable = "XCTestConfigurationFilePath"

    #if DEBUG
    /// Set to "1" in the environment of the iPhone app a UI test launches: that
    /// launch runs in a sandbox of its own, as a hosted test does (`detect`).
    /// Debug builds alone hold it, with the iPhone's other launch requests
    /// (`PhoneLaunchRequest`, whose `sandboxVariable` it is): the runtime reads
    /// it at launch, and names nothing of the app above it to do so.
    package static let uiTestSandboxVariable = "TEXTMOUTH_UI_TEST"

    /// Whether `environment` asks for that sandbox: only the exact value "1",
    /// so an empty or mistyped value leaves the app as it is.
    package static func asksForUITestSandbox(_ environment: [String: String]) -> Bool {
        environment[uiTestSandboxVariable] == "1"
    }
    #endif

    /// This process's runtime, decided at first use from its environment.
    ///
    /// A process hosting tests starts with an empty sandbox and an empty
    /// preferences store: the sandbox is named after the process identifier,
    /// which the system reuses, so an earlier run that crashed, or kept its
    /// sandbox, could otherwise carry its library and its values into this
    /// one. Everything this process writes derives its place from `current`,
    /// so nothing has used the sandbox yet when it is cleared here.
    package static let current: TextMouthRuntime = {
        let process = ProcessInfo.processInfo
        let runtime = detect(
            environment: process.environment,
            processIdentifier: process.processIdentifier,
            temporaryDirectory: FileManager.default.temporaryDirectory
        )
        runtime.ownFolders.forEach(clearEarlierSandbox)
        #if os(iOS)
        if runtime.isHostedTest {
            removePreferencesOfEarlierLaunches(in: containerPreferencesFolder, currentProcess: process.processIdentifier)
        }
        #endif
        runtime.emptySandboxedPreferences()
        return runtime
    }()

    /// The runtime of a process with `environment`. It changes nothing on
    /// disk, so tests can call it for either kind of process.
    ///
    /// - Parameters:
    ///   - environment: The process environment. XCTest sets
    ///     `testConfigurationVariable` in a process that hosts tests.
    ///   - processIdentifier: Names the sandbox and its preferences store.
    ///   - temporaryDirectory: Where a process hosting tests keeps its sandbox.
    /// - Returns: The user's real home and the standard preferences for the
    ///   app; for a process hosting tests, a sandbox folder in
    ///   `temporaryDirectory`, kept after the process when
    ///   `keepSandboxVariable` is 1, and a preferences store of its own.
    package static func detect(
        environment: [String: String],
        processIdentifier: Int32,
        temporaryDirectory: URL
    ) -> TextMouthRuntime {
        // Read before the iPhone's sandbox request below adds the variable: only XCTest itself sets it.
        let hostsTestBundle = environment[testConfigurationVariable] != nil
        #if os(iOS)
        #if DEBUG
        // The iPhone app a UI test launches runs as a hosted test does, in a
        // sandbox of its own, when it asks to (`uiTestSandboxVariable`): XCTest
        // names its configuration only in a process hosting a test bundle.
        var environment = environment
        if asksForUITestSandbox(environment) {
            environment[testConfigurationVariable] = uiTestSandboxVariable
        }
        #endif
        #endif
        guard environment[testConfigurationVariable] != nil else {
            return TextMouthRuntime(isHostedTest: false, homeDirectory: realHomeDirectory, preferences: .standard)
        }
        let sandbox = temporaryDirectory.appendingPathComponent(
            "\(sandboxNamePrefix)\(processIdentifier)",
            isDirectory: true
        )
        let store = processPreferences(
            named: "com.textmouth.TextMouth.hosted-test-\(processIdentifier)",
            for: sandbox
        )
        return TextMouthRuntime(
            isHostedTest: true,
            hostsTestBundle: hostsTestBundle,
            homeDirectory: sandbox,
            preferences: store.defaults,
            preferencesPlace: store.place,
            keepsSandbox: environment[keepSandboxVariable] == "1"
        )
    }

    /// The user's real home directory, read from the user database so that
    /// neither an app sandbox nor a changed `HOME` variable can redirect it.
    package static var realHomeDirectory: URL {
        #if os(iOS)
        // On iOS the sandbox redirecting the home is exactly what is wanted:
        // an app may write only inside its own container, which
        // NSHomeDirectory() names. The user database names the wrong place on
        // every iOS: /var/mobile on an iPhone, which the sandbox refuses, and,
        // in the Simulator, which runs as the Mac's user, that user's real
        // home, whose ~/.TextMouth is the live library of the Mac app.
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        #else
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        #endif
    }

    // MARK: - Sandboxed Preferences

    /// Where a hosted test's preferences store is kept.
    package struct PreferencesPlace: Equatable, Sendable {
        /// The name the preferences system knows the store by: what `UserDefaults(suiteName:)`, and the calls that
        /// read or remove a store as a whole, are given.
        package let domain: String
        /// The property list the system keeps the store's values in. It writes it a moment after a change.
        package let file: URL
    }

    #if os(iOS)
    /// The folder of the app's own container that iOS keeps its preferences stores in, one property list for each.
    package static var containerPreferencesFolder: URL {
        realHomeDirectory.appendingPathComponent("Library/Preferences", isDirectory: true)
    }
    #else
    /// The folder that holds the stores of the processes hosting tests, each in a folder with its sandbox's name: the
    /// user's caches, which macOS and people alike may empty at any time.
    package static var processPreferencesParent: URL {
        realHomeDirectory.appendingPathComponent("Library/Caches", isDirectory: true)
    }

    /// The folder in a sandbox that holds the preferences stores its tests make.
    ///
    /// Not Library/Preferences, where an app's preferences live in a real
    /// home: the preferences system reads a path inside any folder of that
    /// name as the plain name of an ordinary preferences domain, and keeps
    /// the store in the user's real ~/Library/Preferences instead.
    package static let sandboxedPreferencesFolder = "SandboxedPreferences"
    #endif

    /// The store of a process hosting tests itself, `name`, whose sandbox is `home`.
    ///
    /// **On the Mac** its name is a path from the folder where the system looks for a store, ~/Library/Preferences, to the
    /// caches beside it. From the folder of the settings an administrator manages, the same path leads to a file that
    /// doesn't exist. So this store can't be its own administrator, as one named by a whole path can (see below): an old value
    /// covered what the menus' tests wrote, for as long as their process lived (Q74). A path to `home` would climb past the
    /// root from either folder, and end at the same file.
    package static func processPreferences(
        named name: String,
        for home: URL
    ) -> (defaults: UserDefaults, place: PreferencesPlace) {
        #if os(iOS)
        return sandboxedPreferences(named: name, in: home)
        #else
        let path = "\(home.lastPathComponent)/\(name)"
        return store("../\(processPreferencesParent.lastPathComponent)/\(path)", in: processPreferencesParent.appendingPathComponent("\(path).plist"))
        #endif
    }

    /// A preferences store for a test, `name` among those of its process's sandbox `home`.
    ///
    /// **On the iPhone** the store has a plain name, which starts with the sandbox's, so no two launches share one, and
    /// `removePreferencesOfEarlierLaunches` knows it. iOS keeps it in the app's own container, beside the app's real
    /// settings and never in them. It must not be named by a path (Q76). For every store the system also looks for
    /// the settings an administrator manages, which come before the store's own, in a file of the store's name in
    /// /Library/Managed Preferences. An absolute path leads out of that folder, back to the store's own file. The store
    /// is then its own administrator, and when the system takes its copy of the managed settings for current, an old
    /// value covers everything written after it.
    ///
    /// **On the Mac** the store is still named by an absolute path, and so open to the same fault, which a test's few writes
    /// hardly ever meet. A plain name is kept in the user's real ~/Library/Preferences, and removing its values leaves an
    /// empty file there. A store named by a path is kept in that file, inside `home`, and leaves nothing outside it.
    ///
    /// - Returns: The store, and where it is kept.
    package static func sandboxedPreferences(
        named name: String,
        in home: URL
    ) -> (defaults: UserDefaults, place: PreferencesPlace) {
        #if os(iOS)
        let domain = "\(home.lastPathComponent).\(name)"
        let folder = containerPreferencesFolder
        #else
        let folder = home.appendingPathComponent(sandboxedPreferencesFolder, isDirectory: true)
        let domain = folder.appendingPathComponent(name, isDirectory: false).path
        #endif
        // The domain's last part and not `name`: on the iPhone the two differ.
        return store(domain, in: folder.appendingPathComponent("\((domain as NSString).lastPathComponent).plist", isDirectory: false))
    }

    /// The store that the preferences system knows as `domain` and keeps in `file`.
    private static func store(_ domain: String, in file: URL) -> (defaults: UserDefaults, place: PreferencesPlace) {
        // `UserDefaults(suiteName:)` refuses only the app's own identifier
        // and the global domain, and `domain` is never either.
        guard let defaults = UserDefaults(suiteName: domain) else {
            preconditionFailure("A sandbox's preferences suite is always available: \(domain)")
        }
        return (defaults, PreferencesPlace(domain: domain, file: file))
    }

    /// Removes every value from a sandboxed preferences store. Does nothing
    /// to the standard store, which only the app uses.
    private func emptySandboxedPreferences() {
        guard let preferencesPlace else { return }
        preferences.removePersistentDomain(forName: preferencesPlace.domain)
    }

    #if os(iOS)
    /// Deletes from `folder` the property lists of the stores that earlier hosted-test launches made: those named for a
    /// sandbox other than `currentProcess`'s. On the iPhone they lie outside the sandbox, so its removal does not take them.
    ///
    /// Every other such launch has ended, since a container has one process at a time, the app's. The process's own
    /// stores need no deleting: `emptySandboxedPreferences` empties the one whose name an earlier launch may have had, and
    /// a test's own store has a name never used before. Nothing else in the folder is touched, the app's settings least of all.
    /// - Returns: The files deleted.
    @discardableResult
    package static func removePreferencesOfEarlierLaunches(in folder: URL, currentProcess: Int32) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { file in
            // A store's name is its sandbox's name, a full stop, and the rest (`sandboxedPreferences`).
            let sandboxName = file.lastPathComponent.prefix { $0 != "." }
            guard file.pathExtension == "plist",
                  let process = sandboxProcess(named: String(sandboxName)),
                  process != currentProcess else { return false }
            return (try? FileManager.default.removeItem(at: file)) != nil
        }
    }
    #endif

    // MARK: - Sandbox Lifetime

    /// Every hosted-test sandbox is a folder in the temporary directory named
    /// this prefix followed by the identifier of the process it belongs to.
    package static let sandboxNamePrefix = "TextMouthTests-"

    /// The environment variable that keeps a process's sandbox after the
    /// hosted tests finish, for a developer to look inside, when it is 1:
    /// TEXTMOUTH_KEEP_SANDBOX=1, or TEST_RUNNER_TEXTMOUTH_KEEP_SANDBOX=1 for
    /// xcodebuild, which passes it on to the process hosting the tests.
    package static let keepSandboxVariable = "TEXTMOUTH_KEEP_SANDBOX"

    /// The file in a kept sandbox that keeps later sweeps away from it. A
    /// kept sandbox stays until a developer deletes it.
    package static let keptSandboxMarker = "KEPT-SANDBOX.txt"

    /// The identifier of the process the sandbox folder named `name` belongs
    /// to, or nil when the name is not a sandbox's: exactly
    /// `sandboxNamePrefix` followed by a positive decimal number.
    package static func sandboxProcess(named name: String) -> Int32? {
        guard name.hasPrefix(sandboxNamePrefix) else { return nil }
        let digits = name.dropFirst(sandboxNamePrefix.count)
        guard !digits.isEmpty,
              digits.allSatisfy({ ("0"..."9").contains($0) }),
              let process = Int32(digits),
              process > 0 else { return nil }
        return process
    }

    /// Whether the process `process` is running: it exists, though it may
    /// belong to another user, who alone may signal it.
    package static func isProcessRunning(_ process: Int32) -> Bool {
        kill(process, 0) == 0 || errno == EPERM
    }

    /// When the process `process` started, or nil when no process has that
    /// identifier.
    package static func startDate(ofProcess process: Int32) -> Date? {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, process]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        // With no such process the call succeeds but reports nothing.
        guard sysctl(&name, u_int(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let started = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(started.tv_sec) + TimeInterval(started.tv_usec) / 1_000_000)
    }

    /// How long after a folder named for a process was made a process with
    /// that identifier may have started and still be the one that made it.
    /// A process makes such a folder only once it runs (a sandbox as it
    /// starts, an archive extraction directory during an import), so only a
    /// change of the clock between the two can put its start later; an hour
    /// allows for any such change.
    package static let folderMakerStartAllowance: TimeInterval = 60 * 60

    /// Whether the process that made a folder named for `process`, made at
    /// `made`, is still running: the one rule of both sweeps of folders that
    /// ended processes leave behind, the hosted-test sandboxes' here
    /// (`abandonedSandboxes`) and the archive extraction directories' at
    /// startup (`ArchiveExtractionDirectory.removeLeftovers`, #652).
    /// Process identifiers are reused, so a running process with the
    /// identifier that started more than `folderMakerStartAllowance` after
    /// `made` is a later process, and the one that made the folder has
    /// ended. When either date is unknown, a running process with the
    /// identifier counts as the maker, so a sweep never deletes a folder a
    /// process may still be using.
    package static func isFolderMakerRunning(_ process: Int32, folderMade made: Date?) -> Bool {
        guard isProcessRunning(process) else { return false }
        guard let made, let started = startDate(ofProcess: process) else { return true }
        return started <= made.addingTimeInterval(folderMakerStartAllowance)
    }

    /// Whether `sandbox` was kept by its process (see `keepsSandbox`).
    package static func isKept(_ sandbox: URL) -> Bool {
        FileManager.default.fileExists(atPath: sandbox.appendingPathComponent(keptSandboxMarker).path)
    }

    /// The sandboxes in `temporaryDirectory` that hosted-test processes left
    /// behind and nothing uses any more: folders named for a process other
    /// than `currentProcess` that, as `isMakerRunning` decides from that
    /// process's identifier and when the folder was made, has ended. Kept
    /// sandboxes stay, and so does anything that is not a plain folder, such
    /// as a symbolic link, which could lead anywhere. In name order.
    package static func abandonedSandboxes(
        in temporaryDirectory: URL,
        currentProcess: Int32,
        isMakerRunning: (_ process: Int32, _ sandboxMade: Date?) -> Bool = isFolderMakerRunning
    ) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey]
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: temporaryDirectory,
            includingPropertiesForKeys: keys
        )) ?? []
        return entries.filter { entry in
            guard let process = sandboxProcess(named: entry.lastPathComponent),
                  process != currentProcess,
                  let values = try? entry.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true,
                  values.isSymbolicLink != true,
                  !isKept(entry) else { return false }
            return !isMakerRunning(process, values.creationDate)
        }
        .sortedStably { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Deletes the sandboxes earlier hosted-test processes left behind in
    /// `temporaryDirectory`, as `abandonedSandboxes` finds them: those of
    /// processes that crashed or were stopped before they could delete their
    /// own, and the few files a finished process's late background work
    /// wrote again. One that cannot be deleted now, such as one another
    /// run's sweep is deleting at the same moment, waits for the next sweep.
    /// - Returns: The sandboxes deleted.
    @discardableResult
    package static func removeAbandonedSandboxes(
        in temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        currentProcess: Int32 = ProcessInfo.processInfo.processIdentifier,
        isMakerRunning: (_ process: Int32, _ sandboxMade: Date?) -> Bool = isFolderMakerRunning
    ) -> [URL] {
        abandonedSandboxes(in: temporaryDirectory, currentProcess: currentProcess, isMakerRunning: isMakerRunning)
            .filter { (try? FileManager.default.removeItem(at: $0)) != nil }
    }

    /// Ends this process's use of its own folders as the hosted tests finish:
    /// deletes them, or, when `keepsSandbox`, marks them kept so that later
    /// sweeps leave them alone. Does nothing in the app, whose home is the
    /// user's own.
    package func finishWithSandbox() {
        ownFolders.forEach(finish)
    }

    /// The folders that a process hosting tests has to itself: its sandbox
    /// and, on the Mac, the one of its store, which the system makes with the
    /// first value written. None in the app, and never one that is not named
    /// as a sandbox is.
    private var ownFolders: [URL] {
        guard isHostedTest else { return [] }
        return [homeDirectory, preferencesPlace?.file.deletingLastPathComponent()].compactMap { $0 }
            .filter { Self.sandboxProcess(named: $0.lastPathComponent) != nil }
    }

    /// Deletes `folder`, one of its own, or marks it kept.
    private func finish(with folder: URL) {
        if keepsSandbox {
            // A note for the developer, not interface text: a file in a test sandbox.
            let note = "This test sandbox was kept because \(Self.keepSandboxVariable) was 1. " // l10n: no (developer note written into a test sandbox)
                + "Later test runs leave it alone; delete this folder when you are done with it.\n" // l10n: no (developer note written into a test sandbox)
            try? note.write(to: folder.appendingPathComponent(Self.keptSandboxMarker), atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Clears `sandbox`, a hosted-test process's sandbox, of what an earlier
    /// process with the same identifier left there, before the new process
    /// uses it. A kept one is moved aside, beside it under its name followed
    /// by "-kept-" and a unique suffix, which no sweep takes for a sandbox;
    /// any other is deleted, as is a kept one that could not be moved.
    package static func clearEarlierSandbox(at sandbox: URL) {
        let manager = FileManager.default
        guard manager.fileExists(atPath: sandbox.path) else { return }
        if isKept(sandbox) {
            let aside = sandbox.deletingLastPathComponent().appendingPathComponent(
                "\(sandbox.lastPathComponent)-kept-\(UUID().uuidString.prefix(8))",
                isDirectory: true
            )
            if (try? manager.moveItem(at: sandbox, to: aside)) != nil { return }
        }
        try? manager.removeItem(at: sandbox)
    }
}
