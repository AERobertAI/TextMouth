import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The iPhone's Transcription settings (FU54): the state of the chosen language's speech model, the Download button, its
/// progress, and Cancel Download, which are the Transcribe Audio sheet's own words and steps without the sheet.
///
/// Every test gives the model a scripted installer and a scripted system: nothing downloads, nothing is spoken aloud, and
/// nothing reads the recognizer. Each wait has its own limit.
@MainActor
final class PhoneSpeechModelDownloadTests: XCTestCase {

    // MARK: - The Scripts

    /// A failure with a sentence of its own, as the system's errors have.
    private struct ScriptedFailure: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    /// An installer that never downloads: it records the languages it was asked for and plays one script.
    private actor ScriptedInstaller: TranscriptionModelInstalling {
        /// What the installer does when asked.
        enum Script {
            /// Installs at once, reporting everything done.
            case finish
            /// Fails with the sentence.
            case fail(String)
            /// Reports `share` and then waits, with a limit of its own, to be cancelled.
            case hold(share: Double)
            /// As `hold`, but a cancel ends it with an error of the system's own, the sentence, not CancellationError.
            case holdThenFailOnCancel(share: Double, reason: String)
        }

        /// What it does.
        let script: Script
        /// Told when an install finished, as the system's list of installed languages would change.
        let onInstalled: @Sendable () async -> Void
        /// The languages asked for, as BCP 47 identifiers, in order.
        private(set) var requested: [String] = []
        /// How many installs finished.
        private(set) var finished = 0
        /// Whether an install saw its task cancelled.
        private(set) var sawCancellation = false

        init(_ script: Script, onInstalled: @escaping @Sendable () async -> Void = {}) {
            self.script = script
            self.onInstalled = onInstalled
        }

        func install(locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws {
            requested.append(locale.identifier(.bcp47))
            switch script {
            case .finish:
                progress(1)
                finished += 1
                await onInstalled()
            case .fail(let reason):
                throw ScriptedFailure(reason: reason)
            case .hold(let share):
                progress(share)
                try await waitForCancel(throwing: CancellationError())
            case .holdThenFailOnCancel(let share, let reason):
                progress(share)
                try await waitForCancel(throwing: ScriptedFailure(reason: reason))
            }
        }

        /// Waits until the install's task is cancelled, then throws `error`; five seconds, in hundredths of one, is the
        /// wait's own limit.
        private func waitForCancel(throwing error: any Error) async throws {
            for _ in 0..<500 {
                if Task.isCancelled {
                    sawCancellation = true
                    throw error
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            throw ScriptedFailure(reason: "the scripted installer was never cancelled")
        }
    }

    /// Where the scripted system says each model stands, which a test changes as the system's answer would change.
    private actor ScriptedStatus {
        /// The answer to every question.
        private var status: TranscriptionAvailability.ModelStatus
        /// How many times the system was asked.
        private(set) var asked = 0

        init(_ status: TranscriptionAvailability.ModelStatus) {
            self.status = status
        }

        func answer() -> TranscriptionAvailability.ModelStatus {
            asked += 1
            return status
        }

        func set(_ status: TranscriptionAvailability.ModelStatus) {
            self.status = status
        }
    }

    /// What VoiceOver was told.
    private final class Spoken {
        var lines: [String] = []
    }

    /// A model over a scripted system and installer, with what it said aloud kept in `spoken`.
    private func makeModel(
        status: ScriptedStatus,
        installer: ScriptedInstaller,
        support: TranscriptionAvailability.SystemSupport = .available,
        spoken: Spoken = Spoken()
    ) -> PhoneSpeechModelDownload {
        PhoneSpeechModelDownload(services: PhoneSpeechModelServices(
            systemSupport: { support },
            modelStatus: { _ in await status.answer() },
            installer: installer,
            announce: { spoken.lines.append($0) }
        ))
    }

    /// Waits, for at most five seconds, until `condition` holds; whether it did.
    private func eventually(_ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }

    /// The US English locale, as the recognizer serves it.
    private let american = Locale(identifier: "en-US")

    /// The sheet shared by both apps, asking only the same scripted
    /// system and installer as Settings. No book or library is opened.
    private func makeSheet(
        language: String = "en-US", status: ScriptedStatus, installer: ScriptedInstaller
    ) -> TranscriptionSheetModel {
        var services = TranscriptionSheetServices.live
        services.systemSupport = { .available }
        services.languagesToTry = { [language] }
        services.modelStatus = { _ in await status.answer() }
        services.installer = installer
        services.readTranscript = { _ in (.missing, .missing) }
        services.isTextInCloud = { _ in false }
        services.center = TranscriptionJobCenter()
        services.announce = { _, _ in }
        let book = Book(title: "Lessons", format: .audio, filePath: "/nonexistent/lessons.mp3", md5Hash: "lessons")
        return TranscriptionSheetModel(request: .book(book), library: nil, services: services)
    }

    /// Another app's download has progress but no local task to cancel.
    /// Its sheet still has its opening announcement and requests no move.
    func testTheSheetOffersOnlyProgressForAnExternalDownload() async {
        let installer = ScriptedInstaller(.finish)
        let sheet = makeSheet(status: ScriptedStatus(.downloading(american)), installer: installer)
        await sheet.load()
        XCTAssertEqual(sheet.downloadLine, "Downloading the English model…")
        XCTAssertFalse(sheet.offersCancel)
        XCTAssertFalse(sheet.offersDownload)
        XCTAssertFalse(sheet.canTranscribe)
        XCTAssertEqual(sheet.focusTarget, .keepFocus)
        XCTAssertNotNil(sheet.announcement)
        sheet.downloadModel()
        let requested = await installer.requested
        XCTAssertTrue(requested.isEmpty)
    }

    /// The same progress after a press of Download has a working cancel.
    func testTheSheetOffersCancelOnlyWhileItsOwnDownloadRuns() async {
        let installer = ScriptedInstaller(.hold(share: 0.4))
        let sheet = makeSheet(status: ScriptedStatus(.needsDownload(american)), installer: installer)
        await sheet.load()
        XCTAssertFalse(sheet.offersCancel)
        sheet.downloadModel()
        XCTAssertTrue(sheet.offersCancel)
        XCTAssertEqual(sheet.focusTarget, .cancelDownload)
        let reported = await eventually { sheet.modelState == .downloading(0.4) }
        XCTAssertTrue(reported)
        sheet.cancelDownload()
        let ended = await eventually { sheet.offersDownload }
        XCTAssertTrue(ended)
        XCTAssertFalse(sheet.offersCancel)
        let cancelled = await installer.sawCancellation
        XCTAssertTrue(cancelled)
    }

    // MARK: - Each State

    /// An installed model says so, and offers nothing to download.
    func testAnInstalledModelSaysInstalledAndOffersNoDownload() async {
        let model = makeModel(status: ScriptedStatus(.installed(american)), installer: ScriptedInstaller(.finish))
        await model.show(language: "en-US")
        XCTAssertEqual(model.state, .installed)
        XCTAssertEqual(model.languageLine, "Language: English (United States), installed.")
        XCTAssertFalse(model.offersDownload)
        XCTAssertNil(model.downloadLine)
    }

    /// A model that is missing says it needs a download and offers the Mac's Download button, naming the language and the
    /// size.
    func testAMissingModelNeedsADownloadAndOffersTheButton() async {
        let model = makeModel(status: ScriptedStatus(.needsDownload(american)), installer: ScriptedInstaller(.finish))
        await model.show(language: "en-US")
        XCTAssertEqual(model.state, .needsDownload)
        XCTAssertEqual(model.languageLine, "Language: English (United States), needs download.")
        XCTAssertTrue(model.offersDownload)
        XCTAssertEqual(model.downloadTitle, "Download the English model, about 140 MB")
    }

    /// Every English region uses the measured model. No size was
    /// measured for French, even with a region in the chosen identifier.
    func testOnlyTheMeasuredModelHasASizeInSettingsAndBothSheets() async {
        for (language, title) in [
            ("en-GB", "Download the English model, about 140 MB"),
            ("fr-CA", "Download the French model"),
            ("de-DE", "Download the German model")
        ] {
            let status = ScriptedStatus(.needsDownload(Locale(identifier: language)))
            let installer = ScriptedInstaller(.finish)
            let settings = makeModel(status: status, installer: installer)
            let sheet = makeSheet(language: language, status: status, installer: installer)
            await settings.show(language: language)
            await sheet.load()
            XCTAssertEqual(settings.downloadTitle, title, language)
            XCTAssertEqual(sheet.downloadTitle, title, language)
            let requested = await installer.requested
            XCTAssertTrue(requested.isEmpty, "Showing a size must not start a download")
        }
    }

    /// A language the recognizer cannot transcribe says so and offers no download.
    func testAnUnsupportedLanguageSaysSoAndOffersNoDownload() async {
        let model = makeModel(status: ScriptedStatus(.unsupported), installer: ScriptedInstaller(.finish))
        await model.show(language: "tlh")
        XCTAssertEqual(model.state, .unsupported)
        XCTAssertTrue(model.languageLine.hasSuffix(", not supported."), model.languageLine)
        XCTAssertFalse(model.offersDownload)
    }

    /// While the system is asked, the line says it is checking; a model the system is already downloading says so, with
    /// its progress line, but neither Download nor a Cancel Download that would stop nothing, since the download is not
    /// TextMouth's.
    func testCheckingAndDownloadingByAnotherAppAreSaid() async {
        let installer = ScriptedInstaller(.finish)
        let model = makeModel(status: ScriptedStatus(.downloading(american)), installer: installer)
        XCTAssertEqual(model.state, .checking)
        XCTAssertEqual(model.languageLine, "Checking the speech model…")
        await model.show(language: "en-US")
        XCTAssertEqual(model.state, .downloading(nil))
        XCTAssertEqual(model.languageLine, "Language: English (United States), downloading.")
        XCTAssertEqual(model.downloadLine, "Downloading the English model…")
        XCTAssertFalse(model.offersCancel, "Cancel Download was offered for a download that is not TextMouth's")
        XCTAssertFalse(model.offersDownload)
        model.download()
        let requested = await installer.requested
        XCTAssertEqual(requested, [], "a download the system runs already was asked for again")
    }

    /// An iPhone that cannot run the recognizer says so in its own words, with nothing to download.
    func testAnIPhoneThatCannotTranscribeSaysSo() async {
        let status = ScriptedStatus(.needsDownload(american))
        let model = makeModel(status: status, installer: ScriptedInstaller(.finish), support: .unavailableOnThisMac)
        await model.show(language: "en-US")
        XCTAssertEqual(model.state, .unavailable)
        XCTAssertEqual(model.languageLine, "This iPhone can't run the speech model that transcription uses.")
        XCTAssertFalse(model.offersDownload)
        let asked = await status.asked
        XCTAssertEqual(asked, 0, "the system's models were asked for on an iPhone that cannot run them")
    }

    // MARK: - Downloading

    /// Looking at a language, or choosing another, never downloads: only `download()` asks the installer.
    func testShowingALanguageNeverAsksTheInstaller() async {
        let installer = ScriptedInstaller(.finish)
        let model = makeModel(status: ScriptedStatus(.needsDownload(american)), installer: installer)
        await model.show(language: "en-US")
        await model.show(language: "en-GB")
        let requested = await installer.requested
        XCTAssertEqual(requested, [], "a model was asked for without the Download button")
    }

    /// Pressing Download asks the installer for the language chosen, as the recognizer serves it, once; and when it has
    /// finished the model is read again, installed, and VoiceOver hears it in the iPhone's words, which name no book to
    /// transcribe, since Settings has none open.
    func testPressingDownloadAsksTheInstallerForTheChosenLanguage() async {
        let british = Locale(identifier: "en-GB")
        let status = ScriptedStatus(.needsDownload(british))
        let spoken = Spoken()
        let installer = ScriptedInstaller(.finish, onInstalled: { await status.set(.installed(british)) })
        let model = makeModel(status: status, installer: installer, spoken: spoken)
        await model.show(language: "en-GB")
        model.download()
        let installed = await eventually { model.state == .installed }
        XCTAssertTrue(installed, "the download never ended")
        let requested = await installer.requested
        XCTAssertEqual(requested, ["en-GB"], "Download did not ask the installer for the chosen language")
        XCTAssertEqual(model.languageLine, "Language: English (United Kingdom), installed.")
        XCTAssertEqual(spoken.lines, ["The English model is downloaded."])
        XCTAssertEqual(PhoneSettingsWording.speechModelDownloaded(languageName: "English"), "The English model is downloaded.")
        XCTAssertNil(model.notice)
        XCTAssertNil(model.downloadingLanguage)
    }

    /// A press while the model is not missing does nothing: an installed model, and a second press while it downloads.
    func testDownloadDoesNothingUnlessTheModelIsMissing() async {
        let installed = makeModel(status: ScriptedStatus(.installed(american)), installer: ScriptedInstaller(.finish))
        await installed.show(language: "en-US")
        installed.download()
        XCTAssertEqual(installed.state, .installed)

        let installer = ScriptedInstaller(.hold(share: 0.1))
        let model = makeModel(status: ScriptedStatus(.needsDownload(american)), installer: installer)
        await model.show(language: "en-US")
        model.download()
        let shown = await eventually { model.state == .downloading(0.1) }
        XCTAssertTrue(shown, "the download never showed its share")
        model.download()
        XCTAssertEqual(model.state, .downloading(0.1), "a second press started the download's line again")
        let requested = await installer.requested
        XCTAssertEqual(requested, ["en-US"], "a second press asked for a second download")
        model.cancelDownload()
        _ = await eventually { model.state == .needsDownload }
    }

    /// The language shown again while its model downloads, as the section's row scrolls back into view or Settings opens
    /// again, keeps the download with its share and its Cancel Download, and asks the system nothing.
    func testShowingTheLanguageAgainKeepsItsDownload() async {
        let status = ScriptedStatus(.needsDownload(american))
        let installer = ScriptedInstaller(.hold(share: 0.3))
        let model = makeModel(status: status, installer: installer)
        await model.show(language: "en-US")
        model.download()
        let shown = await eventually { model.state == .downloading(0.3) }
        XCTAssertTrue(shown, "the download never showed its share")
        let askedBefore = await status.asked

        await model.show(language: "en-US")

        XCTAssertEqual(model.state, .downloading(0.3), "showing the language again stopped its download")
        XCTAssertTrue(model.offersCancel)
        let sawCancellation = await installer.sawCancellation
        XCTAssertFalse(sawCancellation, "showing the language again cancelled its download")
        let askedAfter = await status.asked
        XCTAssertEqual(askedAfter, askedBefore, "the system was asked again while the model downloads")
        model.cancelDownload()
        _ = await eventually { model.state == .needsDownload }
    }

    /// While the model downloads, the line shows its share as the Mac's sheet words it, and a share outside 0 to 1 is held
    /// to it.
    func testTheDownloadShowsItsShare() async {
        let installer = ScriptedInstaller(.hold(share: 0.4))
        let model = makeModel(status: ScriptedStatus(.needsDownload(american)), installer: installer)
        await model.show(language: "en-US")
        model.download()
        XCTAssertEqual(model.state, .downloading(nil), "the download shows no progress line before its first report")
        XCTAssertEqual(model.downloadLine, "Downloading the English model…")
        let shown = await eventually { model.state == .downloading(0.4) }
        XCTAssertTrue(shown, "the share done never showed")
        XCTAssertEqual(model.downloadLine, "Downloading the English model: 40 percent.")
        XCTAssertEqual(model.downloadFraction, 0.4)
        XCTAssertFalse(model.offersDownload, "Download stayed while the model downloads")
        model.cancelDownload()
        _ = await eventually { model.state == .needsDownload }
    }

    // MARK: - Cancelling

    /// Cancel Download stops the installer and installs nothing: the model needs its download again, the line says it was
    /// cancelled, and VoiceOver hears it.
    func testCancelStopsTheInstallerAndInstallsNothing() async {
        let spoken = Spoken()
        let installer = ScriptedInstaller(.hold(share: 0.2))
        let model = makeModel(status: ScriptedStatus(.needsDownload(american)), installer: installer, spoken: spoken)
        await model.show(language: "en-US")
        model.download()
        let shown = await eventually { model.state == .downloading(0.2) }
        XCTAssertTrue(shown)
        model.cancelDownload()
        let ended = await eventually { model.state == .needsDownload }
        XCTAssertTrue(ended, "Cancel Download left the model downloading")
        let sawCancellation = await installer.sawCancellation
        let finished = await installer.finished
        XCTAssertTrue(sawCancellation, "Cancel Download never reached the installer")
        XCTAssertEqual(finished, 0, "a cancelled download installed the model")
        XCTAssertEqual(model.notice, "The English model's download was cancelled.")
        XCTAssertEqual(spoken.lines, ["The English model's download was cancelled."])
        XCTAssertTrue(model.offersDownload, "Download did not come back after Cancel Download")
        XCTAssertFalse(model.offersCancel)
    }

    /// A cancel that the system ends with an error of its own, not CancellationError, is still said as a cancel, never as
    /// a download that failed.
    func testACancelTheSystemEndsWithItsOwnErrorIsSaidAsACancel() async {
        let spoken = Spoken()
        let installer = ScriptedInstaller(.holdThenFailOnCancel(share: 0.5, reason: "The operation couldn't be completed."))
        let model = makeModel(status: ScriptedStatus(.needsDownload(american)), installer: installer, spoken: spoken)
        await model.show(language: "en-US")
        model.download()
        let shown = await eventually { model.state == .downloading(0.5) }
        XCTAssertTrue(shown)
        model.cancelDownload()
        let ended = await eventually { model.notice != nil }
        XCTAssertTrue(ended, "the cancelled download never ended")
        XCTAssertEqual(model.notice, "The English model's download was cancelled.")
        XCTAssertEqual(spoken.lines, ["The English model's download was cancelled."])
        XCTAssertEqual(model.state, .needsDownload)
    }

    /// A download that fails says so with the system's own sentence, and Download comes back.
    func testAFailedDownloadSaysTheSystemsError() async {
        let spoken = Spoken()
        let installer = ScriptedInstaller(.fail("The network connection was lost."))
        let model = makeModel(status: ScriptedStatus(.needsDownload(american)), installer: installer, spoken: spoken)
        await model.show(language: "en-US")
        model.download()
        let ended = await eventually { model.notice != nil }
        XCTAssertTrue(ended, "a failed download said nothing")
        let expected = "The English model couldn't be downloaded: The network connection was lost."
        XCTAssertEqual(model.notice, expected)
        XCTAssertEqual(spoken.lines, [expected])
        XCTAssertEqual(model.state, .needsDownload)
        XCTAssertTrue(model.offersDownload)
    }

    /// Choosing another language while a download runs stops it and shows the new language's model. Since the person did
    /// not press Cancel Download, VoiceOver hears that the download was cancelled, but the notice is not shown under the
    /// new language, and Download is offered for it once the old download has ended.
    func testChoosingAnotherLanguageStopsTheDownloadAndSaysSo() async {
        let spoken = Spoken()
        let installer = ScriptedInstaller(.hold(share: 0.3))
        let model = makeModel(status: ScriptedStatus(.needsDownload(american)), installer: installer, spoken: spoken)
        await model.show(language: "en-US")
        model.download()
        let shown = await eventually { model.state == .downloading(0.3) }
        XCTAssertTrue(shown)
        await model.show(language: "fr-FR")
        XCTAssertEqual(model.language, "fr-FR")
        XCTAssertEqual(model.state, .needsDownload)
        let cancelled = await eventually { await installer.sawCancellation }
        XCTAssertTrue(cancelled, "choosing another language left the download running")
        let ended = await eventually { model.downloadingLanguage == nil }
        XCTAssertTrue(ended, "the stopped download never ended")
        XCTAssertEqual(spoken.lines, ["The English model's download was cancelled."])
        XCTAssertNil(model.notice, "the English download's notice was shown under French")
        XCTAssertEqual(model.state, .needsDownload)
        XCTAssertTrue(model.offersDownload, "Download was not offered for the language chosen")
        XCTAssertFalse(model.offersCancel)
    }

    // MARK: - The Section's Words

    /// The section's heading, row, hints, and footer: the Mac's words where the Mac has them, and the iPhone's where the
    /// Mac's name a Mac.
    func testTheSectionsWords() {
        XCTAssertEqual(PhoneSettingsSection.transcription.title, "Transcription")
        XCTAssertEqual(TranscriptionWording.languageLabel, "Transcription language")
        // Both uses of the model: Transcribe Audio… (DR27) and the naming of chapters at import (FU54).
        XCTAssertEqual(
            PhoneSettingsWording.speechModelFooter,
            "Transcribe Audio uses the speech model of the language chosen here. "
                + "TextMouth names a talking book's numbered chapters from their audio, with the speech model for the book's language. "
                + "Nothing downloads until you press Download."
        )
        XCTAssertEqual(
            PhoneSettingsWording.transcriptionLanguageHint,
            "Sets the language of the speech model. A language marked needs download downloads only when you press Download."
        )
        XCTAssertEqual(
            PhoneSettingsWording.speechModelDownloadHint,
            "Downloads the speech model from Apple, kept and shared by iOS. Nothing else is downloaded, and the book's audio never leaves this iPhone."
        )
        XCTAssertEqual(TranscriptionWording.cancelDownloadTitle, "Cancel Download")
        XCTAssertEqual(TranscriptionWording.cancelDownloadHint, "Stops the download. Nothing is installed.")
        let iPhoneLines = [
            PhoneSettingsWording.speechModelFooter,
            PhoneSettingsWording.speechModelDownloadHint,
            PhoneSettingsWording.transcriptionLanguageHint,
            PhoneSettingsWording.speechModelDownloaded(languageName: "English"),
        ]
        for words in iPhoneLines {
            XCTAssertFalse(words.contains("Mac"), "an iPhone line names a Mac: \(words)")
        }
    }

    /// The section sits right after Pictures, among the settings of what the book's audio and text become. Feeds follows
    /// it, which `PhoneFeedSettingsTests.testTheSectionIsFeedsAfterTranscription` checks.
    func testTheSectionComesAfterPictures() throws {
        let sections = PhoneSettingsSection.allCases
        let pictures = try XCTUnwrap(sections.firstIndex(of: .pictures))
        XCTAssertEqual(sections.dropFirst(pictures + 1).first, .transcription)
    }
}
