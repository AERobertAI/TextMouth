import SwiftUI
import TextMouthBase
import TextMouthArchives
import TextMouthParsers

// MARK: - What the Panel Is Told

/// The state of the unlock panel a reader shows in place of a locked book
/// (FR41): which attempts failed, and why the last one did.
struct UnlockPromptState: Equatable {
    /// The reason the last attempt failed, in words, or nil before any.
    var failure: String?
    /// How many wrong passwords were typed: each one asks the field to take
    /// focus again, whatever the last attempt's text was.
    var wrongAttempts = 0
    /// Whether an attempt is under way (a large archive takes a moment),
    /// during which Unlock does nothing.
    var isWorking = false

    /// What the iPhone's password field is called when a panel comes up by
    /// itself, for books being added or for an archive: its `question`, or
    /// why the last password was refused, and the field. VoiceOver lands on
    /// the field as the keyboard comes up, which cuts off words announced
    /// with it, and a braille display shows the field.
    func fieldLabel(asking question: String) -> String {
        if let failure { return SentenceWording.joined([failure, ProtectionWording.passwordLabel]) }
        return SentenceWording.commaJoined([question, ProtectionWording.passwordLabel])
    }
}

/// What the person chose in the panel.
struct UnlockChoice {
    /// The password typed.
    var password: Secret
    /// Whether to keep it in this device's Keychain.
    var remember: Bool
    /// Whether to take the password off the book's file in the library.
    var removePassword: Bool
}

// MARK: - The Panel

/// The panel that asks for a protected book's password, on the Mac and the
/// iPhone alike. Its order is the one a person with VoiceOver meets: the
/// heading, the password field (first responder), Show password, Remember
/// this password, Remove the password, Unlock (Return), and Cancel
/// (Escape). A wrong password is a line of text, spoken too, and the field
/// keeps focus; nothing depends on colour.
struct UnlockBookPanel: View {
    /// The book's title, for the heading "Unlock “Title”" (a request to add
    /// protected books gives its own `heading` instead).
    var title = ""
    /// The heading and the line under it, when the panel is not for one
    /// opened book.
    var heading: String?
    var explanation: String?
    /// Whether the panel offers to remove the password from the book: not
    /// when books are being added.
    var offersRemoval = true
    /// Whether the panel offers to remember the password: not for a temporary book (FR131), which leaves nothing
    /// behind, in the Keychain either.
    var offersRemembering = true
    /// Import Locked: leave the books locked and carry on. Nil in a reader,
    /// and after the books are in, when the closing button says it.
    var importLocked: (() -> Void)?
    /// What the closing button (Escape) says and hints. After books were
    /// added it is Import Locked, the choice that changes nothing.
    var cancelTitle = ProtectionWording.cancel
    var cancelHint: String?
    /// How the attempts have gone.
    let state: UnlockPromptState
    /// Whether Remember starts on (the choice's default is on).
    var remembersByDefault = true
    /// Called with the person's choice when they press Unlock or Return.
    let onUnlock: (UnlockChoice) -> Void
    /// Called on Cancel.
    let onCancel: () -> Void

    /// What has been typed. Kept for the length of the panel only.
    @State private var typed = ""
    /// Whether the password shows as plain text.
    @State private var showsPassword = false
    /// Whether to remember the password.
    @State private var remembers = true
    /// Whether to remove the password from the book.
    @State private var removes = false
    /// Whether the field has focus.
    @FocusState private var fieldFocused: Bool
    /// How long after the panel appears the field takes focus, in seconds.
    static let focusDelay: TimeInterval = 0.15

    /// Share keyboard and privacy behavior with Protect and Change.
    var body: some View {
        panel.passwordPanel(showing: $showsPassword)
    }

