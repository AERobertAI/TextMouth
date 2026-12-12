import Foundation

// MARK: - What the Section Reaches

/// What the iPhone's Transcription settings ask of the system and the app: whether this iPhone can run the speech
/// recognizer, where a language's model stands, what downloads it, and how a message reaches VoiceOver. The app's own,
/// unless a test passes its own, which download nothing (FU54).
struct PhoneSpeechModelServices {
    /// Whether this iPhone's system can transcribe.
    var systemSupport: @MainActor () -> TranscriptionAvailability.SystemSupport
    /// Where a language's model stands; asks only, never downloads.
    var modelStatus: @Sendable (Locale) async -> TranscriptionAvailability.ModelStatus
    /// What downloads a model, when the person presses Download.
    var installer: any TranscriptionModelInstalling
    /// Speaks a message through VoiceOver.
    var announce: @MainActor (String) -> Void

    /// The app's own: this iPhone's recognizer and its models, the Mac's installer, and VoiceOver.
    @MainActor
    static var live: PhoneSpeechModelServices {
        PhoneSpeechModelServices(
            systemSupport: { TranscriptionAvailability.systemSupport },
            modelStatus: { await TranscriptionAvailability.modelStatus(for: $0) },
            installer: SystemTranscriptionModelInstaller(),
            announce: { VoiceOverAnnouncer.announce($0) }
        )
    }
}

// MARK: - The Model Download

/// The speech model of the transcription language, as the iPhone's Settings show it and download it (FU54): where the
/// model stands (installed, needing a download, downloading with its share done, not supported), the Download button's
/// words, and the download itself with its Cancel Download. It is the Transcribe Audio sheet's model download
/// (`TranscriptionSheetModel`) without the sheet: the same installer, the same states, and the same words.
///
/// Nothing downloads unless `download()` is called, which only the Download button does: choosing a language, opening
/// Settings, and importing a book (`ChapterNameTranscriber` only asks) never download a model.
@MainActor
final class PhoneSpeechModelDownload: ObservableObject {
    /// Where the chosen language's model stands.
    enum State: Equatable {
        /// The system is being asked.
        case checking
        /// This iPhone cannot run the recognizer, for the reason in `unavailableReason`.
        case unavailable
        /// The recognizer cannot transcribe the language.
        case unsupported
        /// The model must be downloaded; Download is offered.
        case needsDownload
        /// The model is downloading: the share done from 0 to 1, or nil before its size is known.
        case downloading(Double?)
        /// The model is on this iPhone.
        case installed
    }

    /// Where the chosen language's model stands.
    @Published private(set) var state: State = .checking
    /// What the last download came to when it did not install the model: that it was cancelled, or why it failed.
    @Published private(set) var notice: String?
    /// Why this iPhone cannot transcribe, while `state` is `.unavailable`.
    private(set) var unavailableReason: String?
    /// The language chosen, a BCP 47 identifier, as the setting holds it.
    private(set) var language = ""

    /// What the model reaches.
    private let services: PhoneSpeechModelServices
    /// The locale the recognizer's model for `language` serves, once known: what the installer is asked for.
    private var modelLocale: Locale?
    /// The download under way.
    private var downloadTask: Task<Void, Never>?
    /// Counts the languages shown, so a check or a download that ends after another language was chosen is ignored.
    private var generation = 0

    /// - Parameter services: What the model reaches: the app's own, unless a test passes its own.
    init(services: PhoneSpeechModelServices = .live) {
        self.services = services
    }

    // MARK: Looking

    /// Shows `language`: stops a download of the language shown before, and asks where its model stands. Asks only; it
    /// downloads nothing.
    func show(language: String) async {
        generation += 1
        let current = generation
        downloadTask?.cancel()
        downloadTask = nil
        self.language = language
        modelLocale = nil
        notice = nil
        state = .checking
        switch services.systemSupport() {
        case .available:
            break
        case .needsNewerSystem:
            unavailableReason = TranscriptionWording.failed(TranscriptionError.needsNewerSystem)
            state = .unavailable
            return
        case .unavailableOnThisMac:
            unavailableReason = PhoneSettingsWording.speechModelUnavailable
            state = .unavailable
            return
        }
        let status = await services.modelStatus(Locale(identifier: language))
        // Another language was chosen while the system answered.
        guard current == generation else { return }
        apply(status)
    }

