import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The preferences store's building blocks (TODO C04): a preference defined
/// once, with its owner, and the observer through which owners and the
/// settings model follow every change to it, whoever makes it. All stores
/// are sandboxed.
@MainActor
final class PreferenceStoreTests: XCTestCase {
    // MARK: - Stored Preferences

    /// A flag reads its default until a value is saved, then reads what was
    /// saved under its key; a value of another type reads as the default.
    func testFlagReadsItsDefaultUntilAValueIsSaved() {
        let store = makeSandboxedPreferences("stored-flag")
        let flag = StoredPreference.flag("someSwitch", default: true)

        XCTAssertTrue(flag.read(from: store))

        flag.write(false, to: store)
        XCTAssertFalse(flag.read(from: store))
        XCTAssertEqual(store.object(forKey: "someSwitch") as? Bool, false)

        store.set("off", forKey: "someSwitch")
        XCTAssertTrue(flag.read(from: store), "text is not a switch")
    }

    // MARK: - Observing

    /// A real sandboxed store that never registers for KVO. Ignore the
    /// matching removal too. The subclass adds no state to UserDefaults.
    private final class SilentDefaults: UserDefaults {
        /// Simulate a registration that never delivers.
        override func addObserver(
            _ observer: NSObject, forKeyPath keyPath: String,
            options: NSKeyValueObservingOptions, context: UnsafeMutableRawPointer?
        ) {}

        /// There was no registration to remove.
        override func removeObserver(_ observer: NSObject, forKeyPath keyPath: String, context: UnsafeMutableRawPointer?) {}
    }

    /// Reuse one file for the silent tests. The preferences service may
    /// keep a file descriptor for each domain even after its last use.
    private static let suite = SandboxedPreferences("silent")
    private static let silent = SilentDefaults(suiteName: suite.place.domain)

    /// Each case has distinct keys. Clear the suite between cases and
    /// iterations, and keep an ordinary handle for the same-suite check.
    private func silentStore() throws -> SilentDefaults {
        let suite = Self.suite
        addTeardownBlock { suite.discard() }
        return try XCTUnwrap(Self.silent)
    }

    /// The first save of the default is a change from absence. A write
    /// through another handle reaches us, a different suite does not.
    func testDirectWritesReachTheSameSuiteWithoutKVO() throws {
        let store = try silentStore()
        let separate = makeSandboxedPreferences("separate")
        let flag = StoredPreference.flag("silentSwitch", default: false)
        var reports: [Bool] = []
        let observer = PreferenceObserver(keys: [flag.key], in: store) { _ in
            reports.append(flag.read(from: store))
        }
        defer { withExtendedLifetime(observer) {} }

        flag.write(false, to: store)
        XCTAssertEqual(reports, [false])
        flag.write(false, to: store)
        flag.write(true, to: separate)
        XCTAssertEqual(reports, [false])
        flag.write(true, to: Self.suite.defaults)
        XCTAssertEqual(reports, [false, true])
    }

    /// KVO and direct delivery can arrive in either order. Equal property
    /// lists in distinct objects must compare by contents.
    func testPropertyListsAreReportedOncePerChange() async {
        let store = makeSandboxedPreferences("lists")
        let lists = StoredPreference<[String: [Int]]>(
            key: "listSetting",
            read: { $0.dictionary(forKey: $1) as? [String: [Int]] ?? [:] },
            write: { $1.set($0, forKey: $2) }
        )
        var reports = 0
        let observer = PreferenceObserver(keys: [lists.key], in: store) { _ in reports += 1 }
        defer { withExtendedLifetime(observer) {} }

        lists.write(["a": [1, 2]], to: store)
        XCTAssertEqual(reports, 1)
        lists.write(["a": [1, 2]], to: store)
        lists.write(["a": [2, 1]], to: store)
        XCTAssertEqual(reports, 2)
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(reports, 2)
    }

