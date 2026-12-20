import SwiftUI

/// The Pictures settings' controls, the same on the Mac and the iPhone: the
/// Pictures read choice (`PictureReading`), the Description instructions
/// field with how much of its room is used and its Reset to Default button
/// (`PictureInstructions`), and a note on when the instructions are used.
///
/// VoiceOver reads the choice by its label, its choice, and its hint; the
/// field by its label and hint; the count and the note as text where they
/// stand, so a braille display shows them and a listener with hints turned
/// off still hears what the field is for. Nothing is told by sight alone.
///
/// The field is typed into a draft, which is cut to the limit as it grows,
/// VoiceOver saying that the limit is reached each time it stops a key or
/// a paste, and saved when editing ends (the field loses focus, Return is pressed,
/// or the settings close). Saving at each key would trim a space the moment
/// it is typed, since the saved form has no space at its ends.
struct PictureSettingsRows: View {
    /// The settings, which keep both choices.
    @ObservedObject var settings: SettingsViewModel

    /// The instructions as they are being typed.
    @State private var draft = ""
    /// Whether the field has the keyboard's focus.
    @FocusState private var isEditing: Bool

    /// The words, named once.
    private typealias Wording = PictureWording

    var body: some View {
        #if os(iOS)
        PhoneChoiceRow(
            title: Wording.readingLabel,
            hint: Wording.readingHint,
            choices: PhoneSettingsModel.pictureReadingChoices,
            selected: settings.pictureReading
        ) { settings.pictureReading = $0 }
        #else
        Picker(Wording.readingLabel, selection: Binding(
            get: { settings.pictureReading },
            set: { settings.pictureReading = $0 }
        )) {
            ForEach(PictureReading.allCases, id: \.self) { choice in
                Text(Wording.title(of: choice)).tag(choice)
            }
        }
        .accessibilityLabel(Wording.readingLabel)
        .accessibilityHint(Wording.readingHint)
        #endif

        TextField(Wording.instructionsLabel, text: $draft, axis: .vertical)
            .lineLimit(2...5)
            .focused($isEditing)
            .accessibilityLabel(Wording.instructionsLabel)
            .accessibilityHint(Wording.instructionsHint)
            .onSubmit(save)
            // No more than the limit is ever in the field, so what is typed
            // is what is kept; what the limit stops is said, since a
            // listener heard the key and cannot see that it was not taken.
            .onChange(of: draft) { _, typed in
                let fitted = PictureInstructions.fitted(typed)
                if fitted.wasCut {
                    draft = fitted.text
                    VoiceOverAnnouncer.announce(Wording.instructionsFull)
                }
            }
            .onChange(of: isEditing) { _, editing in
                if !editing { save() }
            }
            // A change made elsewhere, such as in config.json, shows here
            // unless the field is being typed in.
            .onChange(of: settings.pictureDescriptionInstructions) { _, stored in
                if !isEditing { draft = stored }
            }
            .onAppear { draft = settings.pictureDescriptionInstructions }
            .onDisappear(perform: save)

        caption(Wording.instructionsCount(used: draft.count, limit: PictureInstructions.maximumLength))

        Button(Wording.resetInstructions, action: reset)
            .disabled(draft.isEmpty && settings.pictureDescriptionInstructions.isEmpty)
            .accessibilityLabel(Wording.resetInstructions)
            .accessibilityHint(Wording.resetInstructionsHint)

        caption(Wording.modelNote)
    }

    /// Saves what is typed as the instructions, in their kept form, and
    /// shows that form in the field once it is no longer being typed in.
    private func save() {
        settings.pictureDescriptionInstructions = draft
        if !isEditing { draft = settings.pictureDescriptionInstructions }
    }

    /// Empties the instructions, in the field and in the settings.
    private func reset() {
        draft = ""
        settings.pictureDescriptionInstructions = ""
    }

    /// A line of smaller text under a control, which VoiceOver and a braille
    /// display read where it stands.
    @ViewBuilder
    private func caption(_ words: String) -> some View {
        #if os(iOS)
        PhoneReadableCaption(words)
        #else
        Text(words)
            .font(.caption)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        #endif
    }
}

/// The Playback tab's Pictures section on the Mac: `PictureSettingsRows`
/// under their heading, for the settings window's form. The iPhone shows
/// the rows in a section of its own screen, but compiles this view with
/// the Mac's Playback settings, which it shares.
struct PictureSettingsSection: View {
    /// The settings, which keep the choices.
    @EnvironmentObject private var settingsViewModel: SettingsViewModel

    var body: some View {
        Section {
            PictureSettingsRows(settings: settingsViewModel)
        } header: {
            Text(PictureWording.settingsTitle)
        }
    }
}
