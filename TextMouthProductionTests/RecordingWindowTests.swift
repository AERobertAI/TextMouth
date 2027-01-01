import AppKit
import SwiftUI
import XCTest
@testable import TextMouth

/// The Record window (FR04), as VoiceOver, a braille display, and the
/// keyboard meet it: its words, what its model does with a recorder that
/// needs no microphone, its controls' labels read the way VoiceOver reads
/// them, and its shortcuts, which clash with no menu command and no default
/// shortcut of the reader or the library. Every announcement is caught by
/// the test; nothing is spoken and nothing is recorded.
@MainActor
final class RecordingWindowTests: XCTestCase {

    /// When every window in these tests opened.
    private nonisolated static let opened = RecordingWindowHarness.opensAt

    // MARK: - Words

    /// A recording is titled "Recording" and when it was made, to the
    /// minute, as New from Text titles a paste; its folder pop-up names the
    /// top of the library "Library".
    func testTheDefaultTitleAndFolderNames() {
        let title = RecordingWording.defaultTitle(at: Self.opened)
        XCTAssertNotNil(title.range(of: #"^Recording \d{4}-\d{2}-\d{2} \d{2}:\d{2}$"#, options: .regularExpression), title)
        XCTAssertEqual(title, TextImportPolicy.timestampedTitle("Recording", at: Self.opened))
        XCTAssertEqual(TextImportPolicy.defaultTitle(for: Self.opened), TextImportPolicy.timestampedTitle("Paste", at: Self.opened))
        XCTAssertEqual(TextImportPolicy.fileName(for: "Day 3: Notes", extension: "m4a"), "Day 3- Notes.m4a")
        XCTAssertEqual(RecordingWording.folderName(""), "Library")
        XCTAssertEqual(RecordingWording.folderName("Fiction/Sci-Fi"), "Library / Fiction / Sci-Fi")
    }

    /// The level is judged by its peak: silent, quiet, good for a voice,
    /// loud, or too loud.
    func testTheLevelIsJudgedByItsPeak() {
        XCTAssertEqual(RecordingWording.loudness(peak: -.infinity), .silent)
        XCTAssertEqual(RecordingWording.loudness(peak: -90), .silent)
        XCTAssertEqual(RecordingWording.loudness(peak: -50), .quiet)
        XCTAssertEqual(RecordingWording.loudness(peak: -18), .good)
        XCTAssertEqual(RecordingWording.loudness(peak: -6), .loud)
        XCTAssertEqual(RecordingWording.loudness(peak: -0.5), .tooLoud)
        XCTAssertEqual(RecordingWording.loudness(peak: .nan), .silent)
    }

    /// The level shows in figures and is spoken in words, briefly enough
    /// for a braille display: the peak and how loud it is.
    func testTheLevelIsShownAndSpoken() {
        let levels = RecordingLevels(average: -24.4, peak: -11.6)
        XCTAssertEqual(RecordingWording.levelText(levels), "Level: \u{2212}12 dB peak, \u{2212}24 dB average, good")
        XCTAssertEqual(RecordingWording.levelValue(levels), "minus 12 decibels, good")
        XCTAssertEqual(RecordingWording.levelAnnouncement(levels), "Level minus 12 decibels, good")
        XCTAssertEqual(RecordingWording.levelValue(RecordingLevels(average: -2, peak: -1)), "minus 1 decibel, loud")
        XCTAssertEqual(RecordingWording.levelText(nil), "Level: not recording")
        XCTAssertEqual(RecordingWording.levelValue(nil), "Not recording")
        XCTAssertEqual(RecordingWording.levelValue(RecordingLevels(average: -160, peak: -160)), "Silent")
        XCTAssertEqual(RecordingWording.levelAnnouncement(nil), "Level not recording")
    }

    /// The elapsed time shows as a clock and is spoken in words.
    func testTheElapsedTimeIsShownAndSpoken() {
        XCTAssertEqual(RecordingWording.elapsedText(64.7), "Elapsed: 1:04")
        XCTAssertEqual(RecordingWording.elapsedValue(64.7), "1 minute, 4 seconds")
        XCTAssertEqual(RecordingWording.elapsedText(3_725), "Elapsed: 1:02:05")
    }

    /// Each button's hint says what it does and its shortcut, in words, as
    /// the Shortcuts tab says keys; Record names the microphone it records
    /// from.
    func testTheButtonsSayWhatTheyDoAndTheirShortcuts() {
        let commandR = KeyBinding(key: "r", command: true)
        let commandP = KeyBinding(key: "p", command: true)
        XCTAssertEqual(
            RecordingWording.recordHint(device: "AirPods Pro", key: commandR),
            "Starts recording from AirPods Pro. Shortcut: Command + R."
        )
        XCTAssertEqual(
            RecordingWording.recordHint(device: nil, key: commandR),
            "Starts recording once a microphone is connected. Shortcut: Command + R."
        )
        XCTAssertEqual(
            RecordingWording.pauseHint(key: commandP),
            "Pauses the recording; Resume continues the same recording. Shortcut: Command + P."
        )
        XCTAssertEqual(RecordingWording.resumeHint(key: commandP), "Continues the paused recording. Shortcut: Command + P.")
        XCTAssertEqual(
            RecordingWording.stopHint(key: KeyBinding(key: ".", command: true)),
            "Stops recording and saves it in your library as an audiobook. Shortcut: Command + Period."
        )
        XCTAssertEqual(RecordingWording.savedAnnouncement(title: "Notes"), "Saved Recording as Notes")
        XCTAssertNil(CloseQuestion(need: .nothing))
        XCTAssertEqual(CloseQuestion(need: .stopOrDiscard)?.title, "Stop and save the recording?")
        XCTAssertEqual(CloseQuestion(need: .stopOrDiscard)?.saveButton, "Stop and Save")
        XCTAssertEqual(CloseQuestion(need: .saveOrDiscard)?.title, "Save the recording?")
        XCTAssertEqual(
            CloseQuestion(need: .saveOrDiscard)?.explanation,
            "This recording isn't saved. Save tries again, Discard deletes it, and Cancel goes back to it."
        )
        XCTAssertEqual(CloseQuestion(need: .saveOrDiscard)?.saveButton, "Save")
    }

    /// Each button's hint names the key in force, as the window reads it
    /// from the record of the user's shortcuts: the defaults with none
    /// changed, Command + R, Command + P, and Command + Period; a key the
    /// user gave the button instead; and no key at all while another action
    /// has the button's key. Before, the hints named the default keys
    /// whatever the key in force.
    func testEachButtonsHintNamesItsKeyInForce() {
        let store = makeSandboxedPreferences("recording-hints-keys")
        let keys = StoredKeyEquivalents(store: store)
        let hints = {
            [
                RecordingWording.recordHint(device: "AirPods Pro", key: keys.keyEquivalent(for: .recordingRecord)),
                RecordingWording.pauseHint(key: keys.keyEquivalent(for: .recordingPauseOrResume)),
                RecordingWording.resumeHint(key: keys.keyEquivalent(for: .recordingPauseOrResume)),
                RecordingWording.stopHint(key: keys.keyEquivalent(for: .recordingStop)),
                RecordingWording.addMarkerHint(key: keys.keyEquivalent(for: .recordingAddMarker)),
            ]
        }
        XCTAssertEqual(hints(), [
            "Starts recording from AirPods Pro. Shortcut: Command + R.",
            "Pauses the recording; Resume continues the same recording. Shortcut: Command + P.",
            "Continues the paused recording. Shortcut: Command + P.",
            "Stops recording and saves it in your library as an audiobook. Shortcut: Command + Period.",
            "Marks this moment. Each marker starts a chapter of the audiobook. Shortcut: Command + K.",
        ])

        // Record given Option-Command-R, and Command-P given to Increase
        // Speed, which works in the Record window too, and so takes it from
        // Pause or Resume.
        var edits = ShortcutEdits()
        edits.setKeys([KeyBinding(key: "r", command: true, option: true)], for: .recordingRecord)
        edits.setKeys([KeyBinding(key: "p", command: true)], for: .increaseSpeed)
        KeyboardShortcutManager.editsPreference.write(edits, to: store)

        XCTAssertEqual(hints(), [
            "Starts recording from AirPods Pro. Shortcut: Option + Command + R.",
            "Pauses the recording; Resume continues the same recording.",
            "Continues the paused recording.",
            "Stops recording and saves it in your library as an audiobook. Shortcut: Command + Period.",
            "Marks this moment. Each marker starts a chapter of the audiobook. Shortcut: Command + K.",
        ])

        // Add Marker given Shift-Command-K names that key; with no key, as when another action took its key, its hint
        // is the iPhone's, which names none.
        edits.setKeys([KeyBinding(key: "k", command: true, shift: true)], for: .recordingAddMarker)
        KeyboardShortcutManager.editsPreference.write(edits, to: store)
        XCTAssertEqual(hints().last, "Marks this moment. Each marker starts a chapter of the audiobook. Shortcut: Shift + Command + K.")
        XCTAssertEqual(RecordingWording.addMarkerHint(key: nil), RecordingWording.addMarkerHint)
    }

    // MARK: - Choosing a Microphone

    /// The window opens on the remembered microphone, saying nothing about
    /// it, and is ready to record from it.
    func testTheWindowOpensOnTheRememberedMicrophone() throws {
        let harness = try RecordingWindowHarness(test: self, remembered: TestMicrophones.usb.id)

        XCTAssertEqual(harness.model.selectedDeviceID, TestMicrophones.usb.id)
        XCTAssertEqual(harness.model.status, "Ready to record from Studio Microphone.")
        XCTAssertEqual(harness.announcements.sentences, [])
        XCTAssertEqual(harness.model.devices.map(\.name), ["MacBook Air Microphone", "AirPods Pro", "Studio Microphone"])
    }

    /// A remembered microphone that is not connected falls back to the
    /// default, says so, and stays remembered for when it is back.
    func testAMissingMicrophoneFallsBackAndIsStillRemembered() throws {
        let harness = try RecordingWindowHarness(
            test: self,
            devices: [TestMicrophones.builtIn, TestMicrophones.airPods],
            systemDefault: TestMicrophones.airPods.id,
            remembered: TestMicrophones.usb.id
        )

        XCTAssertEqual(harness.model.selectedDeviceID, TestMicrophones.airPods.id)
        let sentence = "The microphone TextMouth used last isn't connected, so recordings use AirPods Pro."
        XCTAssertEqual(harness.announcements.sentences, [sentence])
        XCTAssertEqual(harness.model.status, sentence)
        XCTAssertEqual(RecordingInputChoice.preference.read(from: harness.store), TestMicrophones.usb.id)

        harness.catalog.change(to: [TestMicrophones.builtIn, TestMicrophones.airPods, TestMicrophones.usb])
        XCTAssertEqual(harness.model.selectedDeviceID, TestMicrophones.usb.id, "the remembered microphone was not used again")
        XCTAssertEqual(harness.announcements.sentences.last, "Studio Microphone was connected, so recordings use it.")
    }

    /// A microphone connected while the window is open is listed at once and
    /// said to be there, recordings still using the one chosen; one
    /// connected when there was none is used; and nothing is said while a
    /// recording could pick it up, though the list follows.
    func testAMicrophoneConnectedWhileTheWindowIsOpenIsListedAndSaid() async throws {
        let harness = try RecordingWindowHarness(test: self, devices: [], remembered: "")
        XCTAssertNil(harness.model.selectedDevice)

        harness.catalog.change(to: [TestMicrophones.builtIn])
        XCTAssertEqual(harness.model.selectedDeviceID, TestMicrophones.builtIn.id)
        XCTAssertEqual(harness.announcements.sentences.last, "MacBook Air Microphone was connected, so recordings use it.")

        harness.catalog.change(to: [TestMicrophones.builtIn, TestMicrophones.airPods, TestMicrophones.usb])
        XCTAssertEqual(harness.model.devices.map(\.name), ["MacBook Air Microphone", "AirPods Pro", "Studio Microphone"])
        XCTAssertEqual(harness.model.selectedDeviceID, TestMicrophones.builtIn.id, "a new microphone was chosen for the user")
        XCTAssertEqual(
            harness.announcements.sentences.last,
            RecordingWording.microphonesConnected(["AirPods Pro", "Studio Microphone"])
        )
        XCTAssertTrue(harness.announcements.sentences.last?.hasSuffix("were connected; choose one in the Microphone pop-up to record from it.") ?? false)

        harness.catalog.change(to: [TestMicrophones.builtIn, TestMicrophones.airPods])
        XCTAssertEqual(harness.model.devices.map(\.name), ["MacBook Air Microphone", "AirPods Pro"])
        XCTAssertEqual(harness.model.status, "Ready to record from MacBook Air Microphone.")

        await harness.model.record()
        let said = harness.announcements.sentences.count
        harness.catalog.change(to: [TestMicrophones.builtIn, TestMicrophones.airPods, TestMicrophones.usb])
        XCTAssertEqual(harness.model.devices.count, 3, "the list stopped following while recording")
        XCTAssertEqual(harness.announcements.sentences.count, said, "a connection was announced while recording")
        await harness.model.stop()
    }

    /// The Microphone pop-up itself follows a microphone connected while
    /// the window is open, as the catalog reports it.
    func testTheMicrophonePopUpListsAMicrophoneConnectedWhileOpen() throws {
        try skipUnlessMenusMayOpen()
        let harness = try RecordingWindowHarness(test: self, devices: [TestMicrophones.builtIn])

        withHostedView(RecordingWindowView(model: harness.model), size: NSSize(width: 520, height: 640), until: {
            !self.clientPopUps(in: $0).isEmpty
        }) { hosting in
            let microphone = { () -> ClientPopUp? in
                self.clientPopUps(in: hosting).first { $0.label == RecordingWording.microphoneLabel }
            }
            XCTAssertEqual(microphone()?.itemTitles, ["MacBook Air Microphone"])

            harness.catalog.change(to: [TestMicrophones.builtIn, TestMicrophones.airPods])

            XCTAssertTrue(waitUntil(timeout: 5) {
                hosting.layoutSubtreeIfNeeded()
                return microphone()?.itemTitles == ["MacBook Air Microphone", "AirPods Pro"]
            }, "the pop-up lists \(microphone()?.itemTitles ?? [])")
        }
    }

    /// The level announcement is remembered: a window opened later, as on
    /// the next launch, announces the level as the last one was left, at its
    /// interval, kept within 5 to 60 seconds.
    func testTheLevelAnnouncementIsRememberedByTheNextWindow() async throws {
        let store = makeSandboxedPreferences("recording-level")
        let first = try RecordingWindowHarness(test: self, store: store)
        XCTAssertFalse(first.model.announcesLevel)
        XCTAssertEqual(first.model.levelAnnouncementInterval, 10)

        first.model.announcesLevel = true
        first.model.levelAnnouncementInterval = 20
        first.model.windowClosed()
        let second = try RecordingWindowHarness(test: self, store: store)

        XCTAssertTrue(second.model.announcesLevel)
        XCTAssertEqual(second.model.levelAnnouncementInterval, 20)
        XCTAssertEqual(RecordingWording.announceIntervals, 5...60)
        RecordingLevelAnnouncements.interval.write(500, to: store)
        XCTAssertEqual(RecordingLevelAnnouncements.interval.read(from: store), 60)

        await second.model.record()
        await second.backend.record(seconds: 20, levels: RecordingLevels(average: -30, peak: -15))
        await second.model.service.refresh()
        let before = second.announcements.sentences.count
        second.model.tick()
        XCTAssertEqual(Array(second.announcements.sentences.dropFirst(before)), ["Level minus 15 decibels, good"])
        await second.model.stop()
    }

    /// Choosing a microphone uses it and remembers it, apart from macOS's
    /// input.
    func testAChosenMicrophoneIsRemembered() throws {
        let harness = try RecordingWindowHarness(test: self)

        harness.model.chooseDevice(TestMicrophones.airPods.id)

        XCTAssertEqual(harness.model.selectedDeviceID, TestMicrophones.airPods.id)
        XCTAssertEqual(RecordingInputChoice.preference.read(from: harness.store), TestMicrophones.airPods.id)
        harness.model.chooseDevice("not-connected")
        XCTAssertEqual(harness.model.selectedDeviceID, TestMicrophones.airPods.id)
    }

    /// The microphone in use unplugged while nothing records falls back to
    /// the default, saying why; with none left, Record cannot be pressed.
    func testAnUnpluggedMicrophoneFallsBackSayingWhy() throws {
        let harness = try RecordingWindowHarness(test: self, systemDefault: TestMicrophones.builtIn.id, remembered: TestMicrophones.usb.id)

        harness.catalog.change(to: [TestMicrophones.builtIn])
        XCTAssertEqual(harness.model.selectedDeviceID, TestMicrophones.builtIn.id)
        XCTAssertEqual(harness.announcements.sentences.last, "Studio Microphone was disconnected, so recordings use MacBook Air Microphone.")

        harness.catalog.change(to: [])
        XCTAssertNil(harness.model.selectedDevice)
        XCTAssertFalse(harness.model.canRecord)
        XCTAssertEqual(harness.announcements.sentences.last, "MacBook Air Microphone was disconnected. Connect a microphone to record.")
    }

    // MARK: - Recording

    /// Record announces the start before capture begins, then records;
    /// Pause and Resume each say so; Stop saves with the title and folder
    /// chosen under the global policy, announces "Saved Recording as", and
    /// gets ready for another recording.
    func testARecordingIsMadeAndSaved() async throws {
        let harness = try RecordingWindowHarness(test: self, remembered: TestMicrophones.airPods.id)
        harness.model.title = "Kitchen Notes"
        harness.model.folderPath = "Fiction"
        AudioOriginalPolicy.saveGlobal(.keep, in: harness.store)

        await harness.model.record()
        XCTAssertEqual(harness.model.service.state, .recording)
        XCTAssertEqual(harness.announcements.sentences, ["Recording from AirPods Pro."])
        XCTAssertFalse(harness.model.canRecord)
        XCTAssertTrue(harness.model.canStop)

        await harness.backend.record(seconds: 1.5)
        await harness.model.togglePause()
        await harness.model.togglePause()
        XCTAssertEqual(harness.announcements.sentences.suffix(2), ["Paused.", "Resuming."])
        await harness.model.stop()

        let call = try XCTUnwrap(harness.saver.calls.first)
        XCTAssertEqual(harness.saver.calls.count, 1)
        XCTAssertEqual(call.title, "Kitchen Notes")
        XCTAssertEqual(call.folderPath, "Fiction")
        XCTAssertEqual(call.policy, .keep)
        XCTAssertEqual(call.take.deviceName, "AirPods Pro")
        XCTAssertEqual(call.take.duration, 1.5, accuracy: 0.01)
        guard case .saved(let book) = harness.model.phase else {
            return XCTFail("not saved: \(harness.model.phase)")
        }
        XCTAssertEqual(book.title, "Kitchen Notes")
        XCTAssertEqual(harness.announcements.sentences.last, "Saved Recording as Kitchen Notes")
        XCTAssertEqual(harness.model.status, "Saved Recording as Kitchen Notes.")
        XCTAssertEqual(harness.model.service.state, .idle)
        XCTAssertTrue(harness.model.canRecord, "the window is not ready for another recording")
        XCTAssertEqual(harness.model.title, RecordingWording.defaultTitle(at: Self.opened))

        harness.model.openInReader()
        XCTAssertEqual(harness.openedBooks, [book.id])
    }

    /// A recording whose audiobook lacks some of it is saved, and the
    /// listener hears that part is missing and that the original stays, with
    /// the news of the save, not in place of it (B270).
    func testARecordingSavedInPartSaysSo() async throws {
        let harness = try RecordingWindowHarness(test: self)
        harness.model.title = "Kitchen Notes"
        harness.saver.lacksSound = true

        await harness.model.record()
        await harness.backend.record(seconds: 1)
        await harness.model.stop()

        guard case .saved = harness.model.phase else {
            return XCTFail("not saved: \(harness.model.phase)")
        }
        let words = "Saved Recording as Kitchen Notes. Part of the recording is missing from the audiobook. "
            + "The original audio is kept with the book, and Export offers it."
        XCTAssertEqual(harness.model.status, words)
        XCTAssertEqual(harness.announcements.sentences.last, words)
    }

    /// An empty title is saved as "Untitled", as New from Text names one.
    func testAnEmptyTitleIsSavedAsUntitled() async throws {
        let harness = try RecordingWindowHarness(test: self)
        harness.model.title = "   "

        await harness.model.record()
        await harness.backend.record(seconds: 1)
        await harness.model.stop()

        XCTAssertEqual(harness.saver.calls.first?.title, "Untitled")
    }

    /// A save that fails keeps the take: the window says why, Record waits
    /// until the take is saved or discarded, Save Again saves it, and
    /// Discard Recording deletes it.
    func testAFailedSaveKeepsTheTakeUntilSavedOrDiscarded() async throws {
        let harness = try RecordingWindowHarness(test: self)
        harness.saver.failure = CocoaError(.fileWriteOutOfSpace)
        await harness.model.record()
        await harness.backend.record(seconds: 1)

        await harness.model.stop()

        guard case .saveFailed(let take, _) = harness.model.phase else {
            return XCTFail("the failure was not kept: \(harness.model.phase)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: take.url.path))
        XCTAssertFalse(harness.model.canRecord)
        XCTAssertEqual(harness.model.closeNeed, .saveOrDiscard)
        XCTAssertTrue(harness.announcements.sentences.last?.hasPrefix("The recording couldn't be saved: ") ?? false)

        harness.saver.failure = nil
        await harness.model.saveAgain()
        XCTAssertEqual(harness.saver.calls.count, 2)
        guard case .saved = harness.model.phase else {
            return XCTFail("Save Again did not save: \(harness.model.phase)")
        }

        // Another take that fails, then is discarded.
        harness.saver.failure = CocoaError(.fileWriteOutOfSpace)
        await harness.model.record()
        await harness.backend.record(seconds: 1)
        await harness.model.stop()
        guard case .saveFailed(let second, _) = harness.model.phase else {
            return XCTFail("the second failure was not kept")
        }
        await harness.model.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.url.path))
        XCTAssertEqual(harness.model.phase, .recordingControls)
        XCTAssertTrue(harness.model.canRecord)
        XCTAssertEqual(harness.announcements.sentences.last, "The recording was discarded.")
    }

    /// A microphone lost while recording is announced with its reason, and
    /// what was recorded is saved.
    func testALostMicrophoneIsAnnouncedAndTheTakeSaved() async throws {
        let harness = try RecordingWindowHarness(test: self, remembered: TestMicrophones.airPods.id)
        harness.model.title = "Recipes"
        await harness.model.record()
        await harness.backend.record(seconds: 2)

        // The catalog can deliver its change before capture reports the
        // loss. Nothing else needs to connect to enable Record (B460).
        harness.catalog.change(to: [TestMicrophones.builtIn])
        try await harness.backend.disconnect()

        let saved = await eventually {
            if case .saved = harness.model.phase { return true }
            return false
        }
        XCTAssertTrue(saved, "the take was not saved: \(harness.model.phase)")
        XCTAssertTrue(harness.announcements.sentences.contains(
            "AirPods Pro was disconnected, so recording stopped. What was recorded is kept."
        ))
        XCTAssertEqual(harness.saver.calls.first?.take.duration ?? 0, 2, accuracy: 0.01)
        XCTAssertEqual(harness.model.status, "Saved Recording as Recipes.")
        XCTAssertEqual(harness.announcements.sentences.last, "Saved Recording as Recipes")
        XCTAssertTrue(harness.model.canRecord)
        XCTAssertEqual(harness.model.selectedDevice, TestMicrophones.builtIn)
        XCTAssertEqual(RecordingInputChoice.preference.read(from: harness.store), TestMicrophones.airPods.id)

        await harness.model.record()
        let calls = await harness.backend.calls
        XCTAssertEqual(calls.last, "start \(TestMicrophones.builtIn.id)")
        await harness.model.discard()
        harness.catalog.change(to: [TestMicrophones.builtIn, TestMicrophones.airPods])
        XCTAssertEqual(harness.model.selectedDevice, TestMicrophones.airPods)
    }

    /// The iPhone's list can change before it announces a lost input.
    /// Keep the name and number the listener picked, then name the input
    /// actually used on Resume. The next recording remembers the choice.
    func testCatalogChangePreservesTheLostMicrophonesNumber() async throws {
        let first = AudioInputDevice(id: "one", name: "USB Á")
        let second = AudioInputDevice(id: "two", name: first.name)
        let harness = try RecordingWindowHarness(test: self, devices: [first, second], remembered: second.id)
        let model = harness.model
        await model.record()
        await harness.backend.record(seconds: 2)
        harness.catalog.change(to: [first])
        await model.pauseForSystem(.lostMicrophone)
        XCTAssertEqual(
            harness.announcements.sentences.last,
            RecordingWording.pausedForLostMicrophone("USB Á (2)", kept: 2)
        )
        await model.togglePause()
        XCTAssertEqual(model.selectedDevice, first)
        await model.discard()
        harness.catalog.change(to: [first, second])
        XCTAssertEqual(model.selectedDeviceID, second.id)
    }

    /// The listener can stop or discard a paused take without resuming
    /// with the replacement microphone. Choose it for the next take, even
    /// if the catalog hasn't delivered the route change yet.
    func testLeavingAPausedTakeAdoptsTheConnectedMicrophoneWithoutResuming() async throws {
        for discard in [false, true] {
            let harness = try RecordingWindowHarness(test: self, remembered: TestMicrophones.usb.id)
            let model = harness.model
            await model.record()
            await harness.backend.record(seconds: 1)
            harness.catalog.connected = [TestMicrophones.builtIn, TestMicrophones.airPods]
            harness.catalog.systemDefault = TestMicrophones.airPods.id
            await model.pauseForSystem(.lostMicrophone)
            if discard {
                await model.discard()
            } else {
                await model.stop()
            }
            XCTAssertTrue(model.canRecord)
            XCTAssertEqual(model.selectedDevice, TestMicrophones.airPods)
            XCTAssertEqual(RecordingInputChoice.preference.read(from: harness.store), TestMicrophones.usb.id)
            XCTAssertEqual(harness.saver.calls.count, discard ? 0 : 1)
        }
    }

    /// No connected input means no Record, including after a failed save.
    /// Discard releases the take, and plugging one in enables Record again.
    func testNoMicrophoneAfterSaveFailureUntilOneConnects() async throws {
        let harness = try RecordingWindowHarness(test: self)
        harness.saver.failure = CocoaError(.fileWriteOutOfSpace)
        await harness.model.record()
        await harness.backend.record(seconds: 1)
        harness.catalog.change(to: [])
        await harness.model.stop()
        XCTAssertTrue(harness.model.hasUnsavedTake)
        XCTAssertFalse(harness.model.canRecord)
        XCTAssertEqual(harness.model.selectedDeviceID, "")
        await harness.model.discard()
        XCTAssertFalse(harness.model.canRecord)
        harness.catalog.change(to: [TestMicrophones.usb])
        XCTAssertTrue(harness.model.canRecord)
        XCTAssertEqual(harness.model.selectedDevice, TestMicrophones.usb)
    }

    /// A no to the microphone is announced, the window offers to open the
    /// privacy settings, and Record can be tried again.
    func testADenialIsAnnouncedAndOffersThePrivacySettings() async throws {
        let harness = try RecordingWindowHarness(test: self, permission: FakeMicrophonePermission(.denied))

        await harness.model.record()

        let reported = await eventually { harness.model.offersPrivacySettings }
        XCTAssertTrue(reported)
        XCTAssertEqual(harness.announcements.sentences.last, AudioInputPermissionError.denied.errorDescription)
        XCTAssertTrue(harness.model.canRecord, "Record cannot be tried again")
        let calls = await harness.backend.calls
        XCTAssertEqual(calls, [])
    }

    /// Once a second the window reads the time and the level; when asked,
    /// it announces the level every so many seconds, and never otherwise.
    func testTheLevelIsAnnouncedOnlyWhenAsked() async throws {
        let harness = try RecordingWindowHarness(test: self)
        await harness.model.record()
        await harness.backend.record(seconds: 3, levels: RecordingLevels(average: -30, peak: -15))
        await harness.model.service.refresh()
        let before = harness.announcements.sentences.count

        for _ in 0..<12 { harness.model.tick() }
        XCTAssertEqual(harness.model.elapsed, 3)
        XCTAssertEqual(harness.model.levels, RecordingLevels(average: -30, peak: -15))
        XCTAssertEqual(harness.announcements.sentences.count, before, "the level was announced while switched off")

        harness.model.announcesLevel = true
        harness.model.levelAnnouncementInterval = 5
        for _ in 0..<2 {
            await harness.backend.record(seconds: 5, levels: RecordingLevels(average: -30, peak: -15))
            await harness.model.service.refresh()
            harness.model.tick()
        }
        XCTAssertEqual(
            Array(harness.announcements.sentences.dropFirst(before)),
            ["Level minus 15 decibels, good", "Level minus 15 decibels, good"]
        )
        await harness.model.stop()
    }

    /// A take that holds nothing but silence, as a muted microphone gives,
    /// is announced once, after five seconds of it, so a user who cannot see
    /// a meter learns of it; a voice, however quiet, never is.
    func testSilenceIsAnnouncedOnceAfterFiveSeconds() async throws {
        let harness = try RecordingWindowHarness(test: self, remembered: TestMicrophones.usb.id)
        await harness.model.record()
        let warning = "No sound from Studio Microphone. Check that the microphone is on and not muted."

        await harness.backend.record(seconds: 1, levels: RecordingLevels(average: -70, peak: -60))
        await harness.model.service.refresh()
        for _ in 0..<10 { harness.model.tick() }
        XCTAssertFalse(harness.announcements.sentences.contains(warning), "a quiet voice was taken for silence")

        await harness.backend.record(seconds: 1, levels: RecordingLevels(average: -160, peak: -160))
        await harness.model.service.refresh()
        for _ in 0..<4 { harness.model.tick() }
        XCTAssertFalse(harness.announcements.sentences.contains(warning), "silence was announced too soon")
        for _ in 0..<10 { harness.model.tick() }
        XCTAssertEqual(harness.announcements.sentences.filter { $0 == warning }.count, 1)
        XCTAssertEqual(harness.model.status, warning)
        XCTAssertTrue(RecordingWording.isDigitalSilence(peak: -.infinity))
        XCTAssertFalse(RecordingWording.isDigitalSilence(peak: -90))
        await harness.model.stop()
    }

    // MARK: - Readers Playing

    /// Starting a recording pauses every reader that is playing, here two,
    /// each as its own Pause would, so the microphone doesn't pick up a
    /// book, and says so once, before "Recording from"; a reader already
    /// paused is left alone; and nothing resumes them afterwards.
    func testStartingARecordingPausesEveryPlayingReader() async throws {
        let readers = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let first = FakeReader(playing: true, in: readers)
        let second = FakeReader(playing: true, in: readers)
        let paused = FakeReader(playing: false, in: readers)
        let harness = try RecordingWindowHarness(test: self, remembered: TestMicrophones.airPods.id, readers: readers)

        await harness.model.record()

        XCTAssertEqual(harness.model.service.state, .recording)
        XCTAssertEqual([first.pauses, second.pauses, paused.pauses], [1, 1, 0])
        XCTAssertFalse(first.isPlaying || second.isPlaying)
        XCTAssertEqual(harness.announcements.sentences, ["Paused 2 books that were playing. Recording from AirPods Pro."])

        await harness.backend.record(seconds: 1)
        await harness.model.stop()
        XCTAssertFalse(first.isPlaying || second.isPlaying || paused.isPlaying, "a book was resumed")
        XCTAssertEqual([first.pauses, second.pauses, paused.pauses], [1, 1, 0])
    }

    /// With no book playing, a recording starts as it always did, saying
    /// nothing of books; resuming it pauses a book started meanwhile, saying
    /// so before "Resuming".
    func testResumingARecordingPausesABookStartedMeanwhile() async throws {
        let readers = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let reader = FakeReader(playing: false, in: readers)
        let other = FakeReader(playing: false, in: readers)
        let harness = try RecordingWindowHarness(test: self, remembered: TestMicrophones.airPods.id, readers: readers)

        await harness.model.record()
        XCTAssertEqual(harness.announcements.sentences, ["Recording from AirPods Pro."])
        await harness.model.togglePause()
        reader.isPlaying = true
        await harness.model.togglePause()

        XCTAssertEqual(harness.model.service.state, .recording)
        XCTAssertEqual([reader.pauses, other.pauses], [1, 0])
        XCTAssertEqual(harness.announcements.sentences.suffix(2), ["Paused.", "Paused the book that was playing. Resuming."])
        await harness.model.stop()
    }

    /// The coordinator pauses only the readers playing, once each, and says
    /// how many; with none playing it does nothing.
    func testOnlyPlayingReadersArePaused() {
        let readers = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let playing = [FakeReader(playing: true, in: readers), FakeReader(playing: true, in: readers)]
        let idle = FakeReader(playing: false, in: readers)

        XCTAssertEqual(readers.pauseEveryPlayingReader(), 2)
        XCTAssertEqual(readers.pauseEveryPlayingReader(), 0)
        XCTAssertEqual(playing.map(\.pauses), [1, 1])
        XCTAssertEqual(idle.pauses, 0)
        XCTAssertEqual(RecordingWording.pausedReaders(0), nil)
        XCTAssertEqual(RecordingWording.afterPausingReaders(1, "Resuming."), "Paused the book that was playing. Resuming.")
    }

    /// Closing needs nothing while idle, a question while recording, and
    /// another while a take waits to be saved.
    func testWhatClosingNeeds() async throws {
        let harness = try RecordingWindowHarness(test: self)
        XCTAssertEqual(harness.model.closeNeed, .nothing)

        await harness.model.record()
        XCTAssertEqual(harness.model.closeNeed, .stopOrDiscard)
        await harness.model.togglePause()
        XCTAssertEqual(harness.model.closeNeed, .stopOrDiscard)

        await harness.model.discard()
        XCTAssertEqual(harness.model.closeNeed, .nothing)
        let take = await harness.backend.url
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(take).path), "Discard kept the take")
    }

