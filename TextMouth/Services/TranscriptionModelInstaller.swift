import Foundation
import Speech

/// What downloads a language's speech model for transcription (FR05): the
/// system's asset inventory on macOS 26 and iOS 26
/// (`SystemTranscriptionModelInstaller`), or a script in the tests, which
/// never download anything.
///
/// TextMouth downloads a model only when the user presses Download: in the
/// Mac's Transcribe Audio sheet, or in the iPhone's Settings, Transcription
/// (FU54). Nothing else here, in the engine, in an import, or in the Mac's
/// settings asks for one.
protocol TranscriptionModelInstalling: Sendable {
    /// Downloads and installs the speech model for `locale`, reserving the
    /// language for TextMouth as the system does when it installs one, and
    /// tells `progress` the share done, from 0 to 1, as it goes, on no
    /// particular thread. Cancelling the task that awaits it stops the
    /// download, and nothing is installed.
    /// - Throws: `TranscriptionError.needsNewerSystem` before macOS 26,
    ///   `CancellationError` once cancelled, and the system's own error
    ///   when the download fails.
    func install(locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws
}

/// The model downloads of this Mac or iPhone: the asset inventory's
/// installation request on macOS 26 and iOS 26 and later, and on earlier Macs
/// only the refusal that transcription needs macOS 26. The iPhone app needs
/// iOS 26, so the refusal is the Mac's alone.
struct SystemTranscriptionModelInstaller: TranscriptionModelInstalling {
    func install(locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard #available(macOS 26.0, *) else { throw TranscriptionError.needsNewerSystem }
        try await SpeechTranscriberCatalog.downloadModel(for: locale, progress: progress)
    }
}

@available(macOS 26.0, *)
extension SpeechTranscriberCatalog {
    /// Downloads and installs the model a transcriber for `locale` needs,
    /// through the asset inventory's installation request, reporting its
    /// share done to `progress`. A model already installed has no request,
    /// and is reported done at once. Cancelling the task cancels the
    /// request's progress, which stops the download.
    ///
    /// As the SDK's documentation of the asset inventory says, the request
    /// reserves the language for TextMouth when it is not reserved yet, and
    /// throws past the system's limit of reserved languages
    /// (`AssetInventory.maximumReservedLocales`, which depends on the
    /// device's storage); and a download that fails at first, for want of a
    /// network, is tried again later by the system itself.
    static func downloadModel(for locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [makeTranscriber(for: locale)])
        else {
            progress(1)
            return
        }
        // The request's progress has no size before the download starts,
        // so it is read every quarter second rather than observed: the
        // share done rises from 0 once the system knows the size.
        let reporter = Task {
            while !Task.isCancelled {
                progress(request.progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { reporter.cancel() }
        try await withTaskCancellationHandler {
            try await request.downloadAndInstall()
        } onCancel: {
            request.progress.cancel()
        }
        try Task.checkCancellation()
        progress(1)
    }
}

// MARK: - One Download at a Time

/// How one download of a language's speech model ended (FR05, FU54).
enum TranscriptionModelDownloadEnding: Equatable, Sendable {
    /// The installer finished: what it installed is read from the system again.
    case finished
    /// It was stopped, so nothing was installed: by Cancel Download, a
    /// sheet closed, or another language chosen.
    case cancelled
    /// It failed, for the reason given: the system's own sentence.
    case failed(String)

    /// The notice an ending that installed nothing leaves, worded each time
    /// it is read, so it follows a change of the interface's language: that
    /// the download of the `languageName` model was cancelled, or why it
    /// failed. Nil for a download that finished.
    func notice(languageName: String) -> (() -> String)? {
        switch self {
        case .finished:
            return nil
        case .cancelled:
            return { TranscriptionWording.downloadCancelled(languageName: languageName) }
        case .failed(let reason):
            return { TranscriptionWording.downloadFailed(languageName: languageName, reason: reason) }
        }
    }
}

/// One download of a language's speech model at a time, as the Mac's
/// Transcribe Audio sheet and the iPhone's Settings run it (FR05, FU54): it
/// asks the installer for the model, hands each share done to the main
/// actor, held between 0 and 1, and says once how the download ended.
/// Nothing downloads unless `start` is called, which only a Download button
/// does.
@MainActor
final class TranscriptionModelDownload {
    /// The download under way, if any.
    private var task: Task<Void, Never>?
    /// Counts the downloads started, so a share reported late, by a download
    /// that has ended, never reaches the next one's `progress`.
    private var started = 0

    /// Whether a download is under way.
    var isRunning: Bool { task != nil }

    /// Starts downloading the model for `locale` with `installer`, unless a
    /// download is under way already. While it runs, `progress` hears each
    /// share done on the main actor (a share that is no number is dropped);
    /// once it has ended, `ended` hears how, with `isRunning` false by then.
    /// A download whose task was cancelled ended because of the cancel,
    /// whatever error the system gave for it.
    func start(
        locale: Locale,
        with installer: any TranscriptionModelInstalling,
        progress: @escaping @MainActor @Sendable (Double) -> Void,
        ended: @escaping @MainActor (TranscriptionModelDownloadEnding) async -> Void
    ) {
        guard task == nil else { return }
        started += 1
        let current = started
        // Each share done is shown on the main actor, as it is reported, only
        // while this download is the one under way.
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            guard fraction.isFinite else { return }
            let share = min(1, max(0, fraction))
            Task { @MainActor [weak self] in
                guard let self, self.started == current, self.task != nil else { return }
                progress(share)
            }
        }
        task = Task { [weak self] in
            let ending: TranscriptionModelDownloadEnding
            do {
                try await installer.install(locale: locale, progress: report)
                ending = .finished
            } catch {
                // The system may end a cancelled request with an error of its
                // own rather than CancellationError: it was still the cancel.
                ending = error is CancellationError || Task.isCancelled ? .cancelled : .failed(error.localizedDescription)
            }
            guard let self else { return }
            self.task = nil
            await ended(ending)
        }
    }

    /// Stops the download under way: the installer sees the cancel, nothing
    /// is installed, and `ended` hears `.cancelled`.
    func cancel() {
        task?.cancel()
    }
}
