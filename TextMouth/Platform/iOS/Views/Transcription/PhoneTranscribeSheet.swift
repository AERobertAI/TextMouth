import SwiftUI

/// The Transcribe Audio sheet on the iPhone (DR27), over the Mac's model and in the Mac's words
/// (`TranscriptionSheetModel`, `TranscriptionWording`): the book's title in the bar, its audio's length, how long
/// transcribing should take, the language from Settings with its speech model's state, Download while the model is
/// missing, and Transcribe; then the transcription under way, with Cancel, and Close, which leaves it running.
///
/// VoiceOver's order: the title (a heading), the bar's buttons (Cancel, then Transcribe; or Close), then the lines, each
/// an element of its own that says what it is, then the buttons among them. The progress is one element whose value
/// VoiceOver reads when the person lands on it ("40 percent, file 3 of 12"), never announced as it changes.
///
/// VoiceOver's focus moves only after the person's own step: to the progress when Transcribe or Download is pressed and
/// its button goes, and back to the language line, or to why the transcription stopped, when the control it was on
/// goes. Nothing is said as the sheet opens but what VoiceOver reads of it. Nothing here has run on a phone.
struct PhoneTranscribeSheet: View {
    /// The sheet's state, and the transcription: the Mac's.
    @ObservedObject var model: TranscriptionSheetModel

    /// Whether Cancel Download was pressed, so focus goes to the language line once the download has stopped and the
    /// button has gone.
    @State private var cancelDownloadPressed = false
    /// Whether Cancel was pressed on a transcription, so focus goes to why it stopped, should it fail instead.
    @State private var cancelPressed = false
    /// Where VoiceOver's focus is in the sheet, as far as the parts below are concerned, and where it is sent.
    @AccessibilityFocusState private var focus: Target?

    /// The parts of the sheet that take VoiceOver's focus.
    private enum Target: Hashable {
        /// The language line, which focus goes to when the download's controls it was on go.
        case languageLine
        /// The download's progress, which focus moves to when Download is pressed and its button goes.
        case downloadProgress
        /// Cancel Download, which goes when the download ends.
        case cancelDownload
        /// The transcription's progress, which focus moves to when Transcribe is pressed and its button goes.
        case progress
        /// Cancel, of the transcription under way, which goes when it ends.
        case stop
        /// Why nothing can be transcribed, or why the transcription stopped.
        case reason
    }