    // MARK: - The Window, as VoiceOver Reads It

    /// VoiceOver finds the Microphone pop-up by its label, with its hint,
    /// the microphones by name as its items, and the one in use as its
    /// value; the Save in pop-up and the stepper have labels of their own.
    func testTheControlsAreLabelled() throws {
        try skipUnlessMenusMayOpen()
        let harness = try RecordingWindowHarness(test: self, remembered: TestMicrophones.airPods.id)

        try withHostedView(RecordingWindowView(model: harness.model), size: NSSize(width: 520, height: 640), until: {
            self.clientPopUps(in: $0).count >= 2
        }) { hosting in
            let controls = accessibleControls(in: hosting)
            let microphone = try XCTUnwrap(controls.first { $0.label == "Microphone" }, "\(controls.map(\.label))")
            XCTAssertEqual(microphone.hint, RecordingWording.microphoneHint())
            XCTAssertEqual(microphone.element.accessibilityValue() as? String, "AirPods Pro")
            let folder = try XCTUnwrap(controls.first { $0.label == "Save in" }, "\(controls.map(\.label))")
            XCTAssertEqual(folder.hint, RecordingWording.folderHint)
            XCTAssertNotNil(controls.first { $0.label == RecordingWording.announceIntervalLabel }, "\(controls.map(\.label))")

            let popUps = clientPopUps(in: hosting)
            XCTAssertTrue(popUps.contains { $0.itemTitles == ["MacBook Air Microphone", "AirPods Pro", "Studio Microphone"] })
            XCTAssertTrue(popUps.contains { $0.itemTitles == ["Library", "Library / Fiction", "Library / Fiction / Sci-Fi"] })
        }
    }

