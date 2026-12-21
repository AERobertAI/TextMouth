import SwiftUI

// MARK: - New from Text… on the iPhone (FR85)

/// The New Book from Text screen on the iPhone (FR85), over the Mac's rules
/// and in the Mac's words (`TextImportPolicy`, `TextInputWording`).
///
/// VoiceOver's order is the Mac's, after the bar: the heading "New Book from
/// Text", Cancel, the Title field, which takes VoiceOver's focus as the
/// screen opens, the Author field, the folder the book goes in, Paste from
/// Clipboard, the text area, the reason a paste did nothing, when there is
/// one, and Add to Library, dimmed with the Mac's hint until there is text.
/// On a screen that is back because its book could not be made (B106), the
/// reason comes before the Title field. Nothing moves the focus after the
/// screen has opened.
///
/// Typed text goes only after confirming Discard (B106): no swipe closes the
/// screen over it, and both Cancel and VoiceOver's two-finger scrub ask first,
/// as the text editor's do (`PhoneFileEditorView`).
///
/// The Mac's Open in Editor and Reload from Editor are not here: they hand
/// the text to another app's editor through `NSWorkspace`, and iOS lets an
/// app open no file in another app's editor and read it back.
///
/// The text area is the system's own, so it takes typing, dictation, and
/// the system's Paste alike, and VoiceOver and braille read its text as its
/// value, as in any text area of iOS; the Mac's count of characters, which
/// would stand in place of the text there, is left out.
struct PhoneNewFromTextSheet: View {
    /// The screen's fields.
    @ObservedObject var model: PhoneNewFromTextModel
    /// Called on Add to Library; the owner closes the screen and makes the book.
    let onAdd: @MainActor () -> Void
    /// Called on Cancel; the owner closes the screen.
    let onCancel: @MainActor () -> Void

    /// Whether VoiceOver's focus is on the Title field, where it lands.
    @AccessibilityFocusState private var isTitleFocused: Bool
    /// Whether VoiceOver's focus is on the text area, where it returns after
    /// declining to discard typed text.
    @AccessibilityFocusState private var isTextFocused: Bool
    /// Whether the question about discarding typed text is showing.
    @State private var isAskingToDiscard = false

    /// The least height of the text area, in points: room for several lines
    /// at the default text size. The form scrolls, so a longer text is
    /// reached inside the area and the rows under it stay in reach.
    private static let textAreaMinHeight: CGFloat = 220

    /// The accessibility identifier of the screen's Add to Library button, which VoiceOver never says: the Library
    /// under the screen has a button of the same name, and the interface tests tell the two apart by it
    /// (`NewFromTextUITests` spells the same word).
    static let addButtonIdentifier = "newFromTextAdd" // l10n: no (an identifier the interface tests read, never shown or spoken)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // Why it is back, after a save that failed (B106), which
                    // `TextDraftRecovery.present(in:of:)` has VoiceOver say.
                    OperationFailureNotice(message: model.saveFailure)
                    captioned(TextInputWording.titleCaption) {
                        // On the field itself, not the caption's stack around it, which is no element of VoiceOver's.
                        field(named: MetadataEditorWording.titleField, text: $model.title)
                            .openingControl($isTitleFocused)
                    }
                    captioned(TextInputWording.authorCaption) {
                        field(named: MetadataEditorWording.authorField, text: $model.author)
                    }
                    TextDraftDestination(model: model)
                }
                Section {
                    PhoneActionButton(title: TextInputWording.pasteFromClipboard) {
                        model.paste(TextImportPolicy.clipboardContents())
                    }
                    .accessibilityLabel(TextInputWording.pasteFromClipboard)
                    .accessibilityHint(TextInputWording.pasteHint)
                    TextEditor(text: $model.text)
                        .font(.body)
                        .frame(minHeight: Self.textAreaMinHeight)
                        .accessibilityFocused($isTextFocused)
                        .accessibilityLabel(TextInputWording.textContentLabel)
                        .accessibilityHint(TextInputWording.textContentHint)
                    OperationFailureNotice(message: model.failureMessage)
                    PhoneActionButton(title: TextInputWording.addToLibrary, action: onAdd)
                        .disabled(!model.canAdd)
                        .accessibilityLabel(TextInputWording.addToLibrary)
                        // The hint says why the button is dimmed; once it is not, the label says all.
                        .accessibilityHint(model.addHint)
                        .accessibilityIdentifier(Self.addButtonIdentifier)
                }
            }
            // A drag of the form puts the keyboard away, so the rows under it can be reached by sight too.
            .scrollDismissesKeyboard(.interactively)
            .voiceOverLands(on: $isTitleFocused)
            .navigationTitle(TextInputWording.windowTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: LibraryWindowWording.cancel, hint: TextInputWording.cancelHint) {
                    if model.requestCancel(close: onCancel) { isAskingToDiscard = true }
                }
            }
            // A reason that no longer applies is never read beside new input.
            .clearingFailure($model.failureMessage, whenChanged: model.text)

            .alert(PhoneFileEditorWording.discardTitle, isPresented: $isAskingToDiscard) {
                Button(AudioEditorWording.discardButton, role: .destructive, action: onCancel)
                Button(PhoneAppWording.cancel, role: .cancel) {
                    DispatchQueue.main.async { isTextFocused = true }
                }
            }
        }
        .interactiveDismissDisabled(model.canAdd)
        // On the whole sheet, since the bar is no part of the form.
        .accessibilityAction(.escape) {
            if model.canAdd { isAskingToDiscard = true } else { onCancel() }
        }
    }

    /// A one-line field under the Mac's caption for it, which VoiceOver
    /// skips: the field has its own label.
    private func captioned(_ caption: String, @ViewBuilder field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PhoneReadableCaption(caption)
                .accessibilityHidden(true)
            field()
        }
    }

    /// One of the two one-line fields, which VoiceOver calls `name`.
    private func field(named name: String, text: Binding<String>) -> some View {
        TextField(name, text: text)
            .accessibilityLabel(name)
    }
}

/// The New Book from Text screen over every iPhone screen (FR85), shown
/// while the hub holds its fields. Its book is made once it has gone, when
/// Add to Library closed it (`PhoneNewFromTextHub.screenClosed(in:)`).
struct PhoneNewFromTextPresentation: ViewModifier {
    /// The library the new book goes in.
    let library: LibraryViewModel
    /// What is presented.
    @ObservedObject private var hub: PhoneNewFromTextHub

    /// The presentation of the app's hub, whose books go in `library`.
    init(library: LibraryViewModel) {
        self.library = library
        hub = PhoneNewFromTextHub.shared
    }

    func body(content: Content) -> some View {
        content.modifier(TextDraftPresentation(library: library, hub: hub, window: nil))
    }
}