    var body: some View {
        NavigationStack {
            Form {
                content
            }
            .phoneSheetEscape { model.close() }
            .navigationTitle(model.heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { bar }
        }
        .task { await model.load() }
        .onDisappear { model.sheetClosed() }
        .onChange(of: model.modelState) { old, new in downloadChanged(from: old, to: new) }
        .onChange(of: model.phase) { old, new in phaseChanged(from: old, to: new) }
    }

    // MARK: - The Bar

    /// The bar's buttons in each phase, after the title: Cancel and Transcribe while ready, Close while the book is
    /// transcribed, which leaves the transcription running, and the one button of a sheet that only says why.
    @ToolbarContentBuilder
    private var bar: some ToolbarContent {
        switch model.phase {
        case .checking:
            PhoneSheetButton(title: CommonWording.cancel, hint: TranscriptionWording.cancelHint) { model.close() }
        case .unavailable:
            PhoneSheetButton(title: CommonWording.ok) { model.close() }
        case .ready:
            PhoneSheetButton(title: CommonWording.cancel, hint: TranscriptionWording.cancelHint) { model.close() }
            PhoneSheetButton(title: model.transcribeTitle, hint: transcribeHint, isEnabled: model.canTranscribe) {
                cancelPressed = false
                model.transcribe()
                // The progress takes the place of the lines, and VoiceOver's focus follows the button just pressed there.
                PhoneListFocus.focus(Target.progress, state: $focus)
            }
        case .transcribing:
            PhoneSheetButton(title: CommonWording.close, hint: PhoneTranscriptionWording.closeWhileTranscribing) {
                model.close()
            }
        case .failed:
            PhoneSheetButton(title: CommonWording.close) { model.close() }
        }
    }

    /// What Transcribe does: the Mac's words for transcribing again, which name no device, and the iPhone's own for a
    /// first transcription, where the Mac's name the Mac.
    private var transcribeHint: String {
        model.hasTranscript ? model.transcribeHint : PhoneTranscriptionWording.transcribeHint
    }

    // MARK: - The Lines

    /// What the sheet holds in its phase.
    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .checking:
            ProgressView(TranscriptionWording.checking)
        case .unavailable(let reason), .failed(let reason):
            line(reason)
                .accessibilityFocused($focus, equals: .reason)
        case .ready:
            #if DEBUG
            // A control for the audit (FU61): the same sheet, with
            // just the system's field, caption and button. No download.
            if let title = PhoneLaunchRequest.sampleDownloadTitle(ProcessInfo.processInfo.environment) {
                TextField(RecordingWording.titleLabel, text: .constant(RecordingWording.defaultTitle(at: .now)))
                    .accessibilityLabel(RecordingWording.titleLabel)
                Text(PhoneTranscriptionWording.languageHint).font(.caption)
                Button(title) {}
            } else {
                readyLines
            }
            #else
            readyLines
            #endif
        case .transcribing:
            transcriptionLines
        }
    }

    /// One line of the sheet: static text at full contrast, with the height its words need, read where it stands.
    private func line(_ words: String) -> some View {
        Text(words)
            .phonePrimaryText()
            .phoneWholeWords()
    }

    /// The lines of a sheet ready to transcribe: the audio, the estimate, the language with its model's state and where
    /// it is chosen, the download's controls, then what only some sheets say (the book's transcript and what replacing
    /// it loses, a book only in iCloud, another transcription under way, and how the last download ended).
    @ViewBuilder
    private var readyLines: some View {
        Section {
            line(model.audioLine)
            line(model.estimateLine)
            line(model.languageLine)
                .accessibilityFocused($focus, equals: .languageLine)
            // Left where VoiceOver and braille can read it, as a caption of Settings is.
            PhoneReadableCaption(PhoneTranscriptionWording.languageHint)
            downloadControls
        }
        if !model.noticeLines.isEmpty {
            Section {
                ForEach(model.noticeLines, id: \.self) { notice in
                    line(notice)
                }
            }
        }
    }

    /// The Download button while the model is missing, or the download's progress and Cancel Download while it
    /// downloads. Nothing downloads until Download is pressed.
    @ViewBuilder
    private var downloadControls: some View {
        if model.offersDownload {
            PhoneActionButton(title: TranscriptionWording.downloadTitle(languageName: model.modelLanguageName)) {
                cancelDownloadPressed = false
                model.downloadModel()
                // The progress takes the place of the button just pressed, and VoiceOver's focus follows it there.
                PhoneListFocus.focus(Target.downloadProgress, state: $focus)
            }
            // The iPhone's words, as Settings' own Download says them: the Mac's name macOS and the Mac.
            .accessibilityHint(PhoneSettingsWording.speechModelDownloadHint)
        } else if let downloadLine = model.downloadLine {
            downloadProgress(downloadLine)
            PhoneActionButton(title: TranscriptionWording.cancelDownloadTitle) {
                cancelDownloadPressed = true
                model.cancelDownload()
            }
            .accessibilityHint(TranscriptionWording.cancelDownloadHint)
            .accessibilityFocused($focus, equals: .cancelDownload)
        }
    }

    /// The download's progress bar, labelled with `words`, which VoiceOver reads with the share done.
    @ViewBuilder
    private func downloadProgress(_ words: String) -> some View {
        Group {
            if case .downloading(let fraction?) = model.modelState {
                ProgressView(value: fraction) { Text(words) }
            } else {
                ProgressView { Text(words) }
            }
        }
        .progressViewStyle(.linear)
        .accessibilityLabel(words)
        .accessibilityFocused($focus, equals: .downloadProgress)
    }

    /// The transcription under way: the file it is on and how much of the audio is done, how long it has run, its
    /// progress as one element, and Cancel, which stops it and leaves the book as it was.
    @ViewBuilder
    private var transcriptionLines: some View {
        Section {
            ForEach(model.progressLines, id: \.self) { progressLine in
                line(progressLine)
            }
            if let started = model.transcriptionStartedAt {
                // Ticks once a second, so the time shown keeps up between the transcription's reports. VoiceOver reads it
                // when the person lands on it, and says nothing as it changes.
                TimelineView(.periodic(from: started, by: 1)) { context in
                    line(TranscriptionWording.elapsedLine(context.date.timeIntervalSince(started)))
                }
            }
            transcriptionProgress
            PhoneActionButton(title: CommonWording.cancel, role: .destructive) {
                cancelPressed = true
                model.cancelTranscription()
            }
            .accessibilityHint(TranscriptionWording.stopHint)
            .accessibilityFocused($focus, equals: .stop)
        }
    }

    /// The transcription's progress bar: one element, labelled Progress, whose value is "40 percent, file 3 of 12", or,
    /// before its first file begins, that it is starting.
    private var transcriptionProgress: some View {
        Group {
            if let progress = model.progress {
                ProgressView(value: progress.fractionDone) { Text(TranscriptionWording.progressLabel) }
            } else {
                ProgressView { Text(TranscriptionWording.progressLabel) }
            }
        }
        .progressViewStyle(.linear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TranscriptionWording.progressLabel)
        .accessibilityValue(model.progressValue)
        .accessibilityFocused($focus, equals: .progress)
    }

    // MARK: - Focus

    /// The download ended: its progress and Cancel Download have gone. Focus that was on one of them, or on Cancel
    /// Download as it was pressed, goes to the language line, which says what came of it; focus anywhere else stays
    /// where the person left it.
    private func downloadChanged(from old: TranscriptionSheetModel.ModelState, to new: TranscriptionSheetModel.ModelState) {
        guard case .downloading = old else { return }
        if case .downloading = new { return }
        if cancelDownloadPressed || focus == .downloadProgress || focus == .cancelDownload {
            PhoneListFocus.focus(Target.languageLine, state: $focus)
        }
        cancelDownloadPressed = false
    }

    /// The transcription this sheet showed stopped with a failure (one saved or cancelled closes the sheet): its
    /// progress and Cancel have gone. Focus that was on one of them, or on Cancel as it was pressed, goes to the reason.
    private func phaseChanged(from old: TranscriptionSheetModel.Phase, to new: TranscriptionSheetModel.Phase) {
        guard old == .transcribing, case .failed = new else { return }
        if cancelPressed || focus == .progress || focus == .stop {
            PhoneListFocus.focus(Target.reason, state: $focus)
        }
        cancelPressed = false
    }
}
