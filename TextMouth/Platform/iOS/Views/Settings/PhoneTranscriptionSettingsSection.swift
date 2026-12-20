import SwiftUI

/// The rows of Settings' Transcription section (FU54): the language the speech model is for, marked installed or needing a
/// download as on the Mac, the model's state for it, and the Download button with its progress and Cancel Download. The
/// words and the steps are the Mac's own (`TranscriptionLanguageChoices`, `TranscriptionWording`, and the download of the
/// Transcribe Audio sheet), in `PhoneSpeechModelDownload`; this view draws them and keeps what is the phone's alone: the
/// list of languages as a sheet, and VoiceOver's focus.
///
/// Each part is one element that says what it is, never colour or position: the language row says its label, value and
/// hint; the state is one line of static text that VoiceOver and braille read where it stands; the progress is one
/// element whose label is the Mac's progress line; and each button says what it does. Nothing downloads but the Download
/// button. VoiceOver's focus moves only after the person's own step: to the progress when Download is pressed, back to the
/// state line when the controls it was on go, and back to the language row when its list closes. Nothing here has run on
/// a phone.
struct PhoneTranscriptionSettingsSection: View {
    /// The settings, whose transcription language is the one shown.
    @ObservedObject private var settings: SettingsViewModel
    /// The languages the list offers, each marked installed or needing a download.
    @StateObject private var languages: TranscriptionLanguageChoices
    /// The model of the language chosen, and its download: the app's one (`PhoneSpeechModelDownload.shared`), which a
    /// download outlives the section in.
    @ObservedObject private var model: PhoneSpeechModelDownload
    /// Whether the list of languages is open.
    @State private var isChoosing = false
    /// Whether Cancel Download was pressed, so focus goes to the state line once the download has stopped and the button
    /// has gone.
    @State private var cancelPressed = false
    /// Where VoiceOver's focus is in the section, as far as the parts below are concerned, and where it is sent.
    @AccessibilityFocusState private var focus: Target?

    /// The parts of the section that take VoiceOver's focus.
    private enum Target: Hashable {
        /// The Transcription language row, which focus returns to when its list closes.
        case languageRow
        /// The state line, which focus goes to when the download's controls it was on go.
        case state
        /// The progress, which focus moves to when Download is pressed and its button goes.
        case progress
        /// Cancel Download, which goes when the download ends.
        case cancelDownload
    }

    /// The section for `settings`: the app's own languages and model download, unless a caller passes others.
    init(
        settings: SettingsViewModel,
        languages: @autoclosure @escaping () -> TranscriptionLanguageChoices = TranscriptionLanguageChoices(),
        model: PhoneSpeechModelDownload = .shared
    ) {
        _settings = ObservedObject(wrappedValue: settings)
        _languages = StateObject(wrappedValue: languages())
        _model = ObservedObject(wrappedValue: model)
    }

    var body: some View {
        languageRow
        stateLine
        downloadControls
        if let notice = model.notice {
            // How the last download ended, when it did not install the model, as words as well as a spoken line.
            PhoneReadableCaption(notice)
        }
        // What the model is for and that nothing downloads by itself, left where VoiceOver and braille can read it.
        PhoneReadableCaption(PhoneSettingsWording.speechModelFooter)
    }

    // MARK: - The Rows

    /// The language the model is for, saying its name and whether its model is installed, and opening the list.
    private var languageRow: some View {
        let value = currentLanguageLabel
        return Button {
            isChoosing = true
        } label: {
            PhoneValueRow(name: TranscriptionWording.languageLabel, value: value)
        }
        .accessibilityLabel(TranscriptionWording.languageLabel)
        .accessibilityValue(value)
        .accessibilityHint(PhoneSettingsWording.transcriptionLanguageHint)
        .accessibilityFocused($focus, equals: .languageRow)
        // A sheet does not return focus by itself, and a request made as it goes is lost (`PhoneListFocus`).
        .sheet(isPresented: $isChoosing, onDismiss: { PhoneListFocus.focus(Target.languageRow, state: $focus) }) {
            PhoneChoiceSheet(
                title: TranscriptionWording.languageLabel,
                choices: languages.choices(including: settings.transcriptionLanguage).map {
                    PhoneChoice(id: $0.identifier, label: $0.label)
                },
                selected: settings.transcriptionLanguage
            ) { identifier in
                settings.transcriptionLanguage = identifier
            }
        }
    }

    /// The language's name and where its model stands, as the Transcribe Audio sheet's language line words them, as one
    /// element.
    private var stateLine: some View {
        Text(model.languageLine)
            .phonePrimaryText()
            .accessibilityElement(children: .combine)
            .accessibilityFocused($focus, equals: .state)
            // The languages are asked for when the section appears, and the model of the language chosen when it
            // appears (a row scrolled back into view, or Settings opened again) and whenever the language changes.
            // Asking downloads nothing, and the language shown already keeps its download (`PhoneSpeechModelDownload`).
            .task { await languages.load() }
            .task(id: settings.transcriptionLanguage) { await model.show(language: settings.transcriptionLanguage) }
            .onChange(of: model.state) { old, new in
                guard case .downloading = old else { return }
                if case .downloading = new { return }
                // A download that ended may have made its language installed in the list too.
                Task { await languages.load() }
                // The progress and Cancel Download have gone. Focus that was on one of them, or on Cancel Download as it
                // was pressed, goes to the state line; focus anywhere else stays where the person left it.
                if cancelPressed || focus == .progress || focus == .cancelDownload {
                    PhoneListFocus.focus(Target.state, state: $focus, after: .replacement)
                }
                cancelPressed = false
            }
    }

    /// The Download button while the model is missing, or the download's progress while it downloads, with Cancel
    /// Download when the download is TextMouth's own.
    @ViewBuilder
    private var downloadControls: some View {
        if model.offersDownload {
            PhoneActionButton(title: model.downloadTitle) {
                cancelPressed = false
                model.download()
                // The progress takes the place of the button just pressed, and VoiceOver's focus follows it there.
                PhoneListFocus.focus(Target.progress, state: $focus, after: .replacement)
            }
            .accessibilityHint(PhoneSettingsWording.speechModelDownloadHint)
        } else if let line = model.downloadLine {
            downloadProgress(line)
            if model.offersCancel {
                PhoneActionButton(title: TranscriptionWording.cancelDownloadTitle) {
                    cancelPressed = true
                    model.cancelDownload()
                }
                .accessibilityHint(TranscriptionWording.cancelDownloadHint)
                .accessibilityFocused($focus, equals: .cancelDownload)
            }
        }
    }

    /// The download's progress bar, labelled with `line`, which VoiceOver reads with the share done, as on the Mac's sheet.
    @ViewBuilder
    private func downloadProgress(_ line: String) -> some View {
        Group {
            if let fraction = model.downloadFraction {
                ProgressView(value: fraction) {
                    Text(line)
                }
            } else {
                ProgressView {
                    Text(line)
                }
            }
        }
        .progressViewStyle(.linear)
        .accessibilityLabel(line)
        .accessibilityFocused($focus, equals: .progress)
    }

    // MARK: - What the Rows Say

    /// The chosen language with its model's status, as the list words it: "English (United States), installed". Before the
    /// languages are known, the language's name alone.
    private var currentLanguageLabel: String {
        let current = settings.transcriptionLanguage
        return languages.choices(including: current).first { $0.identifier == current }?.label
            ?? TranscriptionLanguage.name(of: current)
    }
}