    /// The Mac's window offers Add Marker (FR60) after Stop: VoiceOver finds
    /// it by its label, the iPhone's, with a hint that says what a marker
    /// becomes and names its key in force.
    func testTheWindowOffersAddMarkerWithItsKey() throws {
        let harness = try RecordingWindowHarness(test: self)

        try withHostedView(RecordingWindowView(model: harness.model), size: NSSize(width: 520, height: 640), until: {
            self.accessibleControls(in: $0).contains { $0.label == RecordingWording.addMarkerTitle }
        }) { hosting in
            let labels = accessibleControls(in: hosting).map(\.label)
            let marker = try XCTUnwrap(accessibleControls(in: hosting).first { $0.label == "Add Marker" }, "\(labels)")
            XCTAssertEqual(marker.hint, "Marks this moment. Each marker starts a chapter of the audiobook. Shortcut: Command + K.")
            // After Stop, as on the iPhone's screen.
            let stop = try XCTUnwrap(labels.firstIndex(of: CommonWording.stop), "\(labels)")
            let add = try XCTUnwrap(labels.firstIndex(of: RecordingWording.addMarkerTitle), "\(labels)")
            XCTAssertLessThan(stop, add, "\(labels)")
        }
    }

    /// VoiceOver starts on the Microphone pop-up: the window makes exactly
    /// one focus request, and the one element carrying the identifier that
    /// request looks for is the pop-up.
    func testVoiceOverStartsOnTheMicrophonePopUp() throws {
        let harness = try RecordingWindowHarness(test: self)

        withHostedView(RecordingWindowView(model: harness.model), size: NSSize(width: 520, height: 640), until: {
            !self.descendants(of: $0, as: VoiceOverFocusTriggerView.self).isEmpty
        }) { hosting in
            XCTAssertEqual(descendants(of: hosting, as: VoiceOverFocusTriggerView.self).count, 1)
            XCTAssertEqual(voiceOverFocusTargetLabels(in: hosting), ["Microphone"])
        }
    }

