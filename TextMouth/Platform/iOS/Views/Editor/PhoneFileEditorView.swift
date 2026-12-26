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
/// two-finger scrub) is Cancel.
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
                PhoneEditableTextArea(
                    text: model.openingText,
                    label: PhoneFileEditorWording.textLabel,
                    box: textBox,
                    changed: { model.textChanged() }
                )
                .accessibilityIdentifier(PhoneFileEditorView.textIdentifier)
            }
            // The model asks for the text whenever it keeps the unsaved changes (`PhoneFileEditorDrafts`).
            .onAppear { model.currentText = { [textBox] in textBox.text } }
            .navigationTitle(model.document.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: PhoneAppWording.cancel, isEnabled: !model.isSaving) { cancel() }
                PhoneSheetButton(title: PhoneAppWording.save, isEnabled: !model.isSaving) { save() }
            }
            .alert(PhoneFileEditorWording.discardTitle, isPresented: .droppingRepeats(model, \.isAskingToDiscard)) {
                Button(AudioEditorWording.discardButton, role: .destructive) {
                    Task { await model.discard() }
                }
                Button(PhoneAppWording.cancel, role: .cancel) {}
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

    /// Save: hands the text view's text to the model. Nothing happens
    /// before the text view exists, when there is no text to save.
    private func save() {
        guard let text = textBox.text else { return }
        Task { await model.save(text) }
    }

    /// Cancel: the model closes the editor, or asks first when the text
    /// holds changes. With no text view yet, the text is the one the editor
    /// opened on, which holds changes when it is a draft's.
    private func cancel() {
        let text = textBox.text ?? model.openingText
        Task { await model.cancel(text: text) }
    }
}

// MARK: - The Text View

/// The way from the editor's screen to its text view's text. The text can
/// be megabytes long, so no SwiftUI state mirrors it at each keystroke: the
/// screen asks the text view for it when Save or Cancel is pressed.
@MainActor
final class PhoneEditableTextBox {
    /// The text view, once it is made.
    fileprivate weak var view: UITextView?

    /// The text view's text now; nil before the view is made.
    var text: String? {
        view?.text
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
    /// The text as the editor opens.
    let text: String
    /// What VoiceOver calls the text view.
    let label: String
    /// Where the screen reads the text from.
    let box: PhoneEditableTextBox
    /// Told of each change of the text, by typing, braille, dictation, or
    /// paste, so the screen's model keeps the unsaved changes.
    let changed: @MainActor () -> Void

    func makeUIView(context: Context) -> UITextView {
        let view = PhoneEditorTextView.make(text: text, usingTextKit2: PhoneFileEditorLimits.usesTextKit2)
        view.accessibilityLabel = label
        view.delegate = context.coordinator
        box.view = view
        return view
    }

    /// Keeps the label and the listener current through a redraw; the text
    /// is the person's from the moment the view is made.
    func updateUIView(_ view: UITextView, context: Context) {
        view.accessibilityLabel = label
        context.coordinator.changed = changed
    }

    func makeCoordinator() -> ChangeListener {
        ChangeListener(changed: changed)
    }

    /// The text view's delegate, which passes each change on.
    @MainActor
    final class ChangeListener: NSObject, UITextViewDelegate {
        /// Told of each change.
        var changed: @MainActor () -> Void

        /// A listener that tells `changed`.
        init(changed: @escaping @MainActor () -> Void) {
            self.changed = changed
        }

        /// The text changed under the person's hands.
        func textViewDidChange(_ textView: UITextView) {
            changed()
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
        let view = usingTextKit2 ? JumpingTextView(frame: .zero, textContainer: nil) : UITextView(usingTextLayoutManager: false)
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

    /// An animated jump across a book makes UIKit lay out the intervening
    /// text when the animation ends (B75). Move the viewport directly on
    /// long jumps. TextKit still owns one document, its selection, undo
    /// history and accessibility. Leave ordinary typing and drags alone.
    private final class JumpingTextView: UITextView {
        /// The visible area plus one more screen in either direction.
        private var nearby: CGRect { bounds.insetBy(dx: 0, dy: -bounds.height) }

        /// For a distant caret or single-line match, ask TextKit for just
        /// the destination. UIKit handles other selections, including
        /// multiline ranges and selections made before the first layout.
        override func scrollRangeToVisible(_ range: NSRange) {
            guard bounds.height > 0, range.location >= 0, range.length >= 0,
                  range.location <= textStorage.length, range.length <= textStorage.length - range.location,
                  let start = position(from: beginningOfDocument, offset: range.location),
                  let end = position(from: start, offset: range.length) else {
                super.scrollRangeToVisible(range)
                return
            }
            let first = caretRect(for: start)
            let last = range.length == 0 ? first : caretRect(for: end)
            guard first.height > 0, last.height > 0, first.midY == last.midY, !nearby.contains(first.origin) else {
                super.scrollRangeToVisible(range)
                return
            }
            super.scrollRectToVisible(first.union(last).insetBy(dx: -1, dy: -1), animated: false)
        }

        /// UIKit can reveal a selection by rectangle, without asking the
        /// public range method. Keep animations to one screen of travel.
        override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
            super.scrollRectToVisible(rect, animated: animated && rect.minY <= nearby.maxY && rect.maxY >= nearby.minY)
        }

        /// A scroll with an already resolved destination needs the same
        /// rule, including a return to the beginning of the document.
        override func setContentOffset(_ offset: CGPoint, animated: Bool) {
            super.setContentOffset(offset, animated: animated && abs(offset.y - bounds.minY) <= bounds.height)
        }
    }
}
