import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Verify effective reader settings without producing speech or changing the
/// user's saved global preferences.
@MainActor
final class PlaybackSettingsAuditTests: XCTestCase {
    /// Per-book speed and pitch must leave global defaults untouched.
    func testRuntimeSpeechSettingsDoNotPersistGlobalDefaults() {
        let defaults = makeSandboxedPreferences("speech-globals")
        defaults.set(200.0, forKey: "wordsPerMinute")
        defaults.set(1.0, forKey: "pitchMultiplier")
        let service = SpeechService(userDefaults: defaults)

        service.setSpeedRealtime(325)
        service.setPitchRealtime(1.4)

        XCTAssertEqual(service.wordsPerMinute, 325)
        XCTAssertEqual(service.pitchMultiplier, 1.4)
        XCTAssertEqual(defaults.double(forKey: "wordsPerMinute"), 200)
        XCTAssertEqual(defaults.double(forKey: "pitchMultiplier"), 1)
    }

    /// The shared keyboard, menu, and playback-bar operation moves audio by a
    /// tenth (not a 25x WPM step clamped to the maximum), landing on exact
    /// decimals instead of accumulating floating-point drift.
    func testAudioSpeedCommandsUseCoarseTenthSteps() {
        let reader = makeReader(format: .audio)
        defer { reader.close() }

        reader.stepSpeed(forward: true)
        XCTAssertEqual(reader.audioSpeed, 1.1)
        reader.stepSpeed(forward: true)
        XCTAssertEqual(reader.audioSpeed, 1.2)
        XCTAssertEqual(reader.audioPlaybackService.playbackSpeed, 1.2)
        reader.stepSpeed(forward: false)
        reader.stepSpeed(forward: false)
        XCTAssertEqual(reader.audioSpeed, 1)
        XCTAssertEqual(reader.libraryViewModel.bookByID(reader.book.id)?.localWPM, 1)
    }

    /// The Increase/Decrease Speed menu items and keyboard shortcuts post
    /// these commands; an audio reader answers them with the coarse step.
    func testIncreaseAndDecreaseSpeedCommandsUseCoarseStep() {
        let reader = makeReader(format: .audio)
        defer { reader.close() }

        NotificationCenter.default.post(name: .increaseSpeed, object: nil)
        XCTAssertEqual(reader.audioSpeed, 1.1)
        NotificationCenter.default.post(name: .decreaseSpeed, object: nil)
        XCTAssertEqual(reader.audioSpeed, 1)
    }

    /// Steps are relative: a legacy quarter-step speed keeps its offset and
    /// returns exactly to itself after one step each way.
    func testCoarseStepsFromLegacyQuarterSpeedAreSymmetric() {
        let reader = makeReader(format: .audio, localWPM: 1.25)
        defer { reader.close() }

        reader.stepSpeed(forward: true)
        XCTAssertEqual(reader.audioSpeed, 1.35)
        reader.stepSpeed(forward: false)
        XCTAssertEqual(reader.audioSpeed, 1.25)
    }

    /// At either bound a coarse step clamps instead of overshooting, and the
    /// played and saved speed stays exactly the bound.
    func testCoarseStepsClampAtBothBounds() {
        let reader = makeReader(format: .audio)
        defer { reader.close() }

        reader.setAudioSpeed(3.95)
        reader.stepSpeed(forward: true)
        XCTAssertEqual(reader.audioSpeed, 4)
        reader.stepSpeed(forward: true)
        XCTAssertEqual(reader.audioSpeed, 4)

        reader.setAudioSpeed(0.3)
        reader.stepSpeed(forward: false)
        XCTAssertEqual(reader.audioSpeed, 0.25)
        reader.stepSpeed(forward: false)
        XCTAssertEqual(reader.audioSpeed, 0.25)
        XCTAssertEqual(reader.audioPlaybackService.playbackSpeed, 0.25)
        XCTAssertEqual(reader.libraryViewModel.bookByID(reader.book.id)?.localWPM, 0.25)
    }

    /// Walking the whole range with the arithmetic `adjustAudioSpeed` uses
    /// visits only exact tenths. Because steps are relative, the first step
    /// up from the 0.25 floor lands on 0.35.
    func testCoarseStepsWalkTheRangeWithoutDrift() {
        var speed = AudioSpeed.normal
        for tenths in 11...40 {
            speed = AudioSpeed.normalized(speed + AudioSpeed.coarseStep)
            XCTAssertEqual(speed, Double(tenths) / 10)
        }
        for tenths in stride(from: 39, through: 3, by: -1) {
            speed = AudioSpeed.normalized(speed - AudioSpeed.coarseStep)
            XCTAssertEqual(speed, Double(tenths) / 10)
        }
        speed = AudioSpeed.normalized(speed - AudioSpeed.coarseStep)
        XCTAssertEqual(speed, 0.25)
        XCTAssertEqual(AudioSpeed.normalized(speed + AudioSpeed.coarseStep), 0.35)
    }

