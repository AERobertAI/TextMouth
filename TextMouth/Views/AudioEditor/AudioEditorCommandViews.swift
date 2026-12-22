import SwiftUI

/// One of the editor's commands as a button (FR04): titled as Settings
/// lists the command, or by what it would do now ("Undo Cut 2.5 Seconds"),
/// with a hint saying what it does and the shortcuts in force, dimmed when
/// it can't act. The same command runs whether it is pressed here, chosen
/// by its shortcut, or chosen from VoiceOver.
struct AudioEditorCommandButton: View {
    /// The button's title.
    let title: String
    /// What it does and its shortcuts, as its hint and tooltip.
    let hint: String
    /// Whether it can act now.
    let isEnabled: Bool
    /// Runs it.
    let perform: () -> Void

    var body: some View {
        Button(title, action: perform)
            .disabled(!isEnabled)
            .accessibilityHint(hint)
            .help(hint)
    }
}

/// The commands of one of the window's groups of buttons, under its
/// heading (FR04).
struct AudioEditorCommandList: Identifiable, Sendable {
    /// The group's heading.
    let heading: String
    /// Its commands, in the order their buttons show.
    let actions: [ShortcutAction]

    /// Groups are told apart by their first commands, which stay when the
    /// headings change with the interface's language.
    var id: ShortcutAction? { actions.first }
}

/// A group of the editor's command buttons under a heading (FR04), laid out
/// in as many columns as the window's width allows. VoiceOver meets the
/// heading, then the buttons in order, so its heading navigation moves
/// from group to group.
struct AudioEditorCommandGroup: View {
    /// The group's heading.
    let heading: String
    /// The commands, in order.
    let actions: [ShortcutAction]
    /// The window's model.
    let model: AudioEditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(actions) { action in
                    AudioEditorCommandButton(
                        title: model.title(for: action),
                        hint: model.hint(for: action),
                        isEnabled: model.canPerform(action),
                        perform: { model.perform(action) }
                    )
                }
            }
        }
    }
}

// MARK: - A Sheet's Size, on a Mac and on a Phone

extension View {
    /// The frame of one of the editor's sheets (FR04; FR53 on the iPhone). On
    /// the Mac, the sheet's least width and height, as each sheet had. On
    /// iOS a sheet is as wide as the phone, so the content fills that width,
    /// its lines wrapping, and scrolls when it is taller than the sheet,
    /// unless `scrollsOnPhone` is false for a sheet whose own list scrolls.
    /// A sheet with a text field scrolls in `PhoneFieldScrollView` instead.
    @ViewBuilder
    func audioEditorSheetFrame(minWidth: CGFloat, minHeight: CGFloat? = nil, scrollsOnPhone: Bool = true) -> some View {
        #if os(macOS)
        frame(minWidth: minWidth, minHeight: minHeight)
        #else
        if scrollsOnPhone {
            ScrollView {
                frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        #endif
    }

    /// The style of a button that shares a list's row with other buttons. On
    /// iOS a touch on a row presses every plain button in it at once, and a
    /// borderless button is pressed alone; the Mac's rows need nothing.
    @ViewBuilder
    func listRowButtonStyle() -> some View {
        #if os(macOS)
        self
        #else
        buttonStyle(.borderless)
        #endif
    }
}

/// How a row of the editor's lists lays out its words and its buttons: side
/// by side on the Mac, whose sheet is wide; on iOS the buttons go under the
/// words, since a phone's width can't hold both in one line.
struct AudioEditorRowLayout<Words: View, Buttons: View>: View {
    /// The row's words.
    @ViewBuilder let words: () -> Words
    /// The row's buttons, in order.
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        #if os(macOS)
        HStack {
            words()
            Spacer()
            buttons()
        }
        #else
        VStack(alignment: .leading, spacing: 6) {
            words()
            HStack(spacing: 16) {
                buttons()
            }
        }
        #endif
    }
}

/// The sheet of a question the editor asks with one text field (FR04), such
/// as Go to Time's: a heading, the field, where VoiceOver starts, what to
/// type, and the buttons. An answer that won't do keeps the sheet open,
/// with the reason under the field, which VoiceOver hears too, so it can
/// be corrected where it was typed. Return takes the answer; Escape
/// cancels.
struct AudioEditorPromptSheet: View {
    /// The question.
    let prompt: AudioEditorPrompt
    /// Takes an answer; returns what's wrong with it, or nil once taken.
    let submit: (String) -> String?
    /// Closes the sheet with nothing done.
    let cancel: () -> Void

    /// The answer as typed.
    @State private var text: String
    /// What's wrong with the last answer, shown under the field.
    @State private var problem = ""
    /// Puts the keyboard in the field as the sheet opens.
    @FocusState private var fieldFocused: Bool

    /// The sheet for `prompt`, its field starting as `initialText`.
    init(prompt: AudioEditorPrompt, initialText: String, submit: @escaping (String) -> String?, cancel: @escaping () -> Void) {
        self.prompt = prompt
        self.submit = submit
        self.cancel = cancel
        _text = State(initialValue: initialText)
    }

    var body: some View {
        #if os(iOS)
        // Not a ScrollView, in which the keyboard can freeze the app (B145).
        PhoneFieldScrollView { question }
        #else
        question.audioEditorSheetFrame(minWidth: 380)
        #endif
    }

    /// The same controls in both apps, in VoiceOver order.
    private var question: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prompt.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            // A plain field, which VoiceOver reads as the edit text it is.
            TextField(prompt.fieldLabel, text: $text)
                .focused($fieldFocused)
                .onSubmit(take)
                .accessibilityLabel(prompt.fieldLabel)
                .accessibilityHint(prompt.explanation)
                .modifier(InitialVoiceOverFocusModifier(isTarget: true, takesKeyboard: { fieldFocused = true }))
            // What to type, for the eye; VoiceOver hears it once, as the
            // field's hint (TODO A10).
            Text(prompt.explanation)
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            if !problem.isEmpty {
                Text(problem)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(AudioEditorWording.problemLabel(problem))
            }
            HStack {
                Spacer()
                Button(AudioEditorWording.cancelButton, action: cancel)
                    #if os(iOS)
                    .keyboardShortcut(.phoneCancelButton)
                    #else
                    .keyboardShortcut(.cancelAction)
                    #endif
                Button(prompt.actionTitle, action: take)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
    }

    /// Hands the answer on; keeps the sheet open with the reason when it
    /// won't do.
    private func take() {
        problem = submit(text) ?? ""
    }
}
