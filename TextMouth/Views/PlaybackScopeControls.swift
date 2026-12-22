import SwiftUI
import TextMouthBase

/// The controls of the voice, speed, and pitch that a feed, a folder, or the
/// Reading List has of its own (FR23), in Feed Info, Folder Settings, and the
/// Reading List's settings. One view for all three on both apps, so they say
/// the same things in the same order; only the look of a row is each app's.
///
/// Each kind of playback has a switch, and its settings follow the switch
/// while it is on. Then, while some books keep settings of their own, a line
/// counts them, and a button takes those settings from them, after one
/// question. Every change is saved as it is made.
struct PlaybackScopeControls: View {
    /// What the controls show and change, kept while the sheet is drawn anew.
    @StateObject private var model: PlaybackScopeModel
    /// The library, observed so that a change made elsewhere shows.
    @ObservedObject private var library: LibraryViewModel
    /// The kinds of playback the place's items have.
    private let offered: [PlaybackKind]
    /// The books asked about, while the question shows.
    @State private var asked: PlaybackScopeModel.Exceptions?

    /// The controls of `place` in `library`, whose items play as `offered`;
    /// `defaults` holds the global settings, and `catalog` the voices.
    init(
        place: PlaybackPlace, library: LibraryViewModel, defaults: UserDefaults,
        offering offered: [PlaybackKind] = PlaybackKind.allCases, catalog: VoiceCatalog = .shared
    ) {
        _model = StateObject(wrappedValue: PlaybackScopeModel(
            place: place, library: library, defaults: defaults, catalog: catalog
        ))
        _library = ObservedObject(wrappedValue: library)
        self.offered = offered
    }

    var body: some View {
        #if os(iOS)
        ForEach(model.kinds(offering: offered), id: \.self) { kind in
            Section { controls(of: kind) }
        }
        if let exceptions = model.exceptions {
            Section { removal(of: exceptions) }
        }
        #else
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.kinds(offering: offered), id: \.self) { kind in
                controls(of: kind)
            }
            if let exceptions = model.exceptions {
                removal(of: exceptions)
            }
        }
        #endif
    }

    // MARK: - One Kind of Playback

    /// The switch of `kind`, and while it is on the kind's settings.
    @ViewBuilder
    private func controls(of kind: PlaybackKind) -> some View {
        ownSwitch(kind)
        if model.isOn(kind) {
            // Until the voices are known, the one chosen can't be named.
            if kind == .speech, model.knowsVoices {
                voiceChoices
            }
            ForEach(PlaybackScopeSlider.of(kind), id: \.self) { slider in
                self.slider(slider)
            }
        }
    }

    /// The switch that gives the place settings of its own for `kind`.
    private func ownSwitch(_ kind: PlaybackKind) -> some View {
        let label = PlaybackScopeWording.ownSwitch(model.place, kind)
        let hint = PlaybackScopeWording.ownHint(model.place)
        let isOn = Binding(get: { model.isOn(kind) }, set: { model.setOn(kind, $0) })
        #if os(iOS)
        return PhoneSwitchRow(item: PhoneSettingsSwitch(title: label, hint: hint), isOn: isOn)
        #else
        return Toggle(label, isOn: isOn)
            .checkboxToggleStyle()
            .help(hint)
            .accessibilityLabel(label)
            .accessibilityHint(hint)
        #endif
    }

    /// The language the voices are listed for, then the voice.
    @ViewBuilder
    private var voiceChoices: some View {
        ChoicePicker(ReaderViewWording.languageFilterLabel, selection: $model.language, choices: model.languageChoices)
            .popUpButton(ReaderViewWording.languageFilterLabel)
        ChoicePicker(ReaderViewWording.voiceTitle, selection: $model.voiceID, choices: model.voiceChoices)
            .popUpButton(ReaderViewWording.voiceTitle)
    }

    /// One speed or pitch. VoiceOver hears its value once, from the slider;
    /// the line above it is for the eye.
    private func slider(_ slider: PlaybackScopeSlider) -> some View {
        let words = model.words(of: slider)
        let value = Binding(get: { model.value(of: slider) }, set: { model.set(slider, to: $0) })
        #if os(iOS)
        return PhoneSliderRow(
            adjustment: PhoneSettingsAdjustment(
                label: slider.label, hint: slider.hint, range: slider.rule.range, step: slider.step, words: { _ in words }
            ),
            value: value
        )
        #else
        return VStack(alignment: .leading, spacing: 4) {
            Text(SentenceWording.labelled(slider.label, words))
                .accessibilityHidden(true)
            HintedSlider(
                value: value, range: slider.rule.range, step: slider.step,
                label: slider.label, spokenValue: words, hint: slider.hint
            )
        }
        #endif
    }

    // MARK: - Books With Settings of Their Own

    /// How many books don't follow the place, and the button that lets them.
    /// Once they do, both stay, with nothing left to count, so VoiceOver is
    /// not thrown off the button it just pressed.
    @ViewBuilder
    private func removal(of exceptions: PlaybackScopeModel.Exceptions) -> some View {
        Text(PlaybackScopeWording.keepTheirOwn(exceptions.count))
            .rowText()
        Button {
            asked = exceptions
        } label: {
            Text(PlaybackScopeWording.removeTitle)
                .rowText()
        }
        .disabled(exceptions.bookIDs.isEmpty)
        // It can't be undone, so it is asked about once, and only the books
        // the question counted lose anything.
        .alert(
            PlaybackScopeWording.removeQuestion,
            isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }),
            presenting: asked
        ) { exceptions in
            Button(PlaybackScopeWording.removeConfirmation, role: .destructive) {
                model.removeOwnSettings(of: exceptions)
            }
            Button(FeedWording.cancelTitle, role: .cancel) {}
        } message: { exceptions in
            Text(PlaybackScopeWording.removeMessage(exceptions.count))
        }
    }
}

private extension View {
    /// Plain words in a row of the iPhone's, in its text color and as tall as
    /// they need at any text size.
    @ViewBuilder
    func rowText() -> some View {
        #if os(iOS)
        phonePrimaryText().phoneWholeWords()
        #else
        self
        #endif
    }

    /// On the Mac a pop-up button no wider than its choice, named `label`,
    /// since such a button takes no name from its picker. The iPhone's row
    /// names itself.
    @ViewBuilder
    func popUpButton(_ label: String) -> some View {
        #if os(iOS)
        self
        #else
        pickerStyle(.menu)
            .fixedSize()
            .accessibilityLabel(label)
        #endif
    }
}
