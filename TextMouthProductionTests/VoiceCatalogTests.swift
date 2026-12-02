import AVFoundation
import Combine
import os
import XCTest
@testable import TextMouth

/// The shared voice list (TODO PERF07): the installed voices are listed once,
/// off the main thread, and again only when the system says they changed;
/// Settings and the voice sheet read the list instead of listing voices
/// themselves.
@MainActor
final class VoiceCatalogTests: XCTestCase {

    // MARK: - Listing

    /// Asking for the list twice lists the voices once, off the main thread,
    /// and publishes them with their languages.
    func testTheVoicesAreListedOnceOffTheMainThread() async {
        let lister = CountingVoiceLister(Self.sampleVoices)
        let catalog = VoiceCatalog(notificationCenter: NotificationCenter(), listVoices: lister.list)

        catalog.loadIfNeeded()
        catalog.loadIfNeeded()
        await catalog.waitUntilListed()
        catalog.loadIfNeeded()

        XCTAssertEqual(lister.calls, 1)
        XCTAssertEqual(lister.callsOnTheMainThread, 0)
        XCTAssertEqual(catalog.listingCount, 1)
        XCTAssertTrue(catalog.isLoaded)
        XCTAssertEqual(catalog.voices.map(\.identifier), Self.sampleVoices.map(\.identifier))
        XCTAssertEqual(catalog.languages, Set(Self.sampleVoices.map { String($0.language.prefix(2)) }).sorted())
    }

    /// When the system says the installed voices changed, the catalog lists
    /// them again and publishes the new list.
    func testAChangeOfTheInstalledVoicesListsThemAgain() async {
        let center = NotificationCenter()
        let lister = CountingVoiceLister(Self.sampleVoices)
        let catalog = VoiceCatalog(notificationCenter: center, listVoices: lister.list)
        catalog.loadIfNeeded()
        await catalog.waitUntilListed()
        let relisted = expectation(description: "The voices were listed again")
        let watcher = catalog.didList.prefix(1).sink { relisted.fulfill() }
        defer { watcher.cancel() }
        lister.voices = Array(Self.sampleVoices.prefix(1))

        center.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)
        await fulfillment(of: [relisted], timeout: 5)

