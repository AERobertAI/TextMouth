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
/// (`TranscriptionSheetModel`) without the sheet: the same installer, the same download (`TranscriptionModelDownload`),
/// and the same words, but for the line VoiceOver hears once the model is downloaded, since the iPhone has no book to
/// transcribe.
///
/// Nothing downloads unless `download()` is called, which only the Download button does: choosing a language, opening
/// Settings, and importing a book (`ChapterNameTranscriber` only asks) never download a model.
@MainActor
final class PhoneSpeechModelDownload: ObservableObject {
    /// The app's one model download, which Settings' Transcription section shows. It is the app's, not the section's:
    /// Settings is a list that makes a row again as it scrolls back into view, and a screen that Back closes, so a
    /// download pressed there goes on, and the section shows it with its progress and Cancel Download whenever it is
    /// shown again.
    static let shared = PhoneSpeechModelDownload()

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
    /// The language whose model TextMouth is downloading, a BCP 47 identifier, from Download until the download ends.
    @Published private(set) var downloadingLanguage: String?
    /// How the last download of the language shown ended when it installed nothing, worded as it is read, so it follows
    /// a change of the interface's language.
    @Published private var noticeWording: (() -> String)?
    /// The language chosen, a BCP 47 identifier, as the setting holds it.
    private(set) var language = ""

    /// What the model reaches.
    private let services: PhoneSpeechModelServices
    /// Whether this iPhone can transcribe, as the system last said.
    private var support = TranscriptionAvailability.SystemSupport.available
    /// The locale the recognizer's model for `language` serves, once known: what the installer is asked for.
    private var modelLocale: Locale?
    /// The download, as the Mac's sheet runs it.
    private let modelDownload = TranscriptionModelDownload()
    /// Counts the questions put to the system and the downloads pressed, so an answer that comes after another language
    /// was chosen, or after Download was pressed, is ignored.
    private var generation = 0

    /// - Parameter services: What the model reaches: the app's own, unless a test passes its own.
    init(services: PhoneSpeechModelServices = .live) {
        self.services = services
    }

    // MARK: Looking

    /// Shows `language` and asks where its model stands; it downloads nothing.
    ///
    /// The language shown already, as its row comes back into view or Settings opens again, keeps its download under way
    /// and its notice, and has its model's status read again while its line stays. Another language stops the download
    /// of the one shown before, which still says how it ended (`downloadEnded`).
    func show(language: String) async {
        let isAnother = language != self.language
        if !isAnother, downloadingLanguage == language { return }
        generation += 1
        let current = generation
        modelDownload.cancel()
        self.language = language
        if isAnother {
            modelLocale = nil
            noticeWording = nil
            state = .checking
        }
        support = services.systemSupport()
        guard support == .available else {
            state = .unavailable
            return
        }
        let status = await services.modelStatus(Locale(identifier: language))
        // Another language was chosen, or Download pressed, while the system answered.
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
        guard offersDownload, let locale = modelLocale else { return }
        let downloading = language
        generation += 1
        downloadingLanguage = downloading
        noticeWording = nil
        state = .downloading(nil)
        modelDownload.start(
            locale: locale,
            with: services.installer,
            progress: { [weak self] share in self?.showProgress(share, of: downloading) },
            ended: { [weak self] ending in await self?.downloadEnded(ending, of: downloading) }
        )
    }

    /// Stops the download under way; nothing is installed.
    func cancelDownload() {
        modelDownload.cancel()
    }

    /// Shows that `share` of the download of `downloading` is done, while it runs and its language is shown; a share
    /// already shown changes nothing, so the section is not drawn again four times a second for nothing.
    private func showProgress(_ share: Double, of downloading: String) {
        guard downloading == language, downloadingLanguage == downloading, case .downloading = state,
              state != .downloading(share) else { return }
        state = .downloading(share)
    }

    /// Ends the download of `downloaded`. One that finished has the model's status read again, so the state follows what
    /// the system installed, and VoiceOver hears that the model is downloaded; one cancelled or failed says so, and shows
    /// it under the language. A download of a language no longer shown, stopped as another was chosen, is said but not
    /// shown, since the person did not press Cancel Download.
    private func downloadEnded(_ ending: TranscriptionModelDownloadEnding, of downloaded: String) async {
        downloadingLanguage = nil
        let name = TranscriptionWording.modelLanguageName(of: downloaded)
        let notice = ending.notice(languageName: name)
        guard downloaded == language else {
            if let notice { services.announce(notice()) }
            return
        }
        if let notice {
            state = .needsDownload
            noticeWording = notice
            services.announce(notice())
            return
        }
        let status = await services.modelStatus(Locale(identifier: downloaded))
        // Another language was chosen while the system answered: its own question shows it. The language shown again
        // meanwhile asked the system after the download too, so either answer is the same.
        guard downloaded == language else { return }
        apply(status)
        if state == .installed {
            services.announce(PhoneSettingsWording.speechModelDownloaded(languageName: name))
        }
    }

    // MARK: What the Section Shows

    /// What the last download of the language shown came to, when it did not install the model: that it was cancelled,
    /// or why it failed.
    var notice: String? {
        noticeWording?()
    }

    /// Why this iPhone cannot transcribe, while `state` is `.unavailable`.
    var unavailableReason: String? {
        switch support {
        case .available: return nil
        case .needsNewerSystem: return TranscriptionWording.failed(TranscriptionError.needsNewerSystem)
        case .unavailableOnThisMac: return PhoneSettingsWording.speechModelUnavailable
        }
    }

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

    /// Whether the Download button is offered: the model must be downloaded, and no download of TextMouth's is still
    /// ending, as one of the language shown before may be just after another was chosen.
    var offersDownload: Bool {
        state == .needsDownload && downloadingLanguage == nil
    }

    /// Whether Cancel Download is offered: TextMouth is downloading the model of the language shown. A download the
    /// system reports without one of TextMouth's (another app's, the system's own second try, or one TextMouth began before
    /// iOS ended it) shows its progress line alone, since a Cancel Download there would do nothing.
    var offersCancel: Bool {
        downloadingLanguage == language && downloadLine != nil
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
