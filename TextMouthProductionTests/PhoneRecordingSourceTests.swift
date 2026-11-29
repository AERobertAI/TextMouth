import AVFoundation
import os
import XCTest
@testable import TextMouth

// MARK: - Stand-Ins for the Audio Session and the Engine

/// What a recording asked of the audio session and the engine, in order, kept
/// behind a lock since the source asks from its own actor.
private final class RecordingCallLog: Sendable {
    private let calls = OSAllocatedUnfairLock<[String]>(initialState: [])

    /// Every call so far, in order.
    var all: [String] {
        calls.withLock { $0 }
    }

    /// Notes `call`.
    func note(_ call: String) {
        calls.withLock { $0.append(call) }
    }
}

/// An audio session that changes nothing: it notes what it was asked, offers
/// the inputs a test gives it, and refuses to activate when told to, as the
/// system refuses during a call.
private final class FakeRecordingSession: PhoneRecordingSessioning {
    private let log: RecordingCallLog
    private let offered: Set<String>
    private let refusesActivation: Bool

    /// A session noting its calls in `log`, offering the inputs `offered`.
    init(log: RecordingCallLog, offered: Set<String> = ["built-in"], refusesActivation: Bool = false) {
        self.log = log
        self.offered = offered
        self.refusesActivation = refusesActivation
    }

    func setRecordingCategory() throws {
        log.note("category")
    }

    func activate() throws {
        log.note("activate")
        if refusesActivation {
            // '!int': the session is interrupted, as during a call.
            throw NSError(domain: NSOSStatusErrorDomain, code: 561_015_905)
        }
    }

    func chooseInput(uid: String?) throws -> Bool {
        log.note("choose \(uid ?? "any")")
        guard let uid else { return true }
        return offered.contains(uid)
    }

    func deactivate() {
        log.note("deactivate")
    }
}

/// An engine that opens no microphone: it notes its starts and stops, and one
/// whose name ends in "changes" tells of a change of hardware as it starts.
private final class FakeRecordingEngine: PhoneRecordingEngine {
    private let log: RecordingCallLog
    private let name: String
    private(set) var isRunning = false

    /// An engine named `name` in `log`.
    init(log: RecordingCallLog, name: String) {
        self.log = log
        self.name = name
    }

    func start(
        deliver: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        hardwareChanged: @escaping @Sendable () -> Void
    ) throws -> Double {
        log.note("start \(name)")
        isRunning = true
        if name.hasSuffix("changes") {
            hardwareChanged()
        }
        return 24_000
    }

    func stop() {
        log.note("stop \(name)")
        isRunning = false
    }
}

/// A count behind a lock, for the closures a test hands the source.
private final class LockedCounter: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)

    /// The count now.
    var value: Int {
        count.withLock { $0 }
    }

    /// Adds one and returns the count before.
    @discardableResult
    func next() -> Int {
        count.withLock { value in
            defer { value += 1 }
            return value
        }
    }
}

/// The inputs a made-up audio session offers, which a test changes as a
/// headset leaving would, and how often the screen was told of a change.
@MainActor
private final class FakeInputs {
    var ports: [PhoneRecordingPort]
    var routed: String?
    var changes = 0

    /// The inputs `ports`, the route's being `routed`.
    init(ports: [PhoneRecordingPort], routed: String?) {
        self.ports = ports
        self.routed = routed
    }
}

// MARK: - The Tests

/// The iPhone's microphone as a recording's source of audio, and its
/// Microphone list (FR53, phase R1), with stand-ins for the audio session and
/// the audio engine: what the source asks of each, and in which order, and
/// what the list makes of the session's inputs. Both are plain shared types,
/// so they are tested here, on the Mac; their system halves
/// (`PhoneSystemRecordingSession`, `PhoneInputEngine`, the list's `init()`)
/// are the iPhone's alone, and run only on an iPhone. No engine of the
/// system's is started and no microphone opened.
final class PhoneRecordingSourceTests: XCTestCase {