    // MARK: - Shortcuts and Menus

    /// A synthetic take must go through the ordinary window close
    /// question on Escape, with the keyboard in the title or out of it
    /// (B256), and again after each Cancel. Nothing is saved or discarded
    /// by this key, and the window stays.
    ///
    /// The test doesn't suspend. The controller carries an answer out in a
    /// task, and until then the question counts as asked: another Escape
    /// asks nothing. Inside an async test's own body such a task never runs.
    func testEscapeAsksBeforeClosingARecording() throws {
        try TestMachine.skipUnlessGitHubRunner("Exercise closing a hosted recording window")
        /// Runs `work` to its end while the run loop turns.
        func run(_ name: String, _ work: @escaping @MainActor () async -> Void) {
            let ended = CallLog<String>()
            Task {
                await work()
                ended.record(name)
            }
            XCTAssertTrue(waitUntil(timeout: 10) { !ended.calls.isEmpty }, "\(name) never ended")
        }

        let harness = try RecordingWindowHarness(test: self)
        run("Recording a second") {
            await harness.model.record()
            await harness.backend.record(seconds: 1)
        }
        XCTAssertEqual(harness.model.closeNeed, .stopOrDiscard, "No take is under way")
        let controller = RecordingWindowController()
        var questions: [CloseQuestion] = []
        controller.askQuestion = { question, _, answer in
            questions.append(question)
            answer(.cancel)
        }

        // Give the window a real close button for performClose, but keep
        // it off screen and answer through the controller's test hook.
        let size = NSSize(width: 520, height: 640)
        let view = RecordingWindowView(model: harness.model).frame(width: size.width, height: size.height)
        try withHostedView(view, size: size, until: {
            !self.descendants(of: $0, as: SilentKeyEquivalentView.self).isEmpty && !self.editableTextFields(in: $0).isEmpty
        }) { hosting in
            let window = try XCTUnwrap(hosting.window as? SilentTestWindow)
            let title = try XCTUnwrap(editableTextFields(in: hosting).first)
            window.styleMask.insert(.closable)
            controller.present(harness.model, in: window)
            defer { window.delegate = nil }
            let shortcuts = quietShortcuts("recording-escape")
            let places: [(String, NSView?)] = [("in the title", title), ("out of it", nil), ("out of it again", nil), ("in the title again", title)]
            for (place, holder) in places {
                questions = []
                window.makeFirstResponder(holder)
                _ = try pressKeyAsInASheet(.escape, in: hosting, passing: shortcuts)
                XCTAssertEqual(questions, [CloseQuestion(need: .stopOrDiscard)], "the keyboard \(place)")
                XCTAssertTrue(waitUntil(timeout: 10) { !controller.isAsking }, "Cancel was never carried out, the keyboard \(place)")
                XCTAssertTrue(controller.window === window, "Cancel closed the window, the keyboard \(place)")
            }
            XCTAssertEqual(harness.model.closeNeed, .stopOrDiscard)
            XCTAssertTrue(harness.saver.calls.isEmpty)
        }
        run("Discarding the take") { await harness.model.discard() }
    }

