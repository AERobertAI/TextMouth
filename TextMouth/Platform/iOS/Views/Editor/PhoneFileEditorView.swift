import SwiftUI
import UIKit

/// The iPhone's editor screen (FR84), shared by Edit Text…, Edit Manifest…,
/// Edit Interface Text…, and the Clean Up sheet's Edit Rules… (FR96): the
/// title, which names what is edited, then Cancel and Save, then what the
/// screen has to say (the first-use explanation, or why the last save was
/// refused), then the text.
///
/// **For VoiceOver and braille.** Each control is one element whose label
/// says what it does. The text is one text view, edited as any text field
/// is. Nothing here moves VoiceOver's focus: the screen opens where the
/// system puts it, a refused save's words are said once and then stand above
/// the text as static text, to be read again where they are, and the text
/// view keeps its text and its insertion point through a refusal, since
/// nothing assigns its text after it is made.
///
/// Cancel asks before it throws changes away; the escape gesture (a
/// two-finger scrub) is Cancel. An oversized draft has no text field or
/// Save button. Done and the scrub both leave it available for recovery.
struct PhoneFileEditorView: View {
    /// The screen's model.
    @ObservedObject var model: PhoneFileEditorModel
    /// The way to the text view's text, read as Save or Cancel is pressed.
    @State private var textBox = PhoneEditableTextBox()
    /// The most height the notice takes from the text, at the text size in
    /// force: about eight lines of a caption.
    @ScaledMetric(relativeTo: .caption) private var noticeHeight: CGFloat = 160

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let notice = model.notice {
                    noticeArea(notice)
                }
                if model.isRecoveringDraft {
                    PhoneDraftRecovery(model: model)
                } else {
                    PhoneEditableTextArea(model: model, label: PhoneFileEditorWording.textLabel, box: textBox)
                        .accessibilityIdentifier(PhoneFileEditorView.textIdentifier)
                }
            }
            .onAppear { textBox.connect(to: model) }
            .navigationTitle(model.document.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: model.isRecoveringDraft ? CommonWording.done : CommonWording.cancel,
                                 isEnabled: !model.isSaving) { cancel() }
                if !model.isRecoveringDraft {
                    PhoneSheetButton(title: CommonWording.save, isEnabled: !model.isSaving) { save() }
                }
            }
            .alert(PhoneFileEditorWording.discardTitle, isPresented: .droppingRepeats(model, \.isAskingToDiscard)) {
                Button(AudioEditorWording.discardButton, role: .destructive) {
                    Task { await model.discard() }
                }
                Button(CommonWording.cancel, role: .cancel) {}
            }
        }
        .phoneSheetEscape(perform: cancel)
        // Every exit must run the document's close callback. Escape and
        // the two-finger scrub still use Cancel, including its question.
        .interactiveDismissDisabled(true)
    }

    /// The identifier the interface tests find the text view by.
    static let textIdentifier = "fileEditor.text"
    /// The identifier the interface tests find the notice by.
    static let noticeIdentifier = "fileEditor.notice"

    /// What the screen has to say, above the text: static text that
    /// VoiceOver and a braille display read where it stands, whole. To the
    /// eye it takes the height its words need, up to `noticeHeight`, and
    /// scrolls by itself past that, so it never takes the screen from the
    /// text.
    private func noticeArea(_ notice: String) -> some View {
        let words = PhoneReadableCaption(notice)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .accessibilityIdentifier(PhoneFileEditorView.noticeIdentifier)
        return ViewThatFits(in: .vertical) {
            words
            ScrollView { words }
        }
        .frame(maxHeight: noticeHeight)
    }

    /// Take the snapshot inside the task so a key delivered before it
    /// starts is included even when Save would just close the editor.
    private func save() {
        Task {
            guard let text = textBox.view?.text else { return }
            await model.save(text)
        }
    }

    /// Cancel: the model closes the editor, or asks first when the text
    /// holds changes. With no text view yet, the text is the one the editor
    /// opened on, which holds changes when it is a draft's.
    private func cancel() {
        Task { await model.cancel(text: textBox.view?.text ?? model.openingText) }
    }
}

/// Recover a copy without putting the draft into TextKit. Sharing or
/// cancelling a share leaves the original in place. Only the editor's
/// existing confirmation can authorize removing it.
private struct PhoneDraftRecovery: View {
    @ObservedObject var model: PhoneFileEditorModel
    @State private var shareFiles: [URL] = []
    @State private var sharing = false
    @AccessibilityFocusState private var shareFocused: Bool

