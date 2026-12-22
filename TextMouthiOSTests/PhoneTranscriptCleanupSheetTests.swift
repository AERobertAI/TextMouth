import SwiftUI
import UIKit
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The iPhone's Clean Up sheet as a cleanup fails (FR96), hosted as the app draws it: VoiceOver is sent to the reason, which
/// it reads as it lands, so the app says the reason itself only where VoiceOver never landed, and it is heard once.
///
/// No VoiceOver runs here: the app is told that it does (`VoiceOverLanding.voiceOverRuns`), a landing is posted as UIKit
/// posts one, and what the app says is kept instead of spoken. Where VoiceOver really goes is heard in
/// `CleanUpTranscriptUITests`. Nothing plays, and the one transcript is in the test's own data folder.
@MainActor
final class PhoneTranscriptCleanupSheetTests: XCTestCase {
    /// The book's title, which no other test's book has: why its cleanup failed names it.
    private static let title = "Sluice Inspection"
    /// What happened, in order: VoiceOver sent on its way, the listener's press, and each thing the app said of the book.
    private var events: [String] = []
    /// Whether the book is being transcribed again, which is why its cleanup fails.
    private var isTranscribing = false
    /// The library, which the sheet's model holds weakly.
    private var library: LibraryViewModel?
    /// The window a test opened.
    private var window: UIWindow?
    /// What the tests replace, put back as each ends.
    private var saved: (@MainActor () -> Void)?

    override func setUp() async throws {
        try await super.setUp()
        let runs = VoiceOverLanding.voiceOverRuns, schedule = PhoneAnnouncer.schedule, poster = VoiceOverAnnouncer.poster
        saved = {
            VoiceOverLanding.shared.listenerActed()
            VoiceOverLanding.voiceOverRuns = runs
            PhoneAnnouncer.schedule = schedule
            VoiceOverAnnouncer.poster = poster
        }
        VoiceOverLanding.voiceOverRuns = { true }
        // What is to be said later is said at once: the order of events, not a clock, tells why it was said.
        PhoneAnnouncer.schedule = { _, work in work() }
        VoiceOverAnnouncer.poster = { [weak self] announcement, _ in
            // An earlier test's words can still come due here.
            if announcement.message.contains(Self.title) { self?.events.append(announcement.message) }
        }
    }

    override func tearDown() async throws {
        saved?()
        window?.isHidden = true
        window = nil
        library = nil
        try await super.tearDown()
    }

    /// Shows `view` in a phone-sized window of the app's scene.
    private func show(_ view: some View) throws -> UIWindow {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "The test host has no window scene"
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        self.window = window
        return window
    }

    /// The model of the sheet over an audiobook whose transcript one rule changes. Its cleanup fails while `isTranscribing`.
    private func makeModel() throws -> TranscriptCleanupSheetModel {
        let book = Book(
            title: Self.title, format: .audio, filePath: "/Users/reader/\(Self.title).wav", md5Hash: UUID().uuidString,
            tmbDirectoryName: "PhoneCleanupSheet-\(UUID().uuidString).tmb"
        )
        let package = book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        _ = try TranscriptStore.write(TranscriptFixtures.twoFiles, into: package)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        self.library = library
        let rules = TranscriptCleanupRuleSet(version: 1, date: "2026-12-21", rules: [
            TranscriptCleanupRule(pattern: "ferry", replacement: "launch", wholeWord: true, evidence: 0, note: nil)
        ])
        let lookup = TranscriptCleanupRuleFile.Lookup(rules: rules, source: .builtIn, userCopy: .none, builtInVersion: 1)
        return TranscriptCleanupSheetModel(book: book, library: library, services: TranscriptCleanupServices(
            loadRules: { lookup },
            requestRulesDownload: {},
            editRules: { _ in nil },
            isTranscribing: { [weak self] _ in self?.isTranscribing == true },
            pauseTextEdit: { _ in false },
            resumeTextEdit: { _ in },
            announce: { [weak self] message, _ in self?.events.append(message) }
        ))
    }

    /// A cleanup fails, and VoiceOver is sent to the reason with nothing said. The listener presses something before
    /// VoiceOver is there, which ends its way: only then does the app say the reason, once.
    func testWhyACleanupFailedIsSaidOnlyWhereVoiceOverNeverLanded() async throws {
        let model = try makeModel()
        _ = try show(PhoneTranscriptCleanupSheet(model: model))
        let isReady = await eventually(timeout: 20) { model.canApply }
        XCTAssertTrue(isReady, "The sheet never showed what the rule changes: \(model.phase)")
        VoiceOverLanding.voiceOverRuns = { [weak self] in
            guard let self, !self.events.contains("sent") else { return true }
            self.events.append("sent")
            // A turn later: after all that the failure itself does, and before VoiceOver's way ends for want of time.
            DispatchQueue.main.async { [weak self] in
                self?.events.append("pressed")
                VoiceOverLanding.shared.listenerActed()
            }
            return true
        }

        isTranscribing = true
        await model.apply()

        guard case .failed(let reason) = model.phase else { return XCTFail("The cleanup did not fail: \(model.phase)") }
        _ = await eventually(timeout: 20) { self.events.count >= 3 }
        XCTAssertEqual(events, ["sent", "pressed", reason])
    }

    /// Where VoiceOver lands on what it was sent to, it reads that, and nothing is due in its place, then or later.
    func testNothingIsDueWhereVoiceOverLanded() async throws {
        let window = try show(Text(Self.title))
        try XCTSkipUnless(
            window.windowScene?.activationState == .foregroundActive, "The test host's scene is not active, so no landing counts in it"
        )
        let place = try XCTUnwrap(window.rootViewController?.view)
        let target = VoiceOverLanding.Target(holds: { $0 === place }, ask: {})
        VoiceOverLanding.shared.arrive(
            at: target, waitForLanding: true, onLanding: { self.events.append("landed") }, unreached: { self.events.append("unreached") }
        )

        NotificationCenter.default.post(
            name: UIAccessibility.elementFocusedNotification, object: nil, userInfo: [UIAccessibility.focusedElementUserInfoKey: place]
        )

        let hasLanded = await eventually(timeout: 20) { !self.events.isEmpty }
        XCTAssertTrue(hasLanded, "The landing was not heard")
        VoiceOverLanding.shared.listenerActed()
        XCTAssertEqual(events, ["landed"])
    }

    /// What is due where VoiceOver never landed comes once, whether another arrival or the listener ended its way, and never
    /// with VoiceOver off, where there is nothing to reach.
    func testWhatIsDueWhereVoiceOverNeverLandedComesOnce() {
        let landing = VoiceOverLanding.shared
        let target = VoiceOverLanding.Target(holds: { _ in false }, ask: {})
        /// Sends VoiceOver to the target under `name`.
        func send(_ name: String) {
            landing.arrive(at: target, waitForLanding: true, unreached: { self.events.append(name) })
        }

        send("first")
        XCTAssertEqual(events, [])
        send("second")
        XCTAssertEqual(events, ["first"])
        landing.listenerActed()
        landing.listenerActed()
        XCTAssertEqual(events, ["first", "second"])

        VoiceOverLanding.voiceOverRuns = { false }
        send("with VoiceOver off")
        landing.listenerActed()
        XCTAssertEqual(events, ["first", "second"])
    }
}