    /// Both steps, both bounds, and normal speed must be whole numbers of
    /// fine steps; otherwise snapping would silently change a step's size.
    func testAudioSpeedStepsAndBoundsLieOnTheSnappingGrid() {
        XCTAssertEqual(AudioSpeed.coarseStep, 0.1)
        XCTAssertEqual(AudioSpeed.fineStep, 0.05)
        let values = [
            AudioSpeed.coarseStep, AudioSpeed.fineStep, AudioSpeed.normal,
            AudioSpeed.range.lowerBound, AudioSpeed.range.upperBound,
        ]
        for value in values {
            let fineSteps = value / AudioSpeed.fineStep
            XCTAssertEqual(fineSteps, fineSteps.rounded(), accuracy: 1e-9, "\(value)")
        }
    }

    /// The playback bar's tortoise and hare buttons state the real step in
    /// words, in each book's own unit.
    func testPlaybackBarSpeedButtonsStateTheirStepInWords() {
        let audio = makeReader(format: .audio)
        defer { audio.close() }
        XCTAssertEqual(audio.speedStepButtonLabel(forward: true), "Increase audio speed by 0.1 times")
        XCTAssertEqual(audio.speedStepButtonLabel(forward: false), "Decrease audio speed by 0.1 times")

        let text = makeReader(format: .txt)
        defer { text.close() }
        XCTAssertEqual(text.speedStepButtonLabel(forward: true), "Increase speed by 25 words per minute")
        XCTAssertEqual(text.speedStepButtonLabel(forward: false), "Decrease speed by 25 words per minute")
    }

    /// What VoiceOver hears as the voice, speed, pitch, and skipped sections
    /// change: each is one whole localized sentence (FR34), in English word
    /// for word as before.
    func testVoiceAndSpeedAnnouncementsAreWholeSentences() {
        typealias Words = VoiceAndSpeedWording
        XCTAssertEqual(Words.speedAnnouncement(wordsPerMinute: 225), "225 words per minute")
        XCTAssertEqual(Words.pitchAnnouncement(1.2), "Pitch 1.2")
        // The pitch is said with the region's decimal mark, as the pitch slider's value writes it (B24).
        InterfaceLanguage.withScope(language: "de", region: "DE") {
            XCTAssertEqual(Words.pitchAnnouncement(1.2), "Tonhöhe 1,2")
        }
        XCTAssertEqual(Words.voiceChanged(to: "Samantha"), "Voice changed to Samantha")
        XCTAssertEqual(Words.appliedAsGlobalDefaults, "Settings applied as global defaults")
        XCTAssertEqual(
            Words.audioSettingsReset(speed: "1.5 times speed", pitch: "1.0 times pitch"),
            "Audio settings reset to 1.5 times speed, 1.0 times pitch"
        )
        XCTAssertEqual(
            Words.defaultAudioSettings(speed: "1.5 times speed", pitch: "0.75 times pitch"),
            "Default audio settings: 1.5 times speed, 0.75 times pitch"
        )
        XCTAssertEqual(Words.sectionIncluded("Prologue"), "Section included: Prologue")
        XCTAssertEqual(Words.sectionSkipped("Prologue"), "Section skipped: Prologue")
        XCTAssertEqual(AudioSpeed.spokenLabel(for: 1.25), "1.25 times speed")
        XCTAssertEqual(AudioPitch.spokenLabel(for: 1.25), "1.25 times pitch")
        XCTAssertEqual(AudioPitch.spokenLabel(for: 9), "2.0 times pitch", "the pitch said is the one heard")
        XCTAssertEqual(AudioPitch.visibleLabel(for: 0.5), "0.5x")
        XCTAssertEqual(AudioPitch.stepHint(AudioPitch.step), "Changes the pitch in steps of 0.05 times")
    }

    /// Preserve the existing 25 WPM increment for text books.
    func testTextSpeedCommandsKeepWPMUnits() {
        let reader = makeReader(format: .txt)
        defer { reader.close() }
        reader.speechService.setSpeedRealtime(200)

        reader.stepSpeed(forward: true)

        XCTAssertEqual(reader.speechService.wordsPerMinute, 225)
        XCTAssertEqual(reader.book.localWPM, 225)
    }

    /// Reset must update the running audio service as well as saved state.
    func testAudioResetRestoresNormalRuntimeSpeed() {
        let reader = makeReader(format: .audio)
        defer { reader.close() }
        reader.adjustAudioSpeed(delta: 1)

        reader.resetToGlobalSettings()

        XCTAssertNil(reader.book.localWPM)
        XCTAssertEqual(reader.audioSpeed, 1)
        XCTAssertEqual(reader.audioPlaybackService.playbackSpeed, 1)
    }

    /// A text book's reset says it uses the global voice, speed, and pitch,
    /// the three settings it clears (not "voice and speed" alone).
    func testATextBooksResetSaysVoiceSpeedAndPitch() {
        let reader = makeReader(format: .txt, localWPM: 310)
        defer { reader.close() }

        let recorder = recordingAnnouncements { reader.resetToGlobalSettings() }

        XCTAssertEqual(recorder.announcements.map(\.message), ["Using global voice, speed, and pitch settings"])
        XCTAssertNil(reader.book.localWPM)
    }

    /// An audio multiplier must never replace a speech WPM preference, even
    /// if an older UI or a future command calls this method directly.
    func testAudioCannotSaveMultiplierAsGlobalWPM() {
        let reader = makeReader(format: .audio)
        defer { reader.close() }
        let oldSpeed = reader.settingsViewModel.wordsPerMinute
        reader.book.localWPM = 1.5

        reader.saveSettingsToGlobal()

        XCTAssertEqual(reader.settingsViewModel.wordsPerMinute, oldSpeed)
    }