        XCTAssertEqual(lister.calls, 2)
        XCTAssertEqual(catalog.listingCount, 2)
        XCTAssertEqual(catalog.voices.map(\.identifier), lister.voices.map(\.identifier))
    }

    /// A listing that never comes back, as the system's does on a machine whose speech service does
    /// not answer (a GitHub runner), must not hold a thread of Swift's concurrency pool: the pool has
    /// one thread for each core, so a listing in it for each core stops every task of the process,
    /// which hung tests in the full suites on GitHub. Here more catalogs than cores each ask
    /// for a listing that waits for the test to let it go, and a task of the pool must still run.
    func testListingsThatNeverComeBackLeaveTheConcurrencyPoolFree() {
        let gate = DispatchSemaphore(value: 0)
        // Each blocked listing is let go (below), and gives up by itself after a minute if the test dies.
        let blocked: @Sendable () -> [AVSpeechSynthesisVoice] = {
            _ = gate.wait(timeout: .now() + 60)
            return []
        }
        let catalogs = (0..<ProcessInfo.processInfo.activeProcessorCount + 2).map { _ in
            VoiceCatalog(notificationCenter: NotificationCenter(), listVoices: blocked)
        }
        defer { for _ in catalogs { gate.signal() } }
        catalogs.forEach { $0.reload() }
        // Give the listings time to start (the run loop turns, so the catalogs' tasks can begin).
        let settle = expectation(description: "The listings had time to start")
        settle.isInverted = true
        wait(for: [settle], timeout: 0.5)

        // A task of the pool, with up to ten seconds to run (the run loop turns while it waits). It runs at the priority
        // the old listing ran at, utility: the pool limits the threads of each priority apart, and a probe of a higher
        // one ran beside the held listings (break run 42873809903) and proved nothing.
        let probeRan = OSAllocatedUnfairLock(initialState: false)
        Task.detached(priority: .utility) { probeRan.withLock { $0 = true } }
        let deadline = Date().addingTimeInterval(10)
        while !probeRan.withLock({ $0 }) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(probeRan.withLock { $0 }, "a task could not run on the concurrency pool while listings were held")
    }

    /// Whether `condition` comes true within `seconds`, asked every 20 milliseconds while the test awaits, so that the
    /// main actor stays free for the tasks the catalog starts on it. (The run-loop spin of `waitUntil` is for the
    /// tests that are not async: inside an async test it holds the main actor, and a catalog's task never starts.)
    private func eventually(within seconds: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    /// A lister whose first call waits for `gate` (up to twenty seconds, so no test can hold a thread for ever) and
    /// whose other calls return at once with `voices`, none unless given; `calls` counts every call.
    private func listerHeldOnItsFirstCall(
        gate: DispatchSemaphore,
        calls: OSAllocatedUnfairLock<Int>,
        thenListing voices: [AVSpeechSynthesisVoice] = []
    ) -> @Sendable () -> [AVSpeechSynthesisVoice] {
        {
            let call = calls.withLock { (count: inout Int) -> Int in
                count += 1
                return count
            }
            if call == 1 {
                _ = gate.wait(timeout: .now() + 20)
                return []
            }
            return voices
        }
    }

    /// A listing replaced while it waits on the queue behind a running one never runs: three reloads in a burst
    /// list twice (the one that was running, and the last), not three times. Without the skip every listing
    /// that was replaced still ran, one after the other.
    func testAListingCancelledWhileItWaitsOnTheQueueIsSkipped() async {
        let gate = DispatchSemaphore(value: 0)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let catalog = VoiceCatalog(
            notificationCenter: NotificationCenter(),
            listVoices: listerHeldOnItsFirstCall(gate: gate, calls: calls),
            listingDeadline: 30
        )
        defer { gate.signal() }
        catalog.reload()
        let startedFirst = await eventually(within: 5) { calls.withLock { $0 } == 1 }
        XCTAssertTrue(startedFirst, "the first listing never started")

        catalog.reload()   // waits behind the first
        catalog.reload()   // replaces the one that waits
        gate.signal()
        let waited = await catalog.waitUntilListed(limit: 10)

        XCTAssertTrue(waited)
        XCTAssertEqual(calls.withLock { $0 }, 2, "the listing that was replaced while it waited should not have run")
        XCTAssertEqual(catalog.listingCount, 1, "only the last listing is published")
    }

    /// One listing that never returns does not stop the catalog from listing again: the queue gives up on it
    /// after its deadline and goes on. Without the deadline the next listing waits behind the hung one for the
    /// rest of the session, and `VoiceCatalog.shared` would never refresh again.
    func testAListingThatNeverReturnsIsGivenUpOnAndTheNextOneIsListed() async {
        let gate = DispatchSemaphore(value: 0)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let catalog = VoiceCatalog(
            notificationCenter: NotificationCenter(),
            listVoices: listerHeldOnItsFirstCall(gate: gate, calls: calls),
            listingDeadline: 0.3
        )
        defer { gate.signal() }
        catalog.reload()
        let startedFirst = await eventually(within: 5) { calls.withLock { $0 } == 1 }
        XCTAssertTrue(startedFirst, "the first listing never started")
        let hungWaited = await catalog.waitUntilListed(limit: 5)
        XCTAssertTrue(hungWaited, "the hung listing should have been given up on by its deadline")
        XCTAssertFalse(catalog.isLoaded, "a listing that gave up lists nothing")

        catalog.reload()
        let waited = await catalog.waitUntilListed(limit: 5)

        XCTAssertTrue(waited)
        XCTAssertTrue(catalog.isLoaded, "the next listing never ran behind the hung one")
        XCTAssertEqual(catalog.listingCount, 1)
    }

    /// Waiting for a listing that does not end has a limit, and says that it passed. Without the limit the wait
    /// lasts as long as the listing's own deadline (here eight seconds) and answers as if it had been listed.
    func testWaitingForAListingThatDoesNotEndGivesUpAtItsLimit() async {
        let gate = DispatchSemaphore(value: 0)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let catalog = VoiceCatalog(
            notificationCenter: NotificationCenter(),
            listVoices: listerHeldOnItsFirstCall(gate: gate, calls: calls),
            listingDeadline: 8
        )
        defer { gate.signal() }
        catalog.reload()
        let started = Date()

        let waited = await catalog.waitUntilListed(limit: 0.3)

        XCTAssertFalse(waited, "the limit passed before the listing ended")
        XCTAssertLessThan(Date().timeIntervalSince(started), 4, "the wait ran past its limit")
        XCTAssertFalse(catalog.isLoaded)
    }

    /// The voices for a language are those whose language starts with its
    /// code; no language, or an empty one, gives every voice.
    func testTheVoicesForALanguageAreThoseOfThatLanguage() async throws {
        let voices = Self.sampleVoices
        let catalog = VoiceCatalog(notificationCenter: NotificationCenter(), listVoices: { voices })
        catalog.loadIfNeeded()
        await catalog.waitUntilListed()
        let language = try XCTUnwrap(catalog.languages.first)

        XCTAssertEqual(catalog.voices(forLanguage: nil).count, catalog.voices.count)
        XCTAssertEqual(catalog.voices(forLanguage: "").count, catalog.voices.count)
        XCTAssertFalse(catalog.voices(forLanguage: language).isEmpty)
        XCTAssertTrue(catalog.voices(forLanguage: language).allSatisfy { $0.language.hasPrefix(language) })
        XCTAssertEqual(catalog.voices(forLanguage: "zz"), [])
    }

    /// The installed voices the app offers leave out novelty voices and run
    /// by name, as the voice pickers always listed them.
    func testTheInstalledVoicesLeaveOutNoveltyVoicesAndRunByName() {
        let voices = VoiceCatalog.installedVoices()

        XCTAssertFalse(voices.isEmpty)
        XCTAssertFalse(voices.contains { $0.voiceTraits.contains(.isNoveltyVoice) })
        XCTAssertEqual(voices.map(\.name), voices.map(\.name).sorted())
    }

    // MARK: - Settings

    /// Settings offers the catalog's voices for the language chosen, and a
    /// change of language filters that list without listing voices again.
    func testSettingsOffersTheCatalogsVoicesWithoutListingThem() async throws {
        let lister = CountingVoiceLister(Self.sampleVoices)
        let catalog = VoiceCatalog(notificationCenter: NotificationCenter(), listVoices: lister.list)
        catalog.loadIfNeeded()
        await catalog.waitUntilListed()
        let settings = try makeSettings(catalog: catalog)
        let language = try XCTUnwrap(catalog.languages.first)

        settings.selectedLanguage = language
        settings.refreshVoices()
        XCTAssertEqual(settings.availableVoices, catalog.voices(forLanguage: language))
        XCTAssertEqual(settings.availableLanguages, catalog.languages)
        settings.selectedLanguage = ""
        settings.refreshVoices()

        XCTAssertEqual(settings.availableVoices, catalog.voices)
        XCTAssertEqual(lister.calls, 1, "Settings listed the voices")
    }

    /// When the catalog's list arrives after Settings started, as it does at
    /// launch, Settings offers it, and chooses its first voice when no voice
    /// is chosen yet.
    func testSettingsTakesTheListWhenItArrivesAndChoosesADefaultVoice() async throws {
        let voices = Self.sampleVoices
        let catalog = VoiceCatalog(notificationCenter: NotificationCenter(), listVoices: { voices })
        let settings = try makeSettings(catalog: catalog)
        settings.selectedLanguage = ""
        settings.observeVoiceCatalog()
        XCTAssertEqual(settings.availableVoices, [])
        XCTAssertEqual(settings.selectedVoiceID, "")

        catalog.loadIfNeeded()
        await catalog.waitUntilListed()

        XCTAssertEqual(settings.availableVoices, catalog.voices)
        XCTAssertEqual(settings.selectedVoiceID, catalog.voices.first?.identifier)
    }

    // MARK: - Launch

    /// A launch whose preferences and config.json name no voice, the
    /// first, lists the voices at once and chooses the first as the
    /// default, saving it, as every launch used to.
    func testTheFirstLaunchListsTheVoicesAtOnceToChooseADefault() throws {
        let lister = CountingVoiceLister(Self.sampleVoices)
        let catalog = VoiceCatalog(notificationCenter: NotificationCenter(), listVoices: lister.list)
        let configURL = try makeConfigFileURL()
        let defaults = try isolatedDefaults()
        // Every language, so the first voice listed is the one offered first.
        defaults.set("", forKey: "selectedLanguage")

        let settings = try launchSettings(defaults: defaults, configURL: configURL, catalog: catalog)

        XCTAssertEqual(lister.calls, 1)
        XCTAssertEqual(settings.selectedVoiceID, Self.sampleVoices.first?.identifier)
        XCTAssertEqual(makeConfigService(fileURL: configURL).config.selectedVoiceID, Self.sampleVoices.first?.identifier)
    }

    /// A first launch whose listing never answers, as the iPhone simulator's
    /// speech service did on a GitHub runner (TL33), goes on once its launch
    /// deadline passes, with no voice listed or chosen, and Settings chooses
    /// the default voice when the next listing, off the main thread, brings
    /// the list. Without the deadline the launch waited on the main thread
    /// for ever, and the iPhone's test host never let XCTest connect.
    func testAFirstLaunchWhoseListingNeverAnswersGoesOnAndChoosesTheVoiceLater() async throws {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let catalog = VoiceCatalog(
            notificationCenter: NotificationCenter(),
            listVoices: listerHeldOnItsFirstCall(gate: gate, calls: calls, thenListing: Self.sampleVoices),
            launchListingDeadline: 0.3
        )
        let defaults = try isolatedDefaults()
        // Every language, so the first voice listed is the one offered first.
        defaults.set("", forKey: "selectedLanguage")
        let started = Date()

        let settings = try launchSettings(defaults: defaults, configURL: try makeConfigFileURL(), catalog: catalog)

        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "the launch waited for a listing that never answers")
        XCTAssertEqual(calls.withLock { $0 }, 1, "the launch did not ask for the voices")
        XCTAssertFalse(catalog.isLoaded, "a listing that gave up lists nothing")
        XCTAssertEqual(settings.selectedVoiceID, "", "a voice was chosen with nothing listed")

        catalog.loadIfNeeded()
        let listed = await catalog.waitUntilListed(limit: 5)

        XCTAssertTrue(listed, "the listing off the main thread never came")
        XCTAssertEqual(calls.withLock { $0 }, 2)
        XCTAssertEqual(
            settings.selectedVoiceID, Self.sampleVoices.first?.identifier,
            "the default voice was not chosen when the list came"
        )
    }

    /// Any other launch lists no voices: the catalog lists them later, off
    /// the main thread, and Settings offers them when they arrive, keeping
    /// the voice the preferences name.
    func testALaunchThatNamesAVoiceListsNone() async throws {
        let lister = CountingVoiceLister(Self.sampleVoices)
        let catalog = VoiceCatalog(notificationCenter: NotificationCenter(), listVoices: lister.list)
        let defaults = try isolatedDefaults()
        defaults.set("com.example.voice.named", forKey: "selectedVoiceID")
        defaults.set("", forKey: "selectedLanguage")

        let settings = try launchSettings(defaults: defaults, configURL: try makeConfigFileURL(), catalog: catalog)
        XCTAssertEqual(lister.calls, 0, "the launch listed the voices")
        XCTAssertEqual(settings.availableVoices, [])

        catalog.loadIfNeeded()
        await catalog.waitUntilListed()

        XCTAssertEqual(lister.calls, 1)
        XCTAssertEqual(settings.availableVoices, catalog.voices)
        XCTAssertEqual(settings.selectedVoiceID, "com.example.voice.named")
    }

    // MARK: - Finding One Voice

    /// A lookup the speech service does not answer gives up at its deadline,
    /// says it waits for the service, and does not ask again while it waits;
    /// the late answer is kept, told of on the main queue, and found at once
    /// after. Without the deadline a lookup waited on its caller's thread, the
    /// main thread, as long as the service took: 2 minutes 20 seconds in the
    /// iPhone tests of train 1201-0330.
    func testALookupTheServiceDoesNotAnswerGivesUpAtItsDeadlineAndKeepsTheLateAnswer() async throws {
        let voice = try XCTUnwrap(Self.sampleVoices.first)
        let service = GatedVoiceService(naming: voice)
        defer { service.answer() }
        let lookup = VoiceLookup(deadline: 0.3, askService: service.ask)
        let started = Date()

        let first = lookup.voice(.identifier(voice.identifier))
        let again = lookup.voice(.identifier(voice.identifier))

        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "the lookup waited past its deadline")
        guard case .waitingForTheService = first, case .waitingForTheService = again else {
            return XCTFail("a lookup the service did not answer gave an answer: \(first), \(again)")
        }
        // The service's thread records its question once it runs, which a loaded runner can delay past the deadline.
        let askedOnce = await eventually(within: 5) { service.questions == [.identifier(voice.identifier)] }
        XCTAssertTrue(askedOnce, "the service was asked \(service.questions), not once for the voice")

        let toldLate = expectation(forNotification: VoiceLookup.answeredLateNotification, object: lookup)
        service.answer()
        await fulfillment(of: [toldLate], timeout: 10)

        guard case .answered(let found) = lookup.voice(.identifier(voice.identifier)) else {
            return XCTFail("the late answer was not kept")
        }
        XCTAssertEqual(found?.identifier, voice.identifier)
        XCTAssertEqual(service.questions.count, 1, "the voice the service named late was asked for again")
    }

    /// A voice the catalog listed is found at once, without asking the speech
    /// service; one it did not list is asked for. The app's catalog tells the
    /// app's lookup of each list, so a reader opening never asks the service
    /// for a voice chosen from that list.
    func testAVoiceTheCatalogListedIsFoundWithoutAskingTheService() async throws {
        let voices = Self.sampleVoices
        let listed = try XCTUnwrap(voices.first)
        let service = GatedVoiceService(naming: nil)
        service.answer()
        let lookup = VoiceLookup(deadline: 5, askService: service.ask)
        let catalog = VoiceCatalog(feeding: lookup, notificationCenter: NotificationCenter(), listVoices: { voices })
        catalog.loadIfNeeded()
        await catalog.waitUntilListed()

        XCTAssertEqual(lookup.answeredVoice(.identifier(listed.identifier))?.identifier, listed.identifier)
        XCTAssertEqual(service.questions, [], "a voice the catalog listed was asked of the service")
        XCTAssertNil(lookup.answeredVoice(.identifier("com.example.voice.unlisted")))
        XCTAssertEqual(service.questions, [.identifier("com.example.voice.unlisted")])
    }

    /// Speech made while the speech service does not answer is made at once,
    /// with no voice of its own, so the system's default speaks; it asks for
    /// the saved voice alone, not for US English as well, and takes the saved
    /// voice when the service names it. Before the lookup a reader opening
    /// asked the service on the main thread and waited for it: 2 minutes 20
    /// seconds in the iPhone tests of train 1201-0330, so XCTest could not read
    /// the reader's screen.
    func testSpeechMadeWhileTheServiceDoesNotAnswerIsMadeAtOnceAndTakesTheSavedVoiceLater() async throws {
        let saved = try XCTUnwrap(Self.sampleVoices.first)
        let service = GatedVoiceService(naming: saved)
        defer { service.answer() }
        let defaults = try isolatedDefaults()
        defaults.set(saved.identifier, forKey: "selectedVoiceID")
        let started = Date()

        let speech = SpeechService(userDefaults: defaults, voiceLookup: VoiceLookup(deadline: 0.3, askService: service.ask))

        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "making speech waited for the speech service")
        XCTAssertNil(speech.currentVoice, "speech took a voice the service never named")
        // The service's thread records its question once it runs, which a loaded runner can delay past the deadline.
        let askedForTheSavedVoice = await eventually(within: 5) { service.questions == [.identifier(saved.identifier)] }
        XCTAssertTrue(askedForTheSavedVoice, "speech asked the service \(service.questions), not for the saved voice alone")

        service.answer()
        let tookIt = await eventually(within: 10) { speech.currentVoice?.identifier == saved.identifier }

        XCTAssertTrue(tookIt, "speech did not take the saved voice when the service named it")
    }

    /// Speech made with no voice saved, as a test host's first reader is, while
    /// the speech service does not answer, is made at once with no voice of its
    /// own, so the system's default speaks; it asks for US English once, and
    /// speech made after the service named it takes it at once, without asking
    /// again. This is the question that froze the reader in the iPhone tests of
    /// train 1201-0330 for 2 minutes 20 seconds, when speech asked it on the
    /// main thread with no deadline (`AVSpeechSynthesisVoice(language:)`).
    func testSpeechMadeWithNoVoiceSavedWhileTheServiceDoesNotAnswerIsMadeAtOnce() async throws {
        // The voice the service names for US English: any installed voice stands in for it.
        let usEnglish = try XCTUnwrap(Self.sampleVoices.first)
        let service = GatedVoiceService(naming: usEnglish)
        defer { service.answer() }
        let defaults = try isolatedDefaults()
        let lookup = VoiceLookup(deadline: 0.3, askService: service.ask)
        let fallback = VoiceLookup.Question.language(SpeechService.fallbackVoiceLanguage)
        let started = Date()

        let speech = SpeechService(userDefaults: defaults, voiceLookup: lookup)

        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "making speech waited for the speech service")
        XCTAssertNil(speech.currentVoice, "speech took a voice the service never named")
        // The service's thread records its question once it runs, which a loaded runner can delay past the deadline.
        let askedForUSEnglish = await eventually(within: 5) { service.questions == [fallback] }
        XCTAssertTrue(askedForUSEnglish, "speech asked the service \(service.questions), not for US English alone")

        let toldLate = expectation(forNotification: VoiceLookup.answeredLateNotification, object: lookup)
        service.answer()
        await fulfillment(of: [toldLate], timeout: 10)
        let later = SpeechService(userDefaults: defaults, voiceLookup: lookup)

        XCTAssertEqual(later.currentVoice?.identifier, usEnglish.identifier, "speech made after the late answer did not take US English")
        XCTAssertEqual(service.questions, [fallback], "speech made after the late answer asked the service again")
    }

    /// A late answer of no voice is not told of, so speech does not ask the
    /// service again. Told of, it had speech look the saved voice up again
    /// (`SpeechService.applySavedVoice()`), which a service slower than the
    /// deadline answered late again, round after round, each round holding
    /// the main thread for the deadline, for as long as the service stayed
    /// slow. Any voice not installed on the device is answered so, such as a
    /// book's own voice that sync brings from the Mac. The question is asked
    /// again when it is next looked up, as one the service named no voice for
    /// always was.
    func testALateAnswerOfNoVoiceIsNotToldOfSoSpeechDoesNotAskAgain() async throws {
        let notInstalled = "com.example.voice.not-installed"
        let question = VoiceLookup.Question.identifier(notInstalled)
        let service = GatedVoiceService(naming: nil)
        defer { service.answer() }
        let defaults = try isolatedDefaults()
        defaults.set(notInstalled, forKey: "selectedVoiceID")
        let lookup = VoiceLookup(deadline: 0.3, askService: service.ask)
        let notices = OSAllocatedUnfairLock(initialState: 0)
        let watcher = NotificationCenter.default.publisher(for: VoiceLookup.answeredLateNotification, object: lookup)
            .sink { _ in notices.withLock { $0 += 1 } }
        defer { watcher.cancel() }

        let speech = SpeechService(userDefaults: defaults, voiceLookup: lookup)
        // The service's thread records its question once it runs, which a loaded runner can delay past the deadline.
        let asked = await eventually(within: 5) { service.questions == [question] }
        XCTAssertTrue(asked, "speech asked the service \(service.questions), not for the saved voice alone")

        service.answer()
        // Two seconds for a notice to come on the main queue and for speech to ask again on it; neither may happen.
        let askedAgain = await eventually(within: 2) { notices.withLock { $0 } > 0 || service.questions.count > 1 }

        XCTAssertFalse(
            askedAgain,
            "a late answer of no voice was told of \(notices.withLock { $0 }) times, and speech asked the service \(service.questions)"
        )
        XCTAssertNil(speech.currentVoice, "speech took a voice the service never named")
        guard case .answered(let found) = lookup.voice(question) else {
            return XCTFail("the lookup still waits for a question the service has answered")
        }
        XCTAssertNil(found, "the lookup found a voice the service never named")
        XCTAssertEqual(service.questions, [question, question], "a question the service named no voice for was not asked again")
    }

    /// A late answer gives a book its own voice again: on the lookup's notice
    /// speech takes the saved voice (`SpeechService.applySavedVoice()`), and
    /// the reader then gives the book its own, which takes priority, as after
    /// a change in Settings. So a book whose voice the service had not named
    /// as its reader opened is read in it once the service names it. Without
    /// the reader's subscription speech kept the voice it had.
    func testALateAnswerGivesABookItsOwnVoiceAgain() throws {
        // Not the voice saved, which speech takes on the same notice, so that only the reader can give the book's.
        let saved = UserDefaults.standard.string(forKey: "selectedVoiceID")
        let voices = Self.sampleVoices.filter { $0.identifier != saved }
        let ownVoice = try XCTUnwrap(voices.first, "needs two installed voices besides the one saved")
        let otherVoice = try XCTUnwrap(voices.dropFirst().first, "needs two installed voices besides the one saved")
        let reader = try makeReader(ofABookWithItsOwnVoice: ownVoice)
        defer { reader.close() }
        XCTAssertEqual(reader.speechService.currentVoice?.identifier, ownVoice.identifier, "the reader did not open in the book's voice")

        // Speech has another voice, as when the service had not named the book's yet as the reader opened.
        reader.speechService.currentVoice = otherVoice
        NotificationCenter.default.post(name: VoiceLookup.answeredLateNotification, object: reader.speechService.voiceLookup)

        XCTAssertEqual(
            reader.speechService.currentVoice?.identifier,
            ownVoice.identifier,
            "the reader did not give the book its own voice again when its lookup told of a late answer"
        )
    }

    // MARK: - Fixtures

    /// A Settings model launched the way the app launches it, on `defaults`
    /// and a config.json of its own at `configURL`; its file watcher stops
    /// when the test ends.
    private func launchSettings(defaults: UserDefaults, configURL: URL, catalog: VoiceCatalog) throws -> SettingsViewModel {
        let service = makeConfigService(fileURL: configURL)
        addTeardownBlock { service.shutdown() }
        return SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: true,
            userDefaults: defaults,
            configService: service,
            voiceCatalog: catalog
        )
    }

    /// A few of this Mac's own voices, in the catalog's order.
    private static let sampleVoices: [AVSpeechSynthesisVoice] = Array(VoiceCatalog.installedVoices().prefix(4))

    /// A reader of a short text book whose own voice is `voice`, in a folder of
    /// this test's own, with a library and settings of its own and its renders
    /// held, so that nothing is rendered or spoken.
    private func makeReader(ofABookWithItsOwnVoice voice: AVSpeechSynthesisVoice) throws -> ReaderViewModel {
        let file = try makeSandboxDirectory("VoiceLookupReader").appendingPathComponent("own-voice.txt")
        try Data("A book read in a voice of its own.".utf8).write(to: file)
        let book = Book(
            title: "Own Voice",
            format: .txt,
            filePath: file.path,
            md5Hash: UUID().uuidString,
            localVoiceID: voice.identifier
        )
        let library = LibraryViewModel()
        library.library = Library(books: [book])
        return ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false),
            renderScheduler: HeldRenderQueue()
        )
    }

    /// A Settings model of this test's own: isolated preferences and
    /// config.json, and `catalog` for its voices.
    private func makeSettings(catalog: VoiceCatalog) throws -> SettingsViewModel {
        SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: false,
            userDefaults: try isolatedDefaults(),
            configService: makeConfigService(fileURL: try makeConfigFileURL()),
            voiceCatalog: catalog
        )
    }
}

