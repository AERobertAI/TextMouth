import SwiftUI

/// The rows of Settings' Transcription section (FU54): the language the speech model is for, marked installed or needing a
/// download as on the Mac, the model's state for it, and the Download button with its progress and Cancel Download. The
/// words and the steps are the Mac's own (`TranscriptionLanguageChoices`, `TranscriptionWording`, and the installer of the
/// Transcribe Audio sheet), in `PhoneSpeechModelDownload`; this view draws them and keeps what is the phone's alone: the
/// list of languages as a sheet, and VoiceOver's focus.
///
/// Each part is one element that says what it is, never colour or position: the language row says its label, value and
/// hint; the state is one line of static text that VoiceOver and braille read where it stands; the progress is one
/// element whose label is the Mac's progress line; and each button says what it does. Nothing downloads but the Download
/// button. Nothing here has run on a phone.
struct PhoneTranscriptionSettingsSection: View {
    /// The settings, whose transcription language is the one shown.
    @ObservedObject private var settings: SettingsViewModel
    /// The languages the list offers, each marked installed or needing a download.
    @StateObject private var languages: TranscriptionLanguageChoices
    /// The model of the language chosen, and its download.
    @StateObject private var model: PhoneSpeechModelDownload
    /// Whether the list of languages is open.
    @State private var isChoosing = false
    /// Where VoiceOver's focus is wanted in the section, set only when the controls change under it.
    @AccessibilityFocusState private var focus: Target?

    /// The parts of the section that take VoiceOver's focus.
    private enum Target: Hashable {
        /// The Transcription language row, which focus returns to when its list closes.
        case languageRow
        /// The state line, which focus returns to when a download ends and its buttons go.
        case state
        /// The progress, which focus moves to when Download is pressed and its button goes.
        case progress
    }

    /// The section for `settings`: the app's own languages and model, unless a caller passes others.
    init(
        settings: SettingsViewModel,
        languages: @autoclosure @escaping () -> TranscriptionLanguageChoices = TranscriptionLanguageChoices(),
        model: @autoclosure @escaping () -> PhoneSpeechModelDownload = PhoneSpeechModelDownload()
    ) {
        _settings = ObservedObject(wrappedValue: settings)
        _languages = StateObject(wrappedValue: languages())
        _model = StateObject(wrappedValue: model())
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
        .sheet(isPresented: $isChoosing, onDismiss: { focus = .languageRow }) {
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
            // appears and whenever the language changes. Asking downloads nothing.
            .task { await languages.load() }
            .task(id: settings.transcriptionLanguage) { await model.show(language: settings.transcriptionLanguage) }
            // A download that finished makes its language installed in the list too; and focus follows the controls.
            .onChange(of: model.state) { old, new in
                if case .downloading = old, case .downloading = new { return }
                if case .downloading = old { Task { await languages.load() } }
                moveFocus(from: old, to: new)
            }
    }

    /// The Download button while the model is missing, or the download's progress and Cancel Download while it downloads.
    @ViewBuilder
    private var downloadControls: some View {
        if model.offersDownload {
            PhoneActionButton(title: model.downloadTitle) { model.download() }
                .accessibilityHint(PhoneSettingsWording.speechModelDownloadHint)
        } else if let line = model.downloadLine {
            downloadProgress(line)
            PhoneActionButton(title: TranscriptionWording.cancelDownloadTitle) { model.cancelDownload() }
                .accessibilityHint(TranscriptionWording.cancelDownloadHint)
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

    /// Moves VoiceOver's focus when the download's controls change under it: to the progress when Download is pressed, and
    /// back to the state line when the download ends, so the button just pressed going never leaves focus on nothing.
    private func moveFocus(from old: PhoneSpeechModelDownload.State, to new: PhoneSpeechModelDownload.State) {
        switch (old, new) {
        case (.needsDownload, .downloading):
            focus = .progress
        case (.downloading, .downloading):
            break
        case (.downloading, _):
            focus = .state
        default:
            break
        }
    }
}