    /// Copying a book's settings to the global defaults applies them and
    /// says they were applied, not saved (TODO A09).
    func testSavingToGlobalSettingsSaysTheSettingsWereApplied() throws {
        let settings = try makeIsolatedSettings()
        let reader = makeReader(format: .txt, localWPM: 310, settingsViewModel: settings)
        defer { reader.close() }

        let recorder = recordingAnnouncements { reader.saveSettingsToGlobal() }

        XCTAssertEqual(settings.wordsPerMinute, 310)
        XCTAssertEqual(recorder.announcements.map(\.message), ["Settings applied as global defaults"])
    }

    /// A save of those settings that fails is the settings model's to
    /// report, and it is: config.json's failure, once the save follows the
    /// change a moment later (PERF17), reaches the failure banner, which
    /// announces it on its own. The reader adds no second message.
    func testAFailedSettingsSaveIsLeftToTheFailureBanner() throws {
        let center = cleanSharedFailureCenter()
        let settings = try makeIsolatedSettings(configWrite: { _, _ in throw WriteRefused() })
        let reader = makeReader(format: .txt, localWPM: 310, settingsViewModel: settings)
        defer { reader.close() }
        // Opening the reader recorded its book as the last one opened, which
        // the app's own config.json takes once changes pause (PERF17). That
        // save succeeds, so it is made now: made later, it would settle the
        // failure this test looks for.
        ConfigService.shared.flushScheduledSave()

        let recorder = recordingAnnouncements { reader.saveSettingsToGlobal() }

        XCTAssertEqual(recorder.announcements.map(\.message), ["Settings applied as global defaults"])
        // Waited for, not a fixed window: the save follows the change by the
        // save delay, and when this test is the first of its run to start
        // speech it can come later than twice that (#741). Allowed five
        // seconds, it failed once under load (TODO 3960): the wait allows
        // thirty, and ends as soon as the failure is there.
        XCTAssertTrue(
            waitUntil(timeout: 30) { center.outstandingFailures().map(\.subject) == [.configuration] },
            "the failed save never reached the banner: \(center.outstandingFailures().map(\.subject))"
        )
    }

    // MARK: - Audio speed snapping and clamping

    /// Quarter steps saved by earlier releases, including both range bounds,
    /// must survive normalization unchanged so existing books keep their speed.
    func testLegacyAudioSpeedsStayExactOnTheGrid() {
        for legacy in [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3, 3.75, 4] {
            XCTAssertEqual(AudioSpeed.normalized(legacy), legacy)
        }
    }

    /// Floating-point drift and hand-edited values snap to the nearest 0.05,
    /// producing exactly the Double a decimal literal would.
    func testAudioSpeedSnapsDriftAndOffGridValuesToNearestFineStep() {
        XCTAssertEqual(AudioSpeed.normalized(1.0 + 0.1), 1.1)
        XCTAssertEqual(AudioSpeed.normalized(1.0 + 0.1 + 0.1), 1.2)
        XCTAssertEqual(AudioSpeed.normalized(0.25 + 17 * 0.05), 1.1)
        XCTAssertEqual(AudioSpeed.normalized(1.2345), 1.25)
        XCTAssertEqual(AudioSpeed.normalized(1.12), 1.1)
        XCTAssertEqual(AudioSpeed.normalized(1.13), 1.15)
    }