/// Lists a fixed set of voices for a catalog and counts the listings, and
/// how many ran on the main thread. Every field is accessed under the lock,
/// so the catalog's background listing and the test can share it.
private final class CountingVoiceLister: @unchecked Sendable {
    private let lock = NSLock()
    private var listed: [AVSpeechSynthesisVoice]
    private var callCount = 0
    private var mainThreadCallCount = 0

    /// A lister of `voices`.
    init(_ voices: [AVSpeechSynthesisVoice]) {
        listed = voices
    }

    /// The voices the next listing gives.
    var voices: [AVSpeechSynthesisVoice] {
        get { lock.withLock { listed } }
        set { lock.withLock { listed = newValue } }
    }

    /// How many listings ran.
    var calls: Int {
        lock.withLock { callCount }
    }

    /// How many listings ran on the main thread.
    var callsOnTheMainThread: Int {
        lock.withLock { mainThreadCallCount }
    }

    /// Lists the voices, as `VoiceCatalog` asks off the main thread.
    var list: @Sendable () -> [AVSpeechSynthesisVoice] {
        { [self] in
            lock.withLock {
                callCount += 1
                if Thread.isMainThread { mainThreadCallCount += 1 }
                return listed
            }
        }
    }
}

/// A speech service for `VoiceLookup` that answers only once the test lets it
/// (`answer()`), or after twenty seconds so that no test holds a thread for
/// ever, naming `voice` for every question; it records each question asked.
/// Every field is accessed under the lock, so the lookup's threads and the
/// test can share it.
private final class GatedVoiceService: @unchecked Sendable {
    private let lock = NSLock()
    /// The questions asked, in order.
    private var asked: [VoiceLookup.Question] = []
    /// Whether the test has let the service answer.
    private var isOpen = false
    /// Wakes a question waiting once the test lets the service answer.
    private let gate = DispatchSemaphore(value: 0)
    /// The voice named for every question.
    private let voice: AVSpeechSynthesisVoice?

    /// A service that names `voice`, nil for none, once let.
    init(naming voice: AVSpeechSynthesisVoice?) {
        self.voice = voice
    }

    /// The questions asked so far, in order.
    var questions: [VoiceLookup.Question] {
        lock.withLock { asked }
    }

    /// Lets every question waiting, and every later one, be answered.
    func answer() {
        lock.withLock { isOpen = true }
        gate.signal()
    }

    /// Answers a question once the test lets the service answer, as
    /// `VoiceLookup` asks on a thread of its own.
    var ask: @Sendable (VoiceLookup.Question) -> AVSpeechSynthesisVoice? {
        { [self] question in
            let open = lock.withLock { () -> Bool in
                asked.append(question)
                return isOpen
            }
            if !open {
                _ = gate.wait(timeout: .now() + 20)
                // Passes the wake-up on to the next question waiting, if any.
                gate.signal()
            }
            return voice
        }
    }
}