    /// Escape is the window's own even where the listener gave it to an
    /// action of the whole app, so it asks to close the window (B143).
    func testTheWindowKeepsEscapeFromTheShortcuts() throws {
        let harness = try RecordingWindowHarness(test: self)
        let size = NSSize(width: 520, height: 640)
        let view = RecordingWindowView(model: harness.model).frame(width: size.width, height: size.height)

        try withHostedView(view, size: size, until: { !self.descendants(of: $0, as: KeptWindowKeysView.self).isEmpty }) { hosting in
            hosting.window?.identifier = NSUserInterfaceItemIdentifier(RecordingWindowController.windowIdentifier)
            try assertWindow(of: hosting, keeps: [KeyBinding(key: "escape")])
        }
    }

    /// The window's shortcuts, and File > New Recording…'s, are their own
    /// actions' defaults since they became editable (FR12's branch D), and
    /// none of the reader's or the library's.
    func testTheShortcutsAreNoneOfTheReadersOrTheLibrarys() {
        let shortcuts: [(action: ShortcutAction, binding: KeyBinding)] = [
            (.recordingRecord, KeyBinding(key: "r", command: true)),
            (.recordingPauseOrResume, KeyBinding(key: "p", command: true)),
            (.recordingStop, KeyBinding(key: ".", command: true)),
            (.recordingAddMarker, KeyBinding(key: "k", command: true)),
            (.newRecording, KeyBinding(key: "n", command: true, option: true)),
        ]
        for (action, binding) in shortcuts {
            XCTAssertEqual(ShortcutAction.defaultBindings[action], [binding], action.rawValue)
            let others = ShortcutAction.defaultBindings.filter { $0.key != action }.values.flatMap { $0 }
            XCTAssertFalse(others.contains(binding), "\(binding.displayString) is another action's default too")
        }
    }