    /// The same controls in both apps, in VoiceOver order.
    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading ?? ProtectionWording.heading(title: title)).sectionHeading(.title2)
            Text(explanation ?? ProtectionWording.explanation)

            passwordField

            if let failure = state.failure {
                // A line of text, so it is read in order and brailled, and it
                // is spoken too when it appears (the reader announces it).
                Text(failure)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("unlock.failure")
            }

            Group {
                PasswordToggles(
                    showsPassword: $showsPassword, remembers: $remembers, identifier: "unlock", offersRemembering: offersRemembering
                )
                if offersRemoval {
                    Toggle(ProtectionWording.removePassword, isOn: $removes)
                        .accessibilityHint(ProtectionWording.removePasswordHint)
                        .accessibilityIdentifier("unlock.remove")
                }
            }
            #if os(iOS)
            // Keeps the switches 40 points apart, the app's rule (FU95).
            .frame(minHeight: 28)
            #endif

            PasswordToggles.buttonLayout {
                Button(cancelTitle, role: .cancel, action: onCancel)
                    .accessibilityHint(cancelHint ?? "")
                    #if os(iOS)
                    .keyboardShortcut(.phoneCancelButton)
                    #else
                    .keyboardShortcut(.cancelAction)
                    #endif
                    .accessibilityIdentifier("unlock.cancel")
                if let importLocked {
                    Button(ProtectionWording.importLocked, action: importLocked)
                        #if os(iOS)
                        .disabled(state.isWorking)
                        #endif
                        .accessibilityHint(ProtectionWording.importLockedHint)
                        .accessibilityIdentifier("unlock.importLocked")
                }
                Button(ProtectionWording.unlock, action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.isWorking)
                    .accessibilityIdentifier("unlock.unlock")
            }
        }
        #if os(iOS)
        .fixedSize(horizontal: false, vertical: true)
        #endif
        .padding(20)
        .frame(maxWidth: 480, maxHeight: .infinity, alignment: .center)
        .frame(maxWidth: .infinity)
        .escapeInFieldsPressesCancel()
        .onAppear {
            remembers = remembersByDefault
            // After the panel is in its window, as the search and Add Feed
            // sheets do: focus asked for while the view is still being put in
            // place does not reach a Mac's text field, and the person would
            // have to find the field before typing.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.focusDelay) {
                fieldFocused = true
            }
        }
        // Let the listener inspect an attempt with Show password or
        // replace it simply by typing, even if Unlock had the keyboard.
        .onChange(of: state.wrongAttempts) { _, _ in
            fieldFocused = true
            PasswordSelection.selectAttempt { fieldFocused }
        }
        // The field is replaced when the password is shown or hidden: keep focus in it.
        .onChange(of: showsPassword) { _, _ in fieldFocused = true }
    }

    /// The password field: dots, or plain text when Show password is on. Both
    /// are the same label, hint, and identifier, and share one focus.
    @ViewBuilder
    private var passwordField: some View {
        Group {
            if showsPassword {
                TextField(ProtectionWording.passwordLabel, text: $typed)
            } else {
                SecureField(ProtectionWording.passwordLabel, text: $typed)
            }
        }
        .focused($fieldFocused)
        .onSubmit(submit)
        .accessibilityHint(ProtectionWording.passwordHint)
        .accessibilityIdentifier("unlock.password")
        #if os(iOS)
        .accessibilityLabel(heading.map { state.fieldLabel(asking: $0) } ?? ProtectionWording.passwordLabel)
        .privacySensitive()
        .textContentType(.password)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        #endif
    }

    /// Hands the choice over, unless nothing was typed or an attempt is under way.
    private func submit() {
        // Nothing is sent for an empty field, and nothing while an attempt is under way.
        guard !state.isWorking, !typed.isEmpty else { return }
        onUnlock(UnlockChoice(password: Secret(typed), remember: offersRemembering && remembers, removePassword: removes))
    }
}

// MARK: - Shared by Unlock, Protect and Change Password

/// SecureField has no selection binding. Let SwiftUI finish returning
/// the keyboard first, then select only while that field still has it.
@MainActor
enum PasswordSelection {
    /// Use the normal Select All command so a secure entry stays masked.
    static func selectAttempt(while focused: @escaping @MainActor () -> Bool) {
        DispatchQueue.main.async {
            guard focused() else { return }
            #if os(macOS)
            guard let editor = PlatformApplication.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor else { return }
            editor.selectAll(nil)
            #else
            UIApplication.shared.sendAction(#selector(UIResponderStandardEditActions.selectAll(_:)), to: nil, from: nil, for: nil)
            #endif
        }
    }
}

extension View {
    /// Let long translations and the keyboard fit together (B145). Conceal
    /// what was typed for the app switcher's picture. UIKit reports this
    /// even in the app's UIKit-managed scene, where scenePhase never changes.
    @ViewBuilder
    func passwordPanel(showing: Binding<Bool>) -> some View {
        #if os(iOS)
        PhoneFieldScrollView { self }
            .scrollDismissesKeyboard(.interactively)
            .onReceive(NotificationCenter.default.publisher(for: PlatformApplication.didResignActiveNotification)) { _ in
                showing.wrappedValue = false
            }
        #else
        self
        #endif
    }
}

/// Keep the same wording and control order in every password sheet.
struct PasswordToggles: View {
    @Binding var showsPassword: Bool
    @Binding var remembers: Bool
    let identifier: String
    /// Whether Remember is there at all: not where nothing would be remembered.
    var offersRemembering = true

    /// The switches follow the fields they affect.
    var body: some View {
        Toggle(ProtectionWording.showPassword, isOn: $showsPassword)
            .accessibilityHint(ProtectionWording.showPasswordHint)
            .accessibilityIdentifier("\(identifier).show")
        if offersRemembering {
            Toggle(ProtectionWording.remember, isOn: $remembers)
                .accessibilityHint(ProtectionWording.rememberHint)
                .accessibilityIdentifier("\(identifier).remember")
        }
    }

    /// A column on the phone gives long translations room at large sizes.
    static var buttonLayout: AnyLayout {
        #if os(iOS)
        AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        #else
        AnyLayout(HStackLayout())
        #endif
    }
}

// MARK: - The Question Before an Open Book's Password Comes Off

extension View {
    /// Asks whether to take the password off `reader`'s book (FU09), and
    /// takes it off when told to. Cancel is the safe answer: Return and
    /// Escape both press it.
    func removePasswordQuestion(of reader: ReaderViewModel, isAsked: Binding<Bool>) -> some View {
        let question = ProtectionWording.removeQuestion(bookTitle: reader.book.title)
        #if os(macOS)
        return alertWithSafeKeys(
            question, message: ProtectionWording.removeExplanation, isPresented: isAsked,
            cancel: ProtectionWording.cancel, answer: ProtectionWording.removeCommand
        ) { reader.removePassword() }
        #else
        return alert(question, isPresented: isAsked) {
            Button(ProtectionWording.cancel, role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button(ProtectionWording.removeCommand, role: .destructive) { reader.removePassword() }
        } message: {
            Text(ProtectionWording.removeExplanation)
        }
        #endif
    }
}