    /// A source over a session and engines that note their calls in `log`:
    /// each start gets a new engine, named "engine 0", "engine 1", in order.
    private func makeSource(
        log: RecordingCallLog,
        session: FakeRecordingSession? = nil,
        engineSuffix: String = "",
        hardwareChanges: LockedCounter = LockedCounter()
    ) -> PhoneRecordingAudioSource {
        let engines = LockedCounter()
        return PhoneRecordingAudioSource(
            session: session ?? FakeRecordingSession(log: log),
            makeEngine: { FakeRecordingEngine(log: log, name: "engine \(engines.next())\(engineSuffix)") },
            hardwareChanged: { _ = hardwareChanges.next() }
        )
    }

    // MARK: - The Source

    /// A run sets the record-and-play category, activates the session,
    /// prefers the chosen input, and only then starts the engine, whose rate
    /// it returns.
    func testARunPreparesTheSessionThenStartsTheEngine() async throws {
        let log = RecordingCallLog()
        let source = makeSource(log: log)

        let rate = try await source.run(deviceID: "built-in") { _ in }

        XCTAssertEqual(rate, 24_000)
        XCTAssertEqual(log.all, ["category", "activate", "choose built-in", "start engine 0"])
        let running = await source.isRunning
        XCTAssertTrue(running)
    }

    /// An input that is no longer offered fails the run as a microphone that
    /// is not there, before any engine starts; nil lets the system choose.
    func testAnInputThatIsNotOfferedFailsTheRun() async throws {
        let log = RecordingCallLog()
        let source = makeSource(log: log)

        do {
            _ = try await source.run(deviceID: "airpods") { _ in }
            XCTFail("recording started from an input that is not offered")
        } catch let error as RecordingCaptureError {
            XCTAssertEqual(error, .deviceUnavailable)
        }
        XCTAssertEqual(log.all, ["category", "activate", "choose airpods"])
        let running = await source.isRunning
        XCTAssertFalse(running)

        _ = try await source.run(deviceID: nil) { _ in }
        XCTAssertEqual(Array(log.all.suffix(4)), ["category", "activate", "choose any", "start engine 0"])
    }

    /// While the session cannot be activated, as during a call, the run
    /// fails as a recording that did not start, no engine is made, and
    /// closing lets go of nothing, since nothing was taken.
    func testASessionThatCannotActivateFailsTheRun() async throws {
        let log = RecordingCallLog()
        let source = makeSource(log: log, session: FakeRecordingSession(log: log, refusesActivation: true))

        do {
            _ = try await source.run(deviceID: "built-in") { _ in }
            XCTFail("recording started during a call")
        } catch let error as RecordingCaptureError {
            XCTAssertEqual(error, .didNotStart("NSOSStatusErrorDomain 561015905"))
        }
        XCTAssertEqual(log.all, ["category", "activate"])
        await source.close()
        XCTAssertEqual(log.all, ["category", "activate"])
    }

    /// A second run starts afresh: the engine the system stopped is let go,
    /// and a new one reads the input as it is now.
    func testASecondRunStartsANewEngine() async throws {
        let log = RecordingCallLog()
        let source = makeSource(log: log)
        _ = try await source.run(deviceID: "built-in") { _ in }

        _ = try await source.run(deviceID: "built-in") { _ in }

        XCTAssertEqual(Array(log.all.suffix(5)), ["stop engine 0", "category", "activate", "choose built-in", "start engine 1"])
    }

    /// Halt stops the engine and keeps the session, as a paused take does;
    /// close lets the session go, once.
    func testHaltKeepsTheSessionAndCloseLetsItGo() async throws {
        let log = RecordingCallLog()
        let source = makeSource(log: log)
        _ = try await source.run(deviceID: "built-in") { _ in }

        await source.halt()
        XCTAssertEqual(log.all.last, "stop engine 0")
        XCTAssertFalse(log.all.contains("deactivate"), "Pause let the audio session go")
        let running = await source.isRunning
        XCTAssertFalse(running)

        await source.close()
        await source.close()
        XCTAssertEqual(log.all.filter { $0 == "deactivate" }.count, 1)
    }

    /// The engine stopping itself over a change of hardware reaches whoever
    /// the source was told to tell.
    func testAChangeOfHardwareIsPassedOn() async throws {
        let log = RecordingCallLog()
        let changes = LockedCounter()
        let source = makeSource(log: log, engineSuffix: " changes", hardwareChanges: changes)

        _ = try await source.run(deviceID: "built-in") { _ in }

        XCTAssertEqual(changes.value, 1)
    }