    /// No menu command answers the Record window's shortcuts, and File >
    /// New Recording… alone answers Option-Command-N, right after New from
    /// Text; the Library menu offers it too.
    func testTheMenusOfferNewRecordingAndNothingClashes() throws {
        let menu = try XCTUnwrap(NSApp.mainMenu)
        let items = Self.allItems(of: menu)
        func answering(_ key: String, _ modifiers: NSEvent.ModifierFlags) -> [NSMenuItem] {
            items.filter { $0.keyEquivalent.lowercased() == key && $0.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == modifiers }
        }
        XCTAssertEqual(answering("r", .command).map(\.title), [])
        XCTAssertEqual(answering("p", .command).map(\.title), [])
        XCTAssertEqual(answering(".", .command).map(\.title), [])
        // Add Marker's Command-K (FR60) is its button's alone too.
        XCTAssertEqual(answering("k", .command).map(\.title), [])
        let newRecording = ShortcutAction.newRecording.title
        XCTAssertEqual(newRecording, "New Recording…")
        XCTAssertEqual(answering("n", [.option, .command]).map(\.title), [newRecording])

        let file = try XCTUnwrap(menu.items.first { $0.title == "File" }?.submenu)
        let titles = file.items.map(\.title)
        let fromText = try XCTUnwrap(titles.firstIndex(of: ShortcutAction.newFromText.title))
        XCTAssertEqual(titles[safe: fromText + 1], newRecording)
        let library = try XCTUnwrap(menu.items.first { $0.title == "Library" }?.submenu)
        XCTAssertTrue(library.items.contains { $0.title == newRecording })
    }