    /// Out-of-range values clamp to the nearest bound; damaged non-finite
    /// values fall back to normal speed instead of either extreme.
    func testAudioSpeedClampsOutOfRangeAndRejectsNonFiniteValues() {
        for belowRange in [-1, 0, 0.1, 0.24] {
            XCTAssertEqual(AudioSpeed.normalized(belowRange), 0.25, "\(belowRange)")
        }
        for aboveRange in [4.01, 4.2, 99] {
            XCTAssertEqual(AudioSpeed.normalized(aboveRange), 4, "\(aboveRange)")
        }
        // In-range values within half a fine step of a bound snap onto it.
        XCTAssertEqual(AudioSpeed.normalized(0.26), 0.25)
        XCTAssertEqual(AudioSpeed.normalized(3.99), 4)
        for damaged in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(AudioSpeed.normalized(damaged), 1, "\(damaged)")
        }
    }

    /// The player itself applies the normalized value, so its rate always
    /// equals the speed the reader shows and saves.
    func testAudioPlayerAppliesNormalizedSpeed() {
        let playback = AudioPlaybackService()

        playback.setSpeed(1.0 + 0.1)

        XCTAssertEqual(playback.playbackSpeed, 1.1)
    }

    /// Every write through the reader is snapped before it reaches the
    /// player, the reader's published value, or the saved library.
    func testAudioSpeedWritesAreSnappedBeforeSaving() {
        let reader = makeReader(format: .audio)
        defer { reader.close() }

        reader.setAudioSpeed(1.0 + 0.1 + 0.1)

        XCTAssertEqual(reader.audioSpeed, 1.2)
        XCTAssertEqual(reader.audioPlaybackService.playbackSpeed, 1.2)
        XCTAssertEqual(reader.book.localWPM, 1.2)
        XCTAssertEqual(reader.libraryViewModel.bookByID(reader.book.id)?.localWPM, 1.2)
    }

    /// A drifted or hand-edited saved multiplier is restored snapped, and the
    /// reader's total time agrees with the library row's estimate for it.
    func testRestoredAudioSpeedIsSnappedAndMatchesLibraryEstimate() throws {
        let reader = makeReader(format: .audio, localWPM: 1.2345, audioDuration: 120)
        defer { reader.close() }

        XCTAssertEqual(reader.audioSpeed, 1.25)
        let libraryEstimate = try XCTUnwrap(reader.book.estimatedTimeRemaining(wpm: 200, defaultAudioSpeed: AudioSpeed.normal))
        XCTAssertEqual(reader.totalEstimatedTime, libraryEstimate)
    }

    // MARK: - Per-book speed sheet

    /// Book Settings of `reader`'s book, over it.
    private func bookSettings(over reader: ReaderViewModel) -> BookSettingsModel {
        BookSettingsModel(book: reader.book, library: reader.libraryViewModel, settings: reader.settingsViewModel, reader: reader)
    }

    /// The sheet's slider moves by the fine step, lands on exact values, and
    /// updates the live player and the saved book immediately.
    func testTheSheetMovesAudioSpeedByFineSteps() {
        let reader = makeReader(format: .audio)
        defer { reader.close() }
        let sheet = bookSettings(over: reader)

        sheet.set(.audioSpeed, to: sheet.value(of: .audioSpeed) + AudioSpeed.fineStep)
        XCTAssertEqual(reader.audioSpeed, 1.05)
        sheet.set(.audioSpeed, to: sheet.value(of: .audioSpeed) + AudioSpeed.fineStep)
        XCTAssertEqual(reader.audioSpeed, 1.1)
        sheet.set(.audioSpeed, to: sheet.value(of: .audioSpeed) - AudioSpeed.fineStep)
        XCTAssertEqual(sheet.value(of: .audioSpeed), 1.05)
        XCTAssertEqual(reader.audioPlaybackService.playbackSpeed, 1.05)
        XCTAssertEqual(reader.libraryViewModel.bookByID(reader.book.id)?.localWPM, 1.05)
    }

    /// A slider position is lowerBound + k × step, which drifts in binary;
    /// the sheet must still store the exact decimal for that position.
    func testSheetSliderPositionsLandOnExactSpeeds() {
        let reader = makeReader(format: .audio)
        defer { reader.close() }
        let sheet = bookSettings(over: reader)

        let expectedSpeedByPosition: [Int: Double] = [0: 0.25, 15: 1, 17: 1.1, 35: 2, 75: 4]
        for (position, expected) in expectedSpeedByPosition {
            sheet.set(.audioSpeed, to: AudioSpeed.range.lowerBound + Double(position) * AudioSpeed.fineStep)
            XCTAssertEqual(reader.audioSpeed, expected, "Slider position \(position)")
        }
    }

    /// The slider's hint states the fine step in words.
    func testSheetControlHintStatesTheFineStep() {
        XCTAssertEqual(
            AudioSpeed.stepHint(AudioSpeed.fineStep),
            "Changes the speed in steps of 0.05 times"
        )
    }

    /// In the rendered sheet an audiobook's speed has one control, a slider,
    /// as a text book's has (TODO A11; a stepper beside it did the same
    /// thing), and its pitch one under it (FR81), never a stepper either.
    /// VoiceOver hears the speed's once, "Audio speed, 1.25 times speed",
    /// with the step as its hint, and its increment and decrement move by
    /// exactly the fine step.
    func testRenderedAudioSheetSetsTheSpeedWithOneSlider() throws {
        let reader = makeReader(format: .audio, localWPM: 1.25)
        defer { reader.close() }

        try withHostedControls(ReaderBookSettingsSheet(viewModel: reader)) { controls in
            let adjustable = controls.filter { [.slider, .incrementor].contains($0.role) }
            XCTAssertEqual(adjustable.map(\.role), [.slider, .slider, .slider], "\(controls.map(\.label))")
            XCTAssertEqual(
                adjustable.map(\.label),
                [BookSettingsWording.audioSpeedLabel, BookSettingsWording.audioPitchLabel, SettingsWording.headingPause],
                "the speed, pitch and pause in that order"
            )
            let pause = try XCTUnwrap(adjustable.last)
            XCTAssertEqual(pause.valueDescription, "Same as in Settings (None)")
            _ = pause.element.accessibilityPerformIncrement()
            XCTAssertEqual(reader.book.ownHeadingPause, 0)
            XCTAssertTrue(waitUntil(timeout: 30) { pause.element.accessibilityValueDescription() == "None" })
            let slider = try XCTUnwrap(adjustable.first)
            XCTAssertEqual(slider.label, BookSettingsWording.audioSpeedLabel)
            XCTAssertEqual(slider.label, "Audio speed")
            XCTAssertEqual(slider.valueDescription, "1.25 times speed")
            XCTAssertEqual(slider.hint, "Changes the speed in steps of 0.05 times", slider.element.attributeDump)
            // VoiceOver names the control a slider, and says the hint as its
            // hint, never in the role's place (SwiftUI's own slider on macOS
            // 27 put it there).
            XCTAssertEqual(slider.element.roleDescription, NSAccessibility.Role.slider.description(with: nil))

            _ = slider.element.accessibilityPerformIncrement()
            XCTAssertEqual(reader.audioSpeed, 1.3)
            // SwiftUI re-renders asynchronously; the spoken value must
            // follow, and the slider must receive 1.3 before it is adjusted
            // again. A busy Mac can hold the render past the default two
            // seconds; the wait ends as soon as the value is there.
            XCTAssertTrue(waitUntil(timeout: 30) { slider.element.accessibilityValueDescription() == "1.3 times speed" })

            _ = slider.element.accessibilityPerformDecrement()
            XCTAssertEqual(reader.audioSpeed, 1.25)
        }
    }

    /// The audiobook's pitch slider (FR81), under its speed's, is read as
    /// that one is: "Audio pitch, 1.25 times pitch", a slider, the step as
    /// its hint, and VoiceOver's increment and decrement move the book's
    /// pitch by exactly the fine step, its player's too.
    func testRenderedAudioSheetSetsThePitchWithOneSlider() throws {
        let reader = makeReader(format: .audio, localPitch: 1.25)
        defer { reader.close() }

        try withHostedControls(ReaderBookSettingsSheet(viewModel: reader)) { controls in
            let slider = try XCTUnwrap(
                controls.first { $0.role == .slider && $0.label == BookSettingsWording.audioPitchLabel },
                "\(controls.map(\.label))"
            )
            XCTAssertEqual(slider.label, "Audio pitch")
            XCTAssertEqual(slider.valueDescription, "1.25 times pitch")
            XCTAssertEqual(slider.hint, "Changes the pitch in steps of 0.05 times", slider.element.attributeDump)
            XCTAssertEqual(slider.element.roleDescription, NSAccessibility.Role.slider.description(with: nil))

            _ = slider.element.accessibilityPerformIncrement()
            XCTAssertEqual(reader.audioPitch, 1.3)
            XCTAssertEqual(reader.audioPlaybackService.pitch, 1.3)
            XCTAssertEqual(reader.book.localPitch, 1.3)
            XCTAssertTrue(waitUntil(timeout: 30) { slider.element.accessibilityValueDescription() == "1.3 times pitch" })

            _ = slider.element.accessibilityPerformDecrement()
            XCTAssertEqual(reader.audioPitch, 1.25)
        }
    }

    /// The sheet's Save and Reset buttons take their words from the wording
    /// type, so these words are pinned here: an audiobook's reset names the
    /// speed and pitch it returns to (FR81), a text book's names the global
    /// settings.
    func testTheSheetsSaveAndResetButtonsHavePinnedWords() {
        XCTAssertEqual(BookSettingsWording.saveButtonTitle, "Save to Global Settings")

        XCTAssertEqual(BookSettingsWording.resetButtonTitle(isAudioBook: true), "Reset to Normal Speed and Pitch")
        XCTAssertEqual(BookSettingsWording.resetButtonTitle(isAudioBook: false), "Reset to Global Settings")

        XCTAssertEqual(BookSettingsWording.resetLabel(isAudioBook: true), "Reset to normal audio speed and pitch")
        XCTAssertEqual(
            BookSettingsWording.resetLabel(isAudioBook: false),
            BookSettingsWording.resetToDefaultsLabel
        )

        XCTAssertEqual(
            BookSettingsWording.resetHint(isAudioBook: true),
            "Resets this book to 1.0 times speed, 1.0 times pitch"
        )
        XCTAssertEqual(
            BookSettingsWording.resetHint(isAudioBook: false),
            BookSettingsWording.resetToDefaultsHint
        )
    }

    /// Only text books offer speech controls. The text sheet is checked too,
    /// proving the harness can see voice and WPM controls when they exist.
    /// An audiobook's Audio pitch slider (FR81) is its recording's pitch, not
    /// a voice's: it is the one slider of its sheet that sets a pitch, the
    /// voice's Pitch slider is not there, and a text book's sheet has no Audio
    /// pitch slider. (Its heading and its Save and Reset buttons name the
    /// pitch too, so a control's words naming one prove nothing.)
    func testRenderedSheetOffersSpeechControlsOnlyForTextBooks() throws {
        let text = makeReader(format: .txt)
        defer { text.close() }
        try withHostedControls(ReaderBookSettingsSheet(viewModel: text)) { controls in
            XCTAssertTrue(controls.contains { $0.label == "Select voice for this book" })
            XCTAssertTrue(controls.contains { $0.valueDescription.hasSuffix("words per minute") })
            XCTAssertFalse(controls.contains { $0.label == BookSettingsWording.audioPitchLabel }, "\(controls.map(\.label))")
        }

        let audio = makeReader(format: .audio)
        defer { audio.close() }
        try withHostedControls(ReaderBookSettingsSheet(viewModel: audio)) { controls in
            let spoken = controls.map { "\($0.label) \($0.valueDescription)".lowercased() }
            for speechTerm in ["words per minute", "voice"] {
                XCTAssertFalse(spoken.contains { $0.contains(speechTerm) }, speechTerm)
            }
            XCTAssertFalse(controls.contains { $0.label == ReaderViewWording.pitchTitle }, "\(controls.map(\.label))")
            let pitchSliders = controls.filter { $0.role == .slider && $0.label.lowercased().contains("pitch") }
            XCTAssertEqual(pitchSliders.map(\.label), [BookSettingsWording.audioPitchLabel], "\(controls.map(\.label))")
            XCTAssertEqual(pitchSliders.map(\.valueDescription), ["1.0 times pitch"], "the recording's own pitch")
            let popUps = controls.filter { $0.role == .popUpButton }.map(\.label)
            XCTAssertEqual(popUps, ["End of book behavior for this book"])
        }
    }

    // MARK: - Playback settings steppers

    /// VoiceOver hears each stepper in the Playback settings by its label,
    /// once, with its value in words. A stepper's own title is spoken before
    /// its accessibility label even when hidden, so a hidden "Seconds" would
    /// be heard as "Seconds, Minimum pause threshold".
    func testPlaybackSettingsSteppersSpeakTheirLabelsOnce() throws {
        let settings = try makeIsolatedSettings()
        // The pause threshold's stepper shows only for a smart rewind.
        settings.rewindOnResumeUnit = .sentence
        settings.rewindSmartMode = true
        settings.rewindSmartThreshold = 30
        settings.sleepFadeOutDuration = 3

        // A window tall enough to lay out every section at once.
        withHostedView(
            PlaybackSettingsView().environmentObject(settings)
                .environmentObject(SoundEffectService(preferences: makeSandboxedPreferences("playback-settings-sounds"), player: SilentSoundEffectPlayer())),
            size: NSSize(width: 600, height: 1600),
            until: { steppers(in: $0).count == 2 }
        ) { hostingView in
            let found = steppers(in: hostingView)
            XCTAssertEqual(found.map(\.label), ["Minimum pause threshold", "Fade out duration"])
            XCTAssertEqual(found.map(\.valueDescription), ["30 seconds", "3 seconds"])
        }
    }

    /// The steppers VoiceOver finds in `view`, in the order it reads them.
    private func steppers(in view: NSView) -> [AccessibleControl] {
        accessibleControls(in: view).filter { $0.role == .incrementor }
    }

    // MARK: - The Audiobooks group (FR74)

    /// The Playback tab sets the default audiobook speed and pitch with one
    /// slider each, never a stepper beside it (the user's rule on duplicate
    /// controls): VoiceOver hears each by its name and value, its caption as
    /// its hint, and an increment moves the setting by the player's step.
    func testTheAudiobooksGroupHasOneSliderForTheSpeedAndOneForThePitch() throws {
        let settings = try makeIsolatedSettings()
        settings.defaultAudioSpeed = 1.5
        settings.defaultAudioPitch = 0.75
        let labels = [SettingsWording.defaultAudioSpeedLabel, SettingsWording.defaultAudioPitchLabel]
        // A window tall enough to lay out every section, the form held to
        // its size (`withHostedView`'s note on forms that outgrow it).
        let size = NSSize(width: 600, height: 2400)

        withHostedView(
            PlaybackSettingsView().environmentObject(settings)
                .environmentObject(SoundEffectService(preferences: makeSandboxedPreferences("playback-settings-sounds"), player: SilentSoundEffectPlayer()))
                .frame(width: size.width, height: size.height),
            size: size,
            until: { view in self.accessibleControls(in: view).filter { labels.contains($0.label) }.count == 2 }
        ) { hostingView in
            let pauses = accessibleControls(in: hostingView).filter { $0.label == SettingsWording.headingPause }
            XCTAssertEqual(pauses.map(\.role), [.slider])
            XCTAssertEqual(pauses.first?.hint, SettingsWording.headingPauseHint)
            _ = pauses.first?.element.accessibilityPerformIncrement()
            XCTAssertEqual(settings.headingPauseSeconds, 0.25)
            let found = accessibleControls(in: hostingView).filter { labels.contains($0.label) }
            XCTAssertEqual(found.map(\.role), [.slider, .slider], "no stepper beside either slider")
            XCTAssertEqual(found.map(\.label), ["Default audio speed", "Default audio pitch"])
            XCTAssertEqual(found.map(\.valueDescription), ["1.5 times speed", "0.75 times pitch"])
            XCTAssertEqual(
                found.map(\.hint),
                [SettingsWording.defaultAudioSpeedExplanation, SettingsWording.defaultAudioPitchExplanation]
            )
            let incrementors = accessibleControls(in: hostingView).filter {
                $0.role == .incrementor && labels.contains($0.label)
            }
            XCTAssertTrue(incrementors.isEmpty, "\(incrementors.map(\.label))")

            guard let speed = found.first, let pitch = found.last else { return }
            _ = speed.element.accessibilityPerformIncrement()
            XCTAssertEqual(settings.defaultAudioSpeed, 1.55)
            _ = pitch.element.accessibilityPerformDecrement()
            XCTAssertEqual(settings.defaultAudioPitch, 0.7)
        }
    }

    // MARK: - Restart-timer gesture step pickers

    /// VoiceOver hears each step picker of the restart-timer gesture by its
    /// label, once, with the step's event as its value (board #242). A
    /// picker's hidden title is spoken before its accessibility label, as a
    /// stepper's is, so a hidden "Event for step 1" would be heard as
    /// "Event for step 1, Step 1". A pop-up button's value is the title of
    /// the item it has chosen.
    func testGestureStepPickersSpeakTheirLabelsOnce() throws {
        let settings = try makeIsolatedSettings()
        // The pattern editor shows only while the gesture is on.
        settings.restartTimerGestureEnabled = true
        settings.restartTimerGesturePattern = "previousTrack,nextTrack,togglePlayPause"

        withHostedView(
            MiscellaneousSettingsView().environmentObject(settings),
            size: NSSize(width: 600, height: 1200),
            until: { popUpButtons(in: $0).count == 4 }
        ) { hostingView in
            // The Interface Language pop-up (FR39) comes first on the tab; the three step pickers follow it.
            let found = popUpButtons(in: hostingView)
            XCTAssertEqual(found.map(\.label), ["Interface Language", "Step 1", "Step 2", "Step 3"])
            XCTAssertEqual(
                found.map { $0.element.accessibilityValue() as? String },
                ["System (English)", "Previous track", "Next track", "Play/Pause toggle"]
            )
        }
    }

    /// Add step and a step's Remove say the pattern as it is then, as the
    /// iPhone's do. The Mac's said nothing until December 29, 2026.
    func testAChangedGestureStepSaysThePattern() throws {
        let settings = try makeIsolatedSettings()
        settings.restartTimerGestureEnabled = true
        settings.restartTimerGesturePattern = "previousTrack,nextTrack"
        let presses: [(button: String, steps: Int, said: String)] = [
            (MiscellaneousSettingsWording.addStepLabel, 3, "Current pattern: Previous track, then Next track, then Previous track"),
            (MiscellaneousSettingsWording.removeStepLabel(1), 2, "Current pattern: Next track, then Previous track"),
        ]

        let size = NSSize(width: 600, height: 1200)
        try withHostedView(
            MiscellaneousSettingsView().environmentObject(settings).frame(width: size.width, height: size.height),
            size: size,
            until: { popUpButtons(in: $0).count == 3 }
        ) { hostingView in
            for (label, steps, said) in presses {
                let controls = accessibleControls(in: hostingView)
                let button = try XCTUnwrap(controls.first { $0.label == label }, "\(controls.map(\.label))")
                let heard = recordingAnnouncementsAsHeard { _ in XCTAssertTrue(button.element.accessibilityPerformPress()) }
                XCTAssertEqual(heard.announcements.map(\.message), [said])
                // The Interface Language pop-up stands before the steps'.
                XCTAssertTrue(waitUntil { popUpButtons(in: hostingView).count == steps + 1 }, "\(label) left the steps as they were")
            }
        }
    }

    /// Reset to Default empties the instructions for descriptions of
    /// pictures and says their count. It said nothing until December 29, 2026.
    func testResettingTheDescriptionInstructionsSaysTheirCount() throws {
        let settings = try makeIsolatedSettings()
        settings.pictureDescriptionInstructions = "Name the harbour first."
        let sounds = SoundEffectService(preferences: makeSandboxedPreferences("picture-settings-sounds"), player: SilentSoundEffectPlayer())
        // Held to its window's size (`withHostedView`'s note on forms that outgrow it).
        let view = Form { PictureSettingsSection() }.environmentObject(settings).environmentObject(sounds)
            .frame(width: 450, height: 600)

        try withHostedControls(view) { controls in
            let reset = try XCTUnwrap(controls.first { $0.label == PictureWording.resetInstructions }, "\(controls.map(\.label))")
            let heard = recordingAnnouncementsAsHeard { _ in XCTAssertTrue(reset.element.accessibilityPerformPress()) }
            XCTAssertEqual(heard.announcements.map(\.message), ["Characters: 0 of 500"])
        }
        XCTAssertEqual(settings.pictureDescriptionInstructions, "")
    }

    /// The pop-up buttons VoiceOver finds in `view`, in the order it reads
    /// them.
    private func popUpButtons(in view: NSView) -> [AccessibleControl] {
        accessibleControls(in: view).filter { $0.role == .popUpButton }
    }

    // MARK: - Keeping audio multipliers out of speech WPM

    /// Opening an audio book must not push its saved multiplier into the
    /// speech engine, where 1.25 would clamp to 50 WPM and slow "Where Am I?".
    func testOpeningAudioBookLeavesSpeechSpeedAtGlobalDefault() {
        withGlobalSpeechSpeed(240) {
            let reader = makeReader(format: .audio, localWPM: 1.25)
            defer { reader.close() }

            XCTAssertEqual(reader.speechService.wordsPerMinute, 240)
            XCTAssertEqual(reader.audioSpeed, 1.25)
        }
    }

    /// Global speech-setting changes re-apply per-book overrides; for an
    /// audio book that must not include the multiplier stored in `localWPM`.
    func testSpeechSettingsChangeKeepsAudioMultiplierOutOfSpeechSpeed() {
        withGlobalSpeechSpeed(240) {
            let reader = makeReader(format: .audio, localWPM: 1.25)
            defer { reader.close() }

            NotificationCenter.default.post(name: .speechSettingsChanged, object: nil)

            XCTAssertEqual(reader.speechService.wordsPerMinute, 240)
            XCTAssertEqual(reader.audioSpeed, 1.25)
        }
    }

    /// Text books still apply their saved WPM when opened and after a global
    /// speech-setting change.
    func testTextBookStillAppliesItsSavedWPM() {
        withGlobalSpeechSpeed(240) {
            let reader = makeReader(format: .txt, localWPM: 300)
            defer { reader.close() }
            XCTAssertEqual(reader.speechService.wordsPerMinute, 300)

            NotificationCenter.default.post(name: .speechSettingsChanged, object: nil)

            XCTAssertEqual(reader.speechService.wordsPerMinute, 300)
        }
    }

    /// The audio write path must never store a multiplier in a text book's
    /// words-per-minute slot, even if a caller reaches it by mistake.
    func testSetAudioSpeedIgnoresTextBooks() {
        let reader = makeReader(format: .txt, localWPM: 300)
        defer { reader.close() }

        reader.setAudioSpeed(1.5)

        XCTAssertEqual(reader.book.localWPM, 300)
        XCTAssertEqual(reader.audioSpeed, 1)
    }

    // MARK: - Audio speed labels

    /// Visible text keeps hundredths only when present and always shows at
    /// least one decimal, so 1.25 is never displayed as 1.2 or 1.3.
    func testAudioSpeedVisibleLabels() {
        XCTAssertEqual(AudioSpeed.visibleLabel(for: 1), "1.0x")
        XCTAssertEqual(AudioSpeed.visibleLabel(for: 1.3), "1.3x")
        XCTAssertEqual(AudioSpeed.visibleLabel(for: 1.25), "1.25x")
        XCTAssertEqual(AudioSpeed.visibleLabel(for: 0.25), "0.25x")
        XCTAssertEqual(AudioSpeed.visibleLabel(for: 4), "4.0x")
        XCTAssertEqual(AudioSpeed.visibleLabel(for: 1.05), "1.05x")
    }

    /// VoiceOver and braille get the same number followed by "times speed".
    func testAudioSpeedSpokenLabels() {
        XCTAssertEqual(AudioSpeed.spokenLabel(for: 1), "1.0 times speed")
        XCTAssertEqual(AudioSpeed.spokenLabel(for: 1.3), "1.3 times speed")
        XCTAssertEqual(AudioSpeed.spokenLabel(for: 1.25), "1.25 times speed")
        XCTAssertEqual(AudioSpeed.spokenLabel(for: 0.25), "0.25 times speed")
        XCTAssertEqual(AudioSpeed.spokenLabel(for: 4), "4.0 times speed")
    }

    /// Labels name the speed that would actually play: drifted, raw, and
    /// damaged values are normalized before formatting.
    func testAudioSpeedLabelsDescribeNormalizedSpeed() {
        XCTAssertEqual(AudioSpeed.visibleLabel(for: 1.0 + 0.1), "1.1x")
        XCTAssertEqual(AudioSpeed.visibleLabel(for: 1.2345), "1.25x")
        XCTAssertEqual(AudioSpeed.visibleLabel(for: 9), "4.0x")
        XCTAssertEqual(AudioSpeed.spokenLabel(for: .nan), "1.0 times speed")
    }

    /// Exhaustively, every supported speed shows a number that parses back to
    /// exactly that speed, and its spoken label carries the same number.
    func testEverySupportedSpeedHasLosslessMatchingLabels() {
        for gridIndex in 5...80 {
            let speed = Double(gridIndex) / 20
            let number = String(AudioSpeed.visibleLabel(for: speed).dropLast())

            XCTAssertEqual(Double(number), speed, "Visible label for \(speed)")
            XCTAssertEqual(AudioSpeed.spokenLabel(for: speed), "\(number) times speed")
        }
    }

    /// Run `body` with a known global speech speed so WPM assertions are
    /// exact, then restore the saved preference (removing it if it was unset).
    ///
    /// Unlike every other preference in the hosted tests, this one is still
    /// written to the standard store, the developer's own preferences: the
    /// reader builds its speech service with `SpeechService()`, whose global
    /// speed comes from there. Once that initializer reads
    /// `TextMouthRuntime.current.preferences` (TODO Q01 follow-up), this
    /// helper should write that store instead.
    private func withGlobalSpeechSpeed(_ wordsPerMinute: Double, _ body: () -> Void) {
        let defaults = UserDefaults.standard
        let savedSpeed = defaults.object(forKey: "wordsPerMinute")
        defer { defaults.set(savedSpeed, forKey: "wordsPerMinute") }
        defaults.set(wordsPerMinute, forKey: "wordsPerMinute")
        body()
    }

    /// Use an isolated notification center and a nonexistent file: these
    /// settings operations do not need parsing or an active audio device.
    /// `localWPM` holds words per minute for text books and the playback
    /// multiplier for audio books, matching the persisted schema. A test
    /// that changes the global settings passes a settings model of its own
    /// (`makeIsolatedSettings`).
    private func makeReader(
        format: BookFormat,
        localWPM: Double? = nil,
        localPitch: Double? = nil,
        audioDuration: TimeInterval? = nil,
        settingsViewModel: SettingsViewModel? = nil
    ) -> ReaderViewModel {
        let book = Book(
            title: "Playback Settings",
            format: format,
            filePath: "/tmp/\(UUID().uuidString).\(format.isAudio ? "wav" : "txt")",
            md5Hash: UUID().uuidString,
            localWPM: localWPM,
            localPitch: localPitch,
            audioDuration: audioDuration
        )
        let library = LibraryViewModel()
        library.library = Library(books: [book])
        return ReaderViewModel(
            book: book,
            libraryViewModel: library,
            // Preferences of the test's own: the audiobook's global speed
            // (FR71) is one of them, and the shared store may hold another
            // test's.
            settingsViewModel: settingsViewModel ?? SettingsViewModel(
                notificationCenter: NotificationCenter(),
                initializeServices: false,
                userDefaults: makeSandboxedPreferences("playback-settings-audit")
            )
        )
    }
}