    /// The source records a whole take through the iPhone's backend: the
    /// session is prepared at Record, kept through Pause, and let go at Stop.
    func testTheBackendDrivesTheSourceThroughATake() async throws {
        let log = RecordingCallLog()
        let backend = AudioEngineRecordingBackend(source: makeSource(log: log), minimumFreeSpace: 0, freeSpace: { _ in nil })
        let url = try RecordingAudioFixtures.makeTakesFolder(for: self).appendingPathComponent("Take.caf")

        try await backend.start(deviceID: "built-in", writingTo: url) { _ in }
        await backend.pause()
        try await backend.resume()
        try await backend.stop()

        XCTAssertEqual(log.all, [
            "category", "activate", "choose built-in", "start engine 0",
            "stop engine 0",
            "category", "activate", "choose built-in", "start engine 1",
            "stop engine 1", "deactivate",
        ])
    }

    // MARK: - The Microphone List

    /// The catalog lists the session's inputs under iOS's names, a
    /// call-quality headset saying so, uses the route's input when none was
    /// chosen, and tells the screen of a change.
    @MainActor
    func testTheCatalogListsTheSessionsInputs() {
        let inputs = FakeInputs(
            ports: [
                PhoneRecordingPort(uid: "built-in", name: "iPhone Microphone", kind: .builtIn),
                PhoneRecordingPort(uid: "kit", name: "Car Kit", kind: .bluetoothCallQuality),
            ],
            routed: "kit"
        )
        let catalog = PhoneRecordingInputCatalog(ports: { inputs.ports }, routedInput: { inputs.routed })

        XCTAssertEqual(catalog.devices().map(\.name), ["iPhone Microphone", "Car Kit, call quality"])
        XCTAssertEqual(catalog.systemDefaultDeviceID(), "kit")
        XCTAssertNil(catalog.routeSubscription, "a catalog a test made followed the system's audio route")

        inputs.ports.removeLast()
        inputs.routed = nil
        catalog.onChange = { inputs.changes += 1 }
        catalog.onChange?()
        XCTAssertEqual(inputs.changes, 1)
        XCTAssertEqual(catalog.devices().map(\.id), ["built-in"])
        XCTAssertEqual(catalog.systemDefaultDeviceID(), "built-in")
    }

    /// The Record screen's model over the iPhone's list: it opens on the
    /// route's input, and a headset that connects is listed under its
    /// call-quality name and said to be there.
    @MainActor
    func testTheRecordScreenReadsTheIPhonesList() async throws {
        let inputs = FakeInputs(
            ports: [PhoneRecordingPort(uid: "built-in", name: "iPhone Microphone", kind: .builtIn)],
            routed: "built-in"
        )
        let catalog = PhoneRecordingInputCatalog(ports: { inputs.ports }, routedInput: { inputs.routed })
        let announcements = SentenceLog()
        let model = RecordingWindowModel(
            service: RecordingService(
                backend: FakeCaptureBackend(),
                permission: FakeMicrophonePermission(.authorized).permission,
                takesFolder: try RecordingAudioFixtures.makeTakesFolder(for: self),
                pollInterval: nil
            ),
            catalog: catalog,
            store: makeSandboxedPreferences("recording-phone-list"),
            saver: FakeRecordingSaver().saver,
            folderPaths: { [] },
            announce: { announcements.sentences.append($0) },
            openBook: { _ in },
            announcementLead: .zero,
            pauseReaders: { 0 },
            offersLevelAnnouncements: false
        )

        XCTAssertEqual(model.selectedDevice?.name, "iPhone Microphone")
        XCTAssertEqual(model.status, "Ready to record from iPhone Microphone.")

        inputs.ports.append(PhoneRecordingPort(uid: "kit", name: "Car Kit", kind: .bluetoothCallQuality))
        catalog.onChange?()

        XCTAssertEqual(model.devices.map(\.name), ["iPhone Microphone", "Car Kit, call quality"])
        XCTAssertEqual(model.selectedDevice?.name, "iPhone Microphone", "a headset that connected took the place of the microphone in use")
        XCTAssertEqual(
            announcements.sentences.last,
            "Car Kit, call quality was connected; choose it in the Microphone pop-up to record from it."
        )
    }
}