    var body: some View {
        List {
            PhoneActionButton(title: PhoneExportWording.share) {
                Task {
                    guard let copy = await model.shareDraft() else { return }
                    shareFiles = [copy]
                    sharing = true
                }
            }
            .accessibilityFocused($shareFocused)
            PhoneActionButton(title: AudioEditorWording.discardButton, role: .destructive) {
                model.isAskingToDiscard = true
            }
        }
        .disabled(model.isSaving)
        .sheet(isPresented: $sharing, onDismiss: finishSharing) {
            PhoneShareSheet(files: shareFiles) { sharing = false }
        }
    }

    /// Also runs after a swipe that did not call the activity handler.
    private func finishSharing() {
        if let file = shareFiles.first {
            Task { await OffMainWork.run { KeptCopyShares.current.finish(file) } }
        }
        shareFiles = []
        PhoneListFocus.focus($shareFocused)
    }
}

// MARK: - The Text View

/// The way from the editor's screen to its text view's text. The text can
/// be megabytes long, so no SwiftUI state mirrors it at each keystroke: the
/// screen asks the text view for it when Save or Cancel is pressed.
@MainActor
final class PhoneEditableTextBox {
    /// The text view, once it is made.
    weak var view: UITextView?

    /// Let the model read the current view even if SwiftUI remakes it.
    func connect(to model: PhoneFileEditorModel) {
        model.currentText = { [self] in view?.text }
    }
}

/// The editor's text: one editable `UITextView`, which VoiceOver and a
/// braille display edit as any text field (FR84).
///
/// The text is given once, as the view is made, and never assigned again,
/// so a redraw of the screen (a refused save's words appearing) leaves the
/// text, the insertion point, and the scroll position as the person has
/// them.
struct PhoneEditableTextArea: UIViewRepresentable {
    /// The editor the text belongs to: it gives the text to open with, and
    /// hears of each change, so that it keeps the unsaved ones.
    let model: PhoneFileEditorModel
    /// What VoiceOver calls the text view.
    let label: String
    /// Where the screen reads the text from.
    let box: PhoneEditableTextBox

    func makeUIView(context: Context) -> UITextView {
        let view = PhoneEditorTextView.make(text: model.openingText, usingTextKit2: PhoneFileEditorLimits.usesTextKit2)
        view.accessibilityLabel = label
        view.delegate = context.coordinator
        box.view = view
        return view
    }

    /// Keeps the label and the listener current through a redraw; the text
    /// is the person's from the moment the view is made.
    func updateUIView(_ view: UITextView, context: Context) {
        view.accessibilityLabel = label
        context.coordinator.model = model
    }

    func makeCoordinator() -> ChangeListener {
        ChangeListener(model: model)
    }

    /// The text view's delegate, between the person's hands and the model.
    @MainActor
    final class ChangeListener: NSObject, UITextViewDelegate {
        /// The editor the text belongs to.
        var model: PhoneFileEditorModel

        /// A listener that tells `model`.
        init(model: PhoneFileEditorModel) {
            self.model = model
        }

        /// Takes keys throughout a save, and none once the editor closes:
        /// what came then would look typed and be lost.
        ///
        /// The text view itself stays editable. Made read-only as the
        /// editor closed, a long text kept the app busy for more than 90
        /// seconds once something asked for the elements on the screen
        /// (measured with XCTest; VoiceOver asks for them too) (B75).
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            !model.isClosed
        }

        /// The text changed under the person's hands, by typing, braille,
        /// dictation, or paste.
        func textViewDidChange(_ textView: UITextView) {
            model.textChanged()
        }
    }
}

/// Makes the editor's text view, for the screen and for the test that
/// measures it (`PhoneFileEditorMemoryTests`), so that what is measured is
/// what is shown.
@MainActor
enum PhoneEditorTextView {
    /// A text view holding `text`, laid out with TextKit 2 or, without it,
    /// with TextKit 1 and its layout that skips what is off screen.
    ///
    /// Every substitution of the keyboard's is off: a manifest and the
    /// interface text are JSON, which curled quotation marks and dashes
    /// break, and a book's text keeps its markers as typed. The type
    /// follows the person's text size.
    static func make(text: String, usingTextKit2: Bool) -> UITextView {
        let view = UITextView(usingTextLayoutManager: usingTextKit2)
        if !usingTextKit2 {
            // TextKit 1 lays out only what is asked for, so a long text opens without being measured whole.
            view.layoutManager.allowsNonContiguousLayout = true
        }
        view.font = UIFont.preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.text = text
        return view
    }
}