    /// The Record window shows neither the Library's nor a reader's menus.
    func testTheRecordWindowShowsNoContextMenus() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier(RecordingWindowController.windowIdentifier)
        window.title = RecordingWording.windowTitle

        XCTAssertNil(MenuVisibilityManager.detectWindowType(for: window))
    }

    // MARK: - Helpers

    /// Every item of `menu` and of its submenus.
    private static func allItems(of menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { item in [item] + (item.submenu.map(allItems(of:)) ?? []) }
    }
}

/// A reader as the Now Playing coordinator knows one: whether it plays, and
/// how often it was paused, registered with a coordinator of the test's
/// own, never the app's. Its handlers hold it weakly, so a coordinator
/// outliving it reaches nothing.
@MainActor
final class FakeReader {
    /// What the coordinator knows it by.
    let ownerID = UUID()
    /// Whether it is playing.
    var isPlaying: Bool
    /// How many times it was paused.
    private(set) var pauses = 0

    /// A reader playing or not, registered with `readers`.
    init(playing: Bool, in readers: NowPlayingService) {
        isPlaying = playing
        readers.setup(
            ownerID: ownerID,
            onPlay: { [weak self] in self?.isPlaying = true },
            onPause: { [weak self] in
                self?.isPlaying = false
                self?.pauses += 1
            },
            onAudioRouteInvalidated: {},
            onAudioRouteChangePause: {},
            onTogglePlayPause: {},
            onSkipForward: {},
            onSkipBackward: {},
            isCurrentlyPlaying: { [weak self] in self?.isPlaying ?? false },
            bluetoothMonitoring: false
        )
    }
}