    /// Takes the system's `status` as the state, keeping the locale an installer is to be asked for.
    private func apply(_ status: TranscriptionAvailability.ModelStatus) {
        switch status {
        case .unsupported:
            state = .unsupported
        case .needsDownload(let locale):
            modelLocale = locale
            state = .needsDownload
        case .downloading:
            state = .downloading(nil)
        case .installed:
            state = .installed
        }
    }

    // MARK: Downloading

    /// Downloads the language's model, which the person asked for by pressing Download: the progress line shows its share,
    /// Cancel Download stops it, and VoiceOver hears how it ended. The download goes on if Settings is left, and says how
    /// it ended wherever the person is.
    func download() {
        guard state == .needsDownload, let locale = modelLocale, downloadTask == nil else { return }
        state = .downloading(nil)
        notice = nil
        let current = generation
        let installer = services.installer
        // Each share done is shown on the main actor, as it is reported.
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in
                self?.showProgress(fraction, of: current)
            }
        }
        downloadTask = Task {
            let failure: Error?
            do {
                try await installer.install(locale: locale, progress: report)
                failure = nil
            } catch {
                failure = error
            }
            await downloadEnded(failure, of: current)
        }
    }

    /// Stops the download under way; nothing is installed.
    func cancelDownload() {
        downloadTask?.cancel()
    }

    /// Shows that `fraction` of the download of generation `current` is done, while it runs.
    private func showProgress(_ fraction: Double, of current: Int) {
        guard current == generation, case .downloading = state, fraction.isFinite else { return }
        state = .downloading(min(1, max(0, fraction)))
    }

    /// Ends the download of generation `current`: one that finished has the model's status read again, so the state
    /// follows what the system installed; one cancelled or failed says so. A download of a language no longer shown ends
    /// silently.
    private func downloadEnded(_ error: Error?, of current: Int) async {
        guard current == generation else { return }
        downloadTask = nil
        let name = modelLanguageName
        if let error {
            state = .needsDownload
            let words: String
            if error is CancellationError {
                words = TranscriptionWording.downloadCancelled(languageName: name)
            } else {
                words = TranscriptionWording.downloadFailed(languageName: name, reason: error.localizedDescription)
            }
            notice = words
            services.announce(words)
            return
        }
        let status = await services.modelStatus(Locale(identifier: language))
        guard current == generation else { return }
        apply(status)
        if state == .installed {
            services.announce(TranscriptionWording.downloaded(languageName: name))
        }
    }

    // MARK: What the Section Shows

    /// The name the language's model goes by, without its region: "English".
    var modelLanguageName: String {
        TranscriptionWording.modelLanguageName(of: language)
    }

    /// The language line, as the Transcribe Audio sheet words it: "Language: English (United States), installed." While
    /// the system is asked it says so, and when this iPhone cannot transcribe it says why.
    var languageLine: String {
        let status: String
        switch state {
        case .checking: return TranscriptionWording.checking
        case .unavailable: return unavailableReason ?? ""
        case .unsupported: status = TranscriptionWording.modelUnsupported
        case .needsDownload: status = TranscriptionWording.modelNeedsDownload
        case .downloading: status = TranscriptionWording.modelDownloading
        case .installed: status = TranscriptionWording.modelInstalled
        }
        return TranscriptionWording.languageLine(name: TranscriptionLanguage.name(of: language), status: status)
    }

    /// Whether the Download button is offered: the model must be downloaded.
    var offersDownload: Bool {
        state == .needsDownload
    }

    /// The Download button's words: "Download the English model, about 140 MB".
    var downloadTitle: String {
        TranscriptionWording.downloadTitle(languageName: modelLanguageName)
    }

    /// The download's progress line while the model downloads: "Downloading the English model: 40 percent."
    var downloadLine: String? {
        guard case .downloading(let fraction) = state else { return nil }
        return TranscriptionWording.downloading(languageName: modelLanguageName, fraction: fraction)
    }

    /// The share of the download done, from 0 to 1, once the system reports one.
    var downloadFraction: Double? {
        guard case .downloading(let fraction) = state else { return nil }
        return fraction
    }
}