    /// The first handler changes the value again, writing its own back first
    /// or not. Each observer hears each value once, while it is the current
    /// one: the second never hears one the first has already replaced.
    func testNestedWriteReadsAfreshForEachObserver() throws {
        for writesBack in [false, true] {
            let store = try silentStore()
            let flag = StoredPreference.flag("nested\(writesBack)", default: false)
            var first: [Bool] = []
            var second: [Bool] = []
            let a = PreferenceObserver(keys: [flag.key], in: store) { _ in
                first.append(flag.read(from: store))
                // Bound the recursion even if deduplication breaks.
                guard first.count == 1 else { return }
                if writesBack { flag.write(true, to: store) }
                flag.write(false, to: store)
            }
            let b = PreferenceObserver(keys: [flag.key], in: store) { _ in second.append(flag.read(from: store)) }
            defer { withExtendedLifetime((a, b)) {} }

            flag.write(true, to: store)
            XCTAssertEqual(first, [true, false], "writes back: \(writesBack)")
            XCTAssertEqual(second, writesBack ? [true, false] : [false], "writes back: \(writesBack)")
        }
    }

    /// Taking a snapshot of strong references would keep both registrations
    /// alive for the whole delivery.
    func testHandlerCanReleaseItselfAndTheNextObserver() throws {
        let store = try silentStore()
        let flag = StoredPreference.flag("release", default: false)
        var a: PreferenceObserver?
        var b: PreferenceObserver?
        var heard: [String] = []
        a = PreferenceObserver(keys: [flag.key], in: store) { _ in
            heard.append("a")
            a = nil
            b = nil
        }
        b = PreferenceObserver(keys: [flag.key], in: store) { _ in heard.append("b") }
        flag.write(true, to: store)
        flag.write(false, to: store)
        XCTAssertNil(a)
        XCTAssertNil(b)
        XCTAssertEqual(heard, ["a"])
    }

    /// The background writer never needs a KVO callback to make the hop.
    func testBackgroundWriteReachesTheMainThreadWithoutKVO() async throws {
        let store = try silentStore()
        let flag = StoredPreference.flag("background", default: false)
        var mainThread: [Bool] = []
        let observer = PreferenceObserver(keys: [flag.key], in: store) { _ in mainThread.append(Thread.isMainThread) }
        defer { withExtendedLifetime(observer) {} }

        // Only the Sendable sandbox wrapper crosses queues. Its ordinary
        // handle writes the suite the silent handle observes.
        let suite = Self.suite
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                flag.write(true, to: suite.defaults)
                continuation.resume()
            }
        }
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(mainThread, [true])
    }

    /// The platform notification catches a change and a removal made past
    /// StoredPreference while KVO is silent. Returning again reports nothing.
    func testActivationRecoversMissedChangesOnce() throws {
        let store = try silentStore()
        let center = NotificationCenter()
        let token = LaunchSeams.followActivation(in: center)
        defer { center.removeObserver(token) }
        store.set(true, forKey: "removed")
        var heard: [String] = []
        let observer = PreferenceObserver(keys: ["removed", "added", "absent"], in: store) { heard.append($0) }
        defer { withExtendedLifetime(observer) {} }

        store.removeObject(forKey: "removed")
        store.set(true, forKey: "added")
        XCTAssertEqual(heard, [])
        center.post(name: PlatformApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(heard, ["removed", "added"])
        center.post(name: PlatformApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(heard, ["removed", "added"])
    }

    /// The phone switch and both keys moved from the old feed settings
    /// must reach the transfer and feed observers even without KVO.
    func testCellularAndFeedMigrationUseDirectDelivery() throws {
        let store = try silentStore()
        let keys = [PhoneDefaults.downloadsFeedsOnCellularKey, FeedSettings.newestCountPreference.key, FeedSettings.itemsPreference.key]
        var heard: [String] = []
        let observer = PreferenceObserver(keys: keys, in: store) { heard.append($0) }
        defer { withExtendedLifetime(observer) {} }

        PhoneDefaults.setDownloadsFeedsOnCellular(true, in: store)
        FeedSettings.moveToItemPolicyIfNeeded(in: store)
        XCTAssertEqual(heard, keys)
    }

    /// Only the primary steps and the old defaults affect system commands.
    func testLockScreenFollowsBothKindsOfPrimaryStepsWithoutKVO() throws {
        let store = try silentStore()
        var heard: [String] = []
        let observer = PreferenceObserver(keys: PhoneDefaults.remoteCommandKeys, in: store) { heard.append($0) }
        defer { withExtendedLifetime(observer) {} }

        PhoneDefaults.setTextNavigationUnit(.heading, in: store)
        PhoneDefaults.setAudioNavigationUnit(.seconds60, in: store)
        PhoneDefaults.setStep(.sentence, isAudio: false, forward: true, secondary: false, in: store)
        PhoneDefaults.setStep(.paragraph, isAudio: false, forward: false, secondary: false, in: store)
        PhoneDefaults.setStep(.seconds30, isAudio: true, forward: true, secondary: false, in: store)
        PhoneDefaults.setStep(.seconds10, isAudio: true, forward: false, secondary: false, in: store)
        PhoneDefaults.setStep(.seconds60, isAudio: true, forward: false, secondary: true, in: store)
        XCTAssertEqual(heard, [
            "phoneTextNavigationUnit", "phoneAudioNavigationUnit",
            "phoneTextNavigationUnitForward", "phoneTextNavigationUnitBackward",
            "phoneAudioNavigationUnitForward", "phoneAudioNavigationUnitBackward",
        ])
    }

    /// A change made on the main thread reaches the handler before the write
    /// returns, naming its key. Writing the same value again, and changing a
    /// key nobody observes, report nothing; removing a value is a change.
    func testObserverReportsEachChangeBeforeTheWriteReturns() {
        let store = makeSandboxedPreferences("observer-changes")
        var reported: [String] = []
        let observer = PreferenceObserver(keys: ["first", "second"], in: store) { reported.append($0) }

        store.set(1, forKey: "first")
        XCTAssertEqual(reported, ["first"])

        store.set(1, forKey: "first")
        store.set(true, forKey: "unobserved")
        XCTAssertEqual(reported, ["first"], "neither the same value nor another key is reported")

        store.set("two", forKey: "second")
        store.removeObject(forKey: "first")
        XCTAssertEqual(reported, ["first", "second", "first"])
        withExtendedLifetime(observer) {}
    }

    /// Every observer of a key hears each change to it, as the settings
    /// model and a service that both follow one preference must.
    func testEveryObserverOfAKeyHearsTheChange() {
        let store = makeSandboxedPreferences("observer-shared-key")
        var heardBy: [String] = []
        let service = PreferenceObserver(keys: ["shared"], in: store) { _ in heardBy.append("service") }
        let settings = PreferenceObserver(keys: ["shared"], in: store) { _ in heardBy.append("settings") }

        store.set(3, forKey: "shared")

        XCTAssertEqual(heardBy.sorted(), ["service", "settings"])
        withExtendedLifetime((service, settings)) {}
    }

    /// A change made on another thread reaches the handler on the main thread.
    func testChangeFromAnotherThreadReachesTheHandlerOnTheMainThread() {
        let preferences = SandboxedPreferences("observer-other-thread")
        addTeardownBlock { preferences.discard() }
        let delivered = expectation(description: "the change reaches the handler")
        var ranOnMainThread = false
        let observer = PreferenceObserver(keys: ["key"], in: preferences.defaults) { _ in
            ranOnMainThread = Thread.isMainThread
            delivered.fulfill()
        }

        DispatchQueue.global().async {
            preferences.defaults.set(5, forKey: "key")
        }

        wait(for: [delivered], timeout: 5)
        XCTAssertTrue(ranOnMainThread)
        withExtendedLifetime(observer) {}
    }

    /// Releasing the observer ends observing: later changes call nothing.
    func testReleasedObserverReportsNothingMore() {
        let store = makeSandboxedPreferences("observer-released")
        var reports = 0
        var observer: PreferenceObserver? = PreferenceObserver(keys: ["key"], in: store) { _ in reports += 1 }

        store.set(1, forKey: "key")
        observer = nil
        store.set(2, forKey: "key")

        XCTAssertNil(observer)
        XCTAssertEqual(reports, 1)
    }

    // MARK: - Sound Effects

    /// Sound preferences written to the store by someone else, as the
    /// settings model writes an edit of config.json, take effect in the
    /// service at once, each published once. Assignments that don't name a
    /// picture's description, as those saved before 0.6.13 don't, leave it its
    /// default sound (FR64).
    func testSoundEffectsFollowChangesMadeInTheirStore() {
        let store = makeSandboxedPreferences("sounds-follow")
        let sounds = SoundEffectService(preferences: store, player: SilentSoundEffectPlayer())
        var publications = 0
        let subscription = sounds.objectWillChange.sink { publications += 1 }

        SoundEffectService.enabledPreference.write(false, to: store)
        SoundEffectService.volumePreference.write(0.2, to: store)
        SoundEffectService.assignmentsPreference.write([.play: "Glass", .pause: "None"], to: store)

        XCTAssertFalse(sounds.soundsEnabled)
        XCTAssertEqual(sounds.volume, 0.2)
        XCTAssertEqual(sounds.assignments, [.play: "Glass", .pause: "None", .pictureDescription: "tm-highTone"])
        XCTAssertEqual(publications, 3)
        subscription.cancel()
    }

    /// The Sound Effects tab's Reset to Defaults gives the defaults back in
    /// a store of the test's own, says so in one pinned sentence, and keeps
    /// its button words. Nothing is played: only preferences change.
    func testTheSoundEffectsTabsResetResetsAndSaysSo() {
        let store = makeSandboxedPreferences("sounds-reset-says-so")
        let sounds = SoundEffectService(preferences: store, player: SilentSoundEffectPlayer())
        sounds.assignments[.play] = "Glass"
        sounds.volume = 0.9
        sounds.soundsEnabled = false
        var spoken: [String] = []

        SoundEffectsSettingsView.resetEverySound(sounds) { spoken.append($0) }

        XCTAssertEqual(sounds.assignments, SoundEffectService.defaultAssignments)
        XCTAssertEqual(sounds.volume, 0.5)
        XCTAssertTrue(sounds.soundsEnabled)
        XCTAssertEqual(spoken, [SoundEffectsSettingsWording.resetDone])
        XCTAssertEqual(SoundEffectsSettingsWording.resetDone, "Sound effects reset to defaults")
        XCTAssertEqual(SoundEffectsSettingsWording.resetTitle, "Reset to Defaults")
        XCTAssertEqual(SoundEffectsSettingsWording.resetLabel, "Reset all sound effects to defaults")
    }

    /// Taking a value from the store writes nothing back: once a preference
    /// is removed, the service uses its default and the store stays empty.
    func testSoundEffectsWriteNothingBackWhileFollowingTheirStore() {
        let store = makeSandboxedPreferences("sounds-no-write-back")
        store.set(false, forKey: "soundEffectsEnabled")
        store.set(Float(0.3), forKey: "soundEffectsVolume")
        let sounds = SoundEffectService(preferences: store, player: SilentSoundEffectPlayer())

        store.removeObject(forKey: "soundEffectsEnabled")
        store.removeObject(forKey: "soundEffectsVolume")

        XCTAssertTrue(sounds.soundsEnabled)
        XCTAssertEqual(sounds.volume, 0.5)
        XCTAssertNil(store.object(forKey: "soundEffectsEnabled"))
        XCTAssertNil(store.object(forKey: "soundEffectsVolume"))
    }

    /// The volume reads any stored number, as other numeric preferences do,
    /// clamped to the slider's range: a Double written with `defaults write`
    /// no longer falls back to half volume.
    func testSoundEffectVolumeReadsAnyStoredNumberWithinRange() {
        let store = makeSandboxedPreferences("sounds-volume")
        let cases: [(stored: Any, expected: Float)] = [
            (Float(0.25), 0.25), (0.3, 0.3), (4.0, 1), (-1.0, 0), (1, 1), (Double.nan, 0.5),
        ]
        for (stored, expected) in cases {
            store.set(stored, forKey: "soundEffectsVolume")
            XCTAssertEqual(SoundEffectService.volumePreference.read(from: store), expected, "\(stored)")
        }
        store.removeObject(forKey: "soundEffectsVolume")
        XCTAssertEqual(SoundEffectService.volumePreference.read(from: store), 0.5, "nothing stored")
    }

    // MARK: - Text Substitutions

    /// The substitution switch written to the store by someone else takes
    /// effect in the service at once and is published once, which is what
    /// open readers re-prepare their speech on; nothing is written back.
    func testSubstitutionSwitchFollowsChangesMadeInItsStore() {
        let store = makeSandboxedPreferences("substitutions-follow")
        let substitutions = TextSubstitutionService(rules: [], isEnabled: true, preferences: store)
        var publications = 0
        let subscription = substitutions.objectWillChange.sink { publications += 1 }

        TextSubstitutionService.enabledPreference.write(false, to: store)
        XCTAssertFalse(substitutions.isEnabled)
        XCTAssertEqual(publications, 1)

        store.removeObject(forKey: "substitutionsEnabled")
        XCTAssertTrue(substitutions.isEnabled, "on until the user turns it off")
        XCTAssertNil(store.object(forKey: "substitutionsEnabled"), "nothing written back")
        subscription.cancel()
    }

    /// The app's shared service follows this process's preferences, which
    /// the settings model applies config.json to.
    func testSharedSubstitutionServiceFollowsThisProcessPreferences() {
        let key = TextSubstitutionService.enabledPreference.key
        preservePreferences([key])
        let shared = TextSubstitutionService.shared
        let wasEnabled = shared.isEnabled
        defer { TextSubstitutionService.enabledPreference.write(wasEnabled, to: TextMouthRuntime.current.preferences) }

        TextSubstitutionService.enabledPreference.write(!wasEnabled, to: TextMouthRuntime.current.preferences)

        XCTAssertEqual(shared.isEnabled, !wasEnabled)
    }

    /// Testing a rule in its editor shows what that rule alone does, with
    /// substitutions on, and leaves the app's rules and its substitution
    /// switch untouched: the switch never changes in the store, so nothing
    /// that follows it, config.json included, hears of the test.
    func testTestingARuleLeavesTheAppsRulesAndSwitchAlone() {
        let preferences = TextMouthRuntime.current.preferences
        let key = TextSubstitutionService.enabledPreference.key
        preservePreferences([key])
        let shared = TextSubstitutionService.shared
        TextSubstitutionService.enabledPreference.write(false, to: preferences)
        let rules = shared.rules
        var switchChanges = 0
        let observer = PreferenceObserver(keys: [key], in: preferences) { _ in switchChanges += 1 }
        let rule = SubstitutionRule(pattern: "TM", replacement: "TextMouth")

        let result = SubstitutionRuleEditorView.testResult(of: rule, on: "TM reads aloud")

        XCTAssertEqual(result, "TextMouth reads aloud")
        XCTAssertEqual(switchChanges, 0)
        XCTAssertFalse(shared.isEnabled)
        XCTAssertEqual(shared.rules, rules)
        withExtendedLifetime(observer) {}
    }

    // MARK: - Repeated Symbols

    /// The repeated-symbol settings written to the store by someone else,
    /// as the settings model writes an edit of config.json, take effect in
    /// the service at once, each published once, which is what open readers
    /// re-prepare their speech on; nothing is written back.
    func testRepeatedSymbolSettingsFollowChangesMadeInTheirStore() {
        let store = makeSandboxedPreferences("repeated-symbols-follow")
        let substitutions = TextSubstitutionService(rules: [], preferences: store)
        var publications = 0
        let subscription = substitutions.objectWillChange.sink { publications += 1 }

        TextSubstitutionService.repeatedSymbolStylePreference.write(.leaveOut, to: store)
        TextSubstitutionService.repeatedSymbolThresholdPreference.write(-1, to: store)
        TextSubstitutionService.repeatedSymbolSetPreference.write("=~", to: store)

        XCTAssertEqual(
            substitutions.repeatedSymbolRule,
            RepeatedSymbolRule(style: .leaveOut, threshold: -1, symbols: "=~")
        )
        XCTAssertEqual(publications, 3)

        for key in ["repeatedSymbolStyle", "repeatedSymbolThreshold", "repeatedSymbolSet"] {
            store.removeObject(forKey: key)
        }
        XCTAssertEqual(substitutions.repeatedSymbolRule, .standard, "back to the standard settings")
        XCTAssertEqual(publications, 6)
        for key in ["repeatedSymbolStyle", "repeatedSymbolThreshold", "repeatedSymbolSet"] {
            XCTAssertNil(store.object(forKey: key), "\(key): nothing written back")
        }
        subscription.cancel()
    }

    /// Settings changed through the service are saved under their keys, in
    /// readable forms, already validated: an unsupported threshold is
    /// clamped and a set keeps only its symbols, each once.
    func testRepeatedSymbolSettingsAreSavedValidated() {
        let store = makeSandboxedPreferences("repeated-symbols-save")
        let substitutions = TextSubstitutionService(rules: [], preferences: store)

        substitutions.repeatedSymbolStyle = .repeatEach
        substitutions.repeatedSymbolThreshold = 150
        substitutions.repeatedSymbolSet = "* * = a1 *"

        XCTAssertEqual(store.string(forKey: "repeatedSymbolStyle"), "repeat")
        XCTAssertEqual(store.object(forKey: "repeatedSymbolThreshold") as? Int, 99)
        XCTAssertEqual(store.string(forKey: "repeatedSymbolSet"), "*=")
        XCTAssertEqual(substitutions.repeatedSymbolThreshold, 99)
        XCTAssertEqual(substitutions.repeatedSymbolSet, "*=")

        substitutions.repeatedSymbolThreshold = -12
        XCTAssertEqual(substitutions.repeatedSymbolThreshold, -1)
        XCTAssertEqual(store.object(forKey: "repeatedSymbolThreshold") as? Int, -1)
    }

    /// Setting a threshold or symbol set already in force publishes nothing,
    /// so open readers are not asked to prepare their speech again; nor does
    /// a value that validates to the one in force.
    func testUnchangedRepeatedSymbolSettingsPublishNothing() {
        let substitutions = TextSubstitutionService(rules: [])
        var publications = 0
        let subscription = substitutions.objectWillChange.sink { publications += 1 }

        substitutions.repeatedSymbolThreshold = 4
        substitutions.repeatedSymbolSet = SettingsPolicy.repeatedSymbolSet.defaultValue
        substitutions.repeatedSymbolSet = SettingsPolicy.repeatedSymbolSet.defaultValue + " **"
        XCTAssertEqual(publications, 0)

        substitutions.repeatedSymbolThreshold = 6
        XCTAssertEqual(publications, 1)
        subscription.cancel()
    }

    /// A service without a store starts from the standard settings and
    /// saves its changes nowhere, as the rule editor's Test button needs.
    func testAServiceWithoutAStoreKeepsItsRepeatedSymbolSettingsToItself() {
        let keys = TextSubstitutionService.preferenceKeys
        let before = PreferenceSnapshot(keys, in: TextMouthRuntime.current.preferences)
        let substitutions = TextSubstitutionService(rules: [])

        XCTAssertEqual(substitutions.repeatedSymbolRule, .standard)
        substitutions.repeatedSymbolStyle = .leaveOut
        substitutions.repeatedSymbolThreshold = 9
        substitutions.repeatedSymbolSet = "~"

        let after = PreferenceSnapshot(keys, in: TextMouthRuntime.current.preferences)
        for (earlier, later) in zip(before.values, after.values) {
            XCTAssertEqual(earlier.value as? NSObject, later.value as? NSObject, earlier.key)
        }
    }

    /// The repeated-symbol settings do not depend on the substitution
    /// switch: with the rules off, runs are still collapsed.
    func testRepeatedSymbolsApplyWithSubstitutionsOff() {
        let substitutions = TextSubstitutionService(rules: [], isEnabled: false)

        XCTAssertTrue(substitutions.repeatedSymbolRule.collapsesRuns)
        XCTAssertEqual(substitutions.repeatedSymbolRule.apply(to: "* * * *").text, "4 asterisks")
    }

    /// The app's shared service follows this process's preferences for the
    /// repeated-symbol settings too.
    func testSharedServiceFollowsTheRepeatedSymbolSettings() {
        let preferences = TextMouthRuntime.current.preferences
        preservePreferences(TextSubstitutionService.preferenceKeys)
        let shared = TextSubstitutionService.shared
        let style = shared.repeatedSymbolStyle
        let threshold = shared.repeatedSymbolThreshold
        defer {
            TextSubstitutionService.repeatedSymbolStylePreference.write(style, to: preferences)
            TextSubstitutionService.repeatedSymbolThresholdPreference.write(threshold, to: preferences)
        }
        let otherStyle: RepeatedSymbolStyle = style == .leaveOut ? .sayCount : .leaveOut

        TextSubstitutionService.repeatedSymbolStylePreference.write(otherStyle, to: preferences)
        TextSubstitutionService.repeatedSymbolThresholdPreference.write(threshold == 7 ? 8 : 7, to: preferences)

        XCTAssertEqual(shared.repeatedSymbolStyle, otherStyle)
        XCTAssertEqual(shared.repeatedSymbolThreshold, threshold == 7 ? 8 : 7)
    }

    // MARK: - Keyboard Shortcuts

    /// A record of the user's edits written to the store by someone else
    /// takes effect in the manager at once, published once, so key presses
    /// match its keys.
    func testShortcutsFollowChangesMadeInTheirStore() {
        let store = makeSandboxedPreferences("shortcuts-follow")
        let manager = KeyboardShortcutManager(userDefaults: store, installsEventMonitor: false)
        var publications = 0
        let subscription = manager.objectWillChange.sink { publications += 1 }
        let changed = ShortcutEdits([.whereAmI: [KeyBinding(key: "w", option: true)]])

        KeyboardShortcutManager.editsPreference.write(changed, to: store)

        // The stored record holds every default. In force are those a new manager starts with: all of them on the Mac,
        // and on the iPhone only the keys it can use (a plain letter isn't one).
        var saved = ShortcutEdits().effectiveBindings(defaults: ShortcutAction.defaultBindings)
        saved[.whereAmI] = [KeyBinding(key: "w", option: true)]
        var inForce = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("shortcuts-untouched"), installsEventMonitor: false
        ).bindings
        inForce[.whereAmI] = [KeyBinding(key: "w", option: true)]
        XCTAssertEqual(manager.edits, changed)
        XCTAssertEqual(manager.bindings, inForce)
        XCTAssertEqual(manager.bindingsFor(.whereAmI), [KeyBinding(key: "w", option: true)])
        XCTAssertEqual(KeyboardShortcutManager.bindingsPreference.read(from: store), saved)
        XCTAssertEqual(publications, 1)
        subscription.cancel()
    }

    /// The shortcuts are saved as the record of the actions the user
    /// edited (FR12): JSON under keyboardShortcutEdits in the form the whole
    /// map was saved in, keyed by each edited action's name and holding only
    /// those; the whole map's key, customKeyboardBindings, is never written.
    /// A sound event and the choice of no sound keep the values config.json
    /// stores, and show titles (FR34): the stored value is never shown.
    func testSoundEventsAndNoSoundKeepTheirStoredValuesAndShowTitles() {
        XCTAssertEqual(SoundEvent.allCases.map(\.rawValue),
                       ["Play", "Pause", "Skip Forward", "Skip Backward", "Where Am I (Start)", "Where Am I (End)", "Picture Description"])
        XCTAssertEqual(SoundEvent.allCases.map(\.title), SoundEvent.allCases.map(\.rawValue))
        XCTAssertEqual(SoundEffectService.noSound, "None")
        XCTAssertEqual(SoundEffectService.title(ofSound: SoundEffectService.noSound), "None")
        XCTAssertEqual(SoundEffectService.title(ofSound: "Tink"), "Tink", "a system sound keeps its own name")
        XCTAssertEqual(SoundEffectsSettingsWording.soundLabel(.whereAmIEnd), "Where Am I (End) sound")
        XCTAssertEqual(SoundEffectsSettingsWording.previewLabel(.skipForward), "Preview Skip Forward sound")
        XCTAssertEqual(SoundEffectsSettingsWording.volumeCaption(percent: 55), "Volume: 55%")
        XCTAssertEqual(SoundEffectsSettingsWording.volumeValue(percent: 55), "55 percent")
    }

    func testShortcutsKeepTheirSavedKeyAndForm() throws {
        let store = makeSandboxedPreferences("shortcuts-form")
        let manager = KeyboardShortcutManager(userDefaults: store, installsEventMonitor: false)

        manager.updateBindings(for: .whereAmI, to: [KeyBinding(key: "w", option: true)])

        let data = try XCTUnwrap(store.data(forKey: "keyboardShortcutEdits"))
        let saved = try JSONDecoder().decode([String: [KeyBinding]].self, from: data)
        XCTAssertEqual(saved, ["Where Am I?": [KeyBinding(key: "w", option: true)]])
        XCTAssertNil(store.object(forKey: "customKeyboardBindings"))
    }
}
