import SwiftUI
import TextMouthBase
import TextMouthParsers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The words of the New Book from Text sheet that no other wording enum owns
/// (FR34). Cancel is `CommonWording.cancel`, and the Title and Author
/// fields' names are `MetadataEditorWording`'s.
enum TextInputWording {
    /// The question about texts never added, at launch and as New from Text
    /// is chosen (Q30), on both platforms.
    static var continueQuestion: String {
        // Translators: Prompt on launch or New from Text when unsaved drafts exist.
        InterfaceText.line("textInput.continueQuestion", "Continue editing your unsaved text?")
    }

    /// A problem with the local safety copy, followed by the system's reason.
    static var draftFailed: String {
        // Translators: Error in New Book from Text; text remains in editor.
        InterfaceText.line("textInput.draftFailed", "Could not save the draft.")
    }

    /// The first word of the default title of a book made from pasted text.
    static var defaultTitleName: String {
        // Translators: Audio editor shortcut; Edit menu Paste in conflict message; pasted-book default title prefix.
        InterfaceText.line("common.paste", "Paste")
    }

    /// The sentence both Open in Editor failures end with.
    static var pasteOrTypeInstead: String {
        // Translators: Second sentence announced when Open in Editor fails.
        InterfaceText.line("textInput.pasteOrTypeInstead", "Paste or type the text here instead, or try again.")
    }

    /// The caption beside the title field, which VoiceOver skips.
    static var titleCaption: String {
        // Translators: Visual caption beside title field in New Book from Text; VoiceOver skips it.
        InterfaceText.line("textInput.titleCaption", "Title:")
    }

    /// The caption beside the author field, which VoiceOver skips.
    static var authorCaption: String {
        // Translators: Visual caption beside author field in New Book from Text; VoiceOver skips it.
        InterfaceText.line("textInput.authorCaption", "Author:")
    }

    /// The button that puts the clipboard's text in the editor.
    static var pasteFromClipboard: String {
        // Translators: Button in New Book from Text: replaces text from clipboard.
        InterfaceText.line("textInput.pasteFromClipboard", "Paste from Clipboard")
    }

    /// The hint of that button.
    static var pasteHint: String {
        // Translators: Hint of Paste from Clipboard in New Book from Text.
        InterfaceText.line("textInput.pasteHint", "Replaces the text with the text on the clipboard")
    }

    /// The button that opens the text in the user's own editor.
    static var openInEditor: String {
        // Translators: Button in New Book from Text: opens text in external editor.
        InterfaceText.line("textInput.openInEditor", "Open in Editor")
    }

    /// The hint of that button.
    static var openInEditorHint: String {
        // Translators: Hint of Open in Editor in New Book from Text.
        InterfaceText.line("textInput.openInEditorHint", "Opens the text in an external editor")
    }

    /// The button that brings the editor's saved file back.
    static var reloadFromEditor: String {
        // Translators: Button in New Book from Text after Open in Editor.
        InterfaceText.line("textInput.reloadFromEditor", "Reload from Editor")
    }

    /// The hint of that button.
    static var reloadHint: String {
        // Translators: Hint of Reload from Editor in New Book from Text.
        InterfaceText.line("textInput.reloadHint", "Reloads the text from the editor's file")
    }

    /// The text area's label.
    static var textContentLabel: String {
        // Translators: VoiceOver label of text area in New Book from Text.
        InterfaceText.line("textInput.textContentLabel", "Text content")
    }

    /// The text area's hint.
    static var textContentHint: String {
        // Translators: Hint of text area in New Book from Text.
        InterfaceText.line("textInput.textContentHint", "Enter or paste the text for the new book")
    }

    /// The text area's value: how much text it holds.
    static func textContentValue(characterCount: Int) -> String {
        characterCount == 0
            // Translators: Spoken value of empty text area in New Book from Text.
            ? InterfaceText.line("textInput.textContentValue.empty", "Empty")
            // Translators: Spoken value of text area in New Book from Text. %lld: character count.
            : InterfaceText.line("textInput.textContentValue.characters", "\(number: characterCount) characters")
    }

    /// The hint of the Cancel button.
    static var cancelHint: String {
        // Translators: Hint of Cancel in New Book from Text.
        InterfaceText.line("textInput.cancelHint", "Closes this view without making a book")
    }

    /// The button that adds the new book.
    static var addToLibrary: String {
        // Translators: New Book from Text button; Library toolbar button, VoiceOver label, and sheet title. Title case.
        InterfaceText.line("common.addToLibrary", "Add to Library")
    }

    /// The hint of that button while there is no text to add.
    static var addDisabledHint: String {
        // Translators: Hint of dimmed Add to Library button in New Book from Text when empty.
        InterfaceText.line("textInput.addDisabledHint", "Enter some text first.")
    }

    /// The sheet's window title.
    static var windowTitle: String {
        // Translators: Window title of New Book from Text sheet.
        InterfaceText.line("textInput.windowTitle", "New Book from Text")
    }
}

enum TextImportPolicy {
    static func defaultTitle(for date: Date = Date()) -> String {
        timestampedTitle(TextInputWording.defaultTitleName, at: date)
    }

    /// `name` followed by `date` to the minute, as "Paste 2026-10-04 06:30":
    /// the default title of a book TextMouth makes itself, from pasted text
    /// or from a recording, so each is told apart by when it was made.
    static func timestampedTitle(_ name: String, at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "\(name) \(formatter.string(from: date))"
    }

    static func canAdd(text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Pasting and the External Editor

    /// What VoiceOver says when Paste from Clipboard finds no text on the
    /// clipboard: nothing on the screen would tell a listener it did nothing.
    static var noClipboardTextAnnouncement: String {
        SentenceWording.joined([
            // Translators: First sentence announced when Paste from Clipboard finds empty clipboard.
            InterfaceText.line("textImportPolicy.noClipboardText.unchanged", "The clipboard has no text to paste, so the text is unchanged."),
            // Translators: Second sentence announced when Paste from Clipboard finds empty clipboard.
            InterfaceText.line("textImportPolicy.noClipboardText.again", "Copy some text, then paste again."),
        ])
    }

    /// What VoiceOver says when iOS would not let Paste from Clipboard read
    /// the text on the clipboard: copying again would be refused again, so it
    /// says what lets the paste through.
    static var clipboardRefusedAnnouncement: String {
        // Translators: Announced when iOS blocks Paste from Clipboard. Settings is the iPhone Settings app.
        InterfaceText.line("textImportPolicy.clipboardRefused", "TextMouth was not allowed to read the clipboard, so the text is unchanged. Choose Allow Paste when iOS asks, or set Paste from Other Apps to Allow for TextMouth in the Settings app.")
    }

    /// What VoiceOver says when Open in Editor could not write the text to a
    /// file for the editor to open.
    static var editorOpenFailedAnnouncement: String {
        SentenceWording.joined([
            // Translators: First sentence announced when Open in Editor can't write file.
            InterfaceText.line("textImportPolicy.editorOpenFailedAnnouncement", "Could not open the text in an editor, because its file could not be written."),
            TextInputWording.pasteOrTypeInstead,
        ])
    }

    /// What VoiceOver says when Open in Editor wrote the file but no app
    /// opened it, as when nothing on this Mac opens plain text files.
    static var editorNotOpenedAnnouncement: String {
        SentenceWording.joined([
            // Translators: First sentence announced when Open in Editor finds no text editor app.
            InterfaceText.line("textImportPolicy.editorNotOpenedAnnouncement", "Could not open the text in an editor, because no app opened its file."),
            TextInputWording.pasteOrTypeInstead,
        ])
    }

    /// What VoiceOver says when Reload from Editor could not read the editor's
    /// file back, so the text here is unchanged. The editor may have been
    /// closed, or the file moved, so Open in Editor is named as another way.
    static var reloadFailedAnnouncement: String {
        SentenceWording.joined([
            // Translators: First sentence announced when Reload from Editor fails.
            InterfaceText.line("textImportPolicy.reloadFailed.unchanged", "Could not read the text back from the editor's file, so the text here is unchanged."),
            // Translators: Second sentence when Reload from Editor fails. %1$@: Reload from Editor button. %2$@: Open in Editor button.
            InterfaceText.line("textImportPolicy.reloadFailedAnnouncement.choose", "Save the file in the editor, then choose \(TextInputWording.reloadFromEditor) again, or choose \(TextInputWording.openInEditor) to start again."),
        ])
    }

    /// What VoiceOver says after Reload from Editor read a file whose
    /// encoding nothing in it could tell, so some characters may be wrong.
    static var reloadMayBeMisreadAnnouncement: String {
        SentenceWording.joined([
            // Translators: First sentence after Reload from Editor reads file of unknown encoding.
            InterfaceText.line("textImportPolicy.reloadMayBeMisread.characters", "The text was reloaded, but the editor's file does not say what encoding it is in, so some characters may be wrong."),
            // Translators: Second sentence after Reload from Editor reads unknown encoding. Keep UTF-8. %@: Reload from Editor button.
            InterfaceText.line("textImportPolicy.reloadMayBeMisread.choose", "Check the text, or save the file in the editor as UTF-8 and choose \(TextInputWording.reloadFromEditor) again."),
        ])
    }

    /// What Paste from Clipboard found on the system's clipboard (FR85).
    enum ClipboardContents: Equatable {
        /// Text to paste.
        case text(String)
        /// No text, or empty text, which pastes nothing.
        case empty
        /// Text that iOS would not let TextMouth read: the person chose
        /// Don't Allow Paste, or has set Paste from Other Apps to Deny.
        /// The Mac never refuses.
        case refused

        /// The contents from what the system's clipboard said: whether it
        /// holds any text, and the text it gave when asked. Text the system
        /// said it holds and then would not give is refused, which is not
        /// the same as an empty clipboard, and copying again cannot cure it.
        init(hasStrings: Bool, string: String?) {
            if let pasted = TextImportPolicy.pastedText(fromClipboard: string) {
                self = .text(pasted)
            } else {
                self = hasStrings && string == nil ? .refused : .empty
            }
        }

        /// The text to paste, or nil when there is none to paste.
        var text: String? {
            if case .text(let pasted) = self { return pasted }
            return nil
        }

        /// What the screen shows and VoiceOver says when nothing is pasted:
        /// the reason, which differs for a refusal.
        var noTextAnnouncement: String {
            self == .refused ? TextImportPolicy.clipboardRefusedAnnouncement : TextImportPolicy.noClipboardTextAnnouncement
        }
    }

    /// What is on the system's clipboard now: what Paste from Clipboard
    /// reads, on the Mac and on the iPhone (FR85).
    static func clipboardContents() -> ClipboardContents {
        #if os(macOS)
        let string = NSPasteboard.general.string(forType: .string)
        return ClipboardContents(hasStrings: string != nil, string: string)
        #else
        // Asking whether there is text shows nothing; reading it is what iOS
        // may ask the person to allow, so an empty clipboard is never read.
        let board = UIPasteboard.general
        guard board.hasStrings else { return .empty }
        return ClipboardContents(hasStrings: true, string: board.string)
        #endif
    }

    /// The text to put in the editor from the clipboard's text: nil when the
    /// clipboard holds none, or an empty string, which pastes nothing.
    static func pastedText(fromClipboard string: String?) -> String? {
        guard let string, !string.isEmpty else { return nil }
        return string
    }

    /// The text of the file an external editor saved, and whether it may be
    /// misread.
    struct ReloadedText: Equatable {
        /// The text, line endings made line feeds.
        var text: String
        /// Whether the text is Windows-1252 only because nothing in the file
        /// told its encoding, and it holds characters beyond ASCII: an
        /// editor that saved a legacy encoding the guess could not settle
        /// shows its characters wrong, and nothing else tells the listener.
        var mayBeMisread: Bool
    }

    /// The text of the file an external editor saved, read as a file of an
    /// import is: UTF-8, or the encoding a byte-order mark names, or the
    /// encoding the bytes look like (`TextEncodingGuesser`), and Windows-1252
    /// only when no guess can be trusted. The text goes into the draft as it
    /// is, so no guess needs recording. Nil when the file cannot be read at
    /// all.
    static func reloadedText(from url: URL) -> ReloadedText? {
        guard let decoded = try? TextFileDecoder.readDecodedText(at: url, format: .txt, policy: .guess) else {
            return nil
        }
        return ReloadedText(
            text: decoded.text,
            mayBeMisread: decoded.usedFallback && !decoded.text.allSatisfy(\.isASCII)
        )
    }

    /// Writes `text` to a new file in `folder` for an external editor to
    /// open, and returns its URL, or nil when the file could not be written
    /// (a folder that is not there, one that cannot be written to, a full
    /// disk).
    static func writeForEditor(_ text: String, inFolder folder: URL) -> URL? {
        let url = folder.appendingPathComponent("TextMouth_\(UUID().uuidString).txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    /// Takes away the file at `url`, once New from Text needs it no more.
    /// What the external editor saved there and Reload never read is the only
    /// copy of the listener's text, so a file that no longer holds `known`,
    /// what TextMouth last wrote or read there, goes to the Trash (B253). One
    /// that can't go there stays in the temporary folder, which macOS empties.
    static func retireEditorFile(
        at url: URL, knowing known: Data, trashItem: (URL) throws -> Void = FileImportService.moveToTrash
    ) {
        if (try? Data(contentsOf: url)) == known {
            try? FileManager.default.removeItem(at: url)
        } else {
            try? trashItem(url)
        }
    }

    /// The title a book made from text is given: the one typed without its
    /// surrounding blanks, or "Untitled" when it holds nothing else, so a
    /// title of spaces is no title and no file named for spaces.
    static func resolvedTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled" : trimmed // l10n: no (stored id: the placeholder title a book is saved with)
    }

    /// Produces a single safe path component while keeping the book's
    /// display title unchanged in metadata.
    static func textFilename(for title: String) -> String {
        fileName(for: title, extension: "txt")
    }

    /// A single safe path component for the file of a book titled `title`,
    /// ending in `fileExtension`: the title, with each run of characters a
    /// file name cannot hold, or that Finder shows differently, made a
    /// hyphen, and "Untitled" for a title of none of the others. The book's
    /// display title stays as it was, in its record.
    static func fileName(for title: String, extension fileExtension: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let pieces = resolvedTitle(title).components(separatedBy: forbidden)
        let base = pieces.filter { !$0.isEmpty }.joined(separator: "-")
        return "\(base.isEmpty ? "Untitled" : base).\(fileExtension)" // l10n: no (a file name, not interface text)
    }
}

struct TextInputView: View {
    @ObservedObject var model: NewFromTextModel
    let onAdd: () -> Void
    let onCancel: () -> Void

    @State private var editorTempURL: URL?
    /// What that file held when TextMouth last wrote or read it.
    @State private var editorBytes = Data()
    @State private var showReload = false
    /// Why the last paste, Open in Editor, or Reload did not do its work,
    /// shown beside the buttons as well as spoken, so a braille display
    /// shows it too and a missed announcement leaves a trace. Cleared when
    /// the text changes and when the next of the three begins.
    @State private var failureMessage: String?
    /// What to check after a Reload, shown and spoken like a failure but
    /// kept while the reloaded text stays: its characters may be wrong.
    @State private var reloadNote: String?
    /// The text the note is about. The note is shown only while the text is
    /// still this: once the listener edits it, the doubt is theirs to settle.
    @State private var reloadedContent: String?
    /// Whether the question before discarding typed text is showing.
    @State private var isAskingToDiscard = false

    var body: some View {
        VStack(spacing: 12) {
            // Why it is back, after a save that failed (B106), which
            // `TextDraftRecovery.present(in:of:)` has VoiceOver say.
            OperationFailureNotice(message: model.saveFailure)
            // MARK: - Title and Author Fields
            HStack {
                Text(TextInputWording.titleCaption)
                    .accessibilityHidden(true)
                TextField(MetadataEditorWording.titleField, text: $model.title)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(MetadataEditorWording.titleField)
            }

            HStack {
                Text(TextInputWording.authorCaption)
                    .accessibilityHidden(true)
                TextField(MetadataEditorWording.authorField, text: $model.author)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(MetadataEditorWording.authorField)
            }

            TextDraftDestination(model: model)
            // MARK: - Top Button Bar
            HStack(spacing: 10) {
                Button(TextInputWording.pasteFromClipboard) {
                    pasteFromClipboard()
                }
                .accessibilityLabel(TextInputWording.pasteFromClipboard)
                .accessibilityHint(TextInputWording.pasteHint)

                Button(TextInputWording.openInEditor) {
                    openInEditor()
                }
                .accessibilityLabel(TextInputWording.openInEditor)
                .accessibilityHint(TextInputWording.openInEditorHint)

                if showReload {
                    Button(TextInputWording.reloadFromEditor) {
                        reloadFromEditor()
                    }
                    .accessibilityLabel(TextInputWording.reloadFromEditor)
                    .accessibilityHint(TextInputWording.reloadHint)
                }

                Spacer()
            }

            // MARK: - Text Editor
            TextEditor(text: $model.text)
                .font(.body)
                .border(Color.secondary.opacity(0.3), width: 1)
                .accessibilityLabel(TextInputWording.textContentLabel)
                .accessibilityHint(TextInputWording.textContentHint)
                .accessibilityValue(TextInputWording.textContentValue(characterCount: model.text.count))

            // MARK: - Why Something Did Not Work
            if let failureMessage {
                OperationFailureNotice(message: failureMessage)
            }
            if let reloadNote, model.text == reloadedContent {
                Text(reloadNote)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // MARK: - Bottom Buttons
            HStack {
                Spacer()

                Button(CommonWording.cancel) {
                    isAskingToDiscard = model.requestCancel(close: closeOnCancel)
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(CommonWording.cancel)
                .accessibilityHint(TextInputWording.cancelHint)

                Button(TextInputWording.addToLibrary) {
                    cleanupTempFile()
                    onAdd()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!TextImportPolicy.canAdd(text: model.text))
                .accessibilityLabel(TextInputWording.addToLibrary)
                // The hint says why the button is dimmed; once it is not, the label says all.
                .accessibilityHint(!TextImportPolicy.canAdd(text: model.text) ? TextInputWording.addDisabledHint : "")
            }
        }
        .padding()
        .frame(width: 600, height: 500)
        .navigationTitle(TextInputWording.windowTitle)
        // A reason that no longer applies is never read beside new input.
        .clearingFailure($failureMessage, whenChanged: model.text)
        #if os(macOS)
        .escapeInFieldsPressesCancel()
        // Return and Escape both keep the text (Q30).
        .alertWithSafeKeys(
            NewFromTextModel.discardTitle,
            isPresented: $isAskingToDiscard,
            cancel: CommonWording.cancel,
            answer: AudioEditorWording.discardButton,
            action: closeOnCancel
        )
        #endif
    }

    // MARK: - Actions

    /// Cleans up any external editor file and closes the sheet without making a book.
    private func closeOnCancel() {
        cleanupTempFile()
        onCancel()
    }

    /// Shows `message` beside the buttons and has VoiceOver say it, once.
    private func fail(_ message: String) {
        failureMessage = message
        VoiceOverAnnouncer.announce(message)
    }

    /// Forgets the last action's failure and note, as the next one begins.
    private func beginAction() {
        failureMessage = nil
        reloadNote = nil
        reloadedContent = nil
    }

    private func pasteFromClipboard() {
        beginAction()
        let contents = TextImportPolicy.clipboardContents()
        if let pasted = contents.text {
            model.text = pasted
        } else {
            // Nothing changed, and nothing on the screen would say so.
            fail(contents.noTextAnnouncement)
        }
    }

    private func openInEditor() {
        beginAction()
        #if os(macOS)
        let folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        guard let fileURL = TextImportPolicy.writeForEditor(model.text, inFolder: folder) else {
            // The user can try again, or paste or type; but not in silence.
            fail(TextImportPolicy.editorOpenFailedAnnouncement)
            return
        }
        // Nothing may open the file; then there is no editor to reload from,
        // and Reload, if an earlier Open in Editor showed it, keeps reading
        // the earlier file, which an editor did open.
        guard NSWorkspace.shared.open(fileURL) else {
            try? FileManager.default.removeItem(at: fileURL)
            fail(TextImportPolicy.editorNotOpenedAnnouncement)
            return
        }
        cleanupTempFile()
        editorTempURL = fileURL
        editorBytes = Data(model.text.utf8)
        showReload = true
        #else
        // Phase 0: iOS has no external editor to open the text in; phase 1
        // decides what stands in for it. Nothing happens, and nothing throws.
        #endif
    }

    private func reloadFromEditor() {
        beginAction()
        // The bytes come first: what the editor saves between the two reads then counts as never read.
        guard let url = editorTempURL, let bytes = try? Data(contentsOf: url), let reloaded = TextImportPolicy.reloadedText(from: url) else {
            // The content stays as it was, and the listener is told so.
            fail(TextImportPolicy.reloadFailedAnnouncement)
            return
        }
        editorBytes = bytes
        model.text = reloaded.text
        if reloaded.mayBeMisread {
            reloadNote = TextImportPolicy.reloadMayBeMisreadAnnouncement
            reloadedContent = reloaded.text
            VoiceOverAnnouncer.announce(TextImportPolicy.reloadMayBeMisreadAnnouncement)
        }
    }

    /// Lets the external editor's file go.
    private func cleanupTempFile() {
        guard let url = editorTempURL else { return }
        TextImportPolicy.retireEditorFile(at: url, knowing: editorBytes)
        editorTempURL = nil
    }
}

/// Both editors name the actual destination, especially when the original
/// folder no longer exists. The heading and value are a single braille stop.
struct TextDraftDestination: View {
    @ObservedObject var model: NewFromTextModel

    var body: some View {
        let name = RecordingWording.folderLabel
        let folder = RecordingWording.folderName(model.folderPath)
        #if os(iOS)
        // In place of `LabeledContent`, whose value iOS draws in gray.
        PhoneValueRow(name: name, value: folder).readAsOneElement()
        #else
        // A text of its own for VoiceOver, as the Location row of Settings has (B502), and no label on the row.
        LabeledContent(name, value: folder)
            .accessibilityRepresentation { Text(verbatim: SentenceWording.commaJoined([name, folder])) }
        #endif
        OperationFailureNotice(message: model.draftFailure)
    }
}

/// The same handoff on both platforms. Submit only after dismissal so even
/// a very fast failure or duplicate question has somewhere to appear.
struct TextDraftPresentation: ViewModifier {
    let library: LibraryViewModel
    @ObservedObject var hub: NewFromTextHub
    let window: PlatformWindow?

    func body(content: Content) -> some View {
        content
            .onAppear { library.textDrafts.scan(in: library) }
            .onReceive(NotificationCenter.default.publisher(for: .dataDirectoryDidBecomeAvailable)) { _ in
                library.textDrafts.scan(in: library)
            }
            .onReceive(library.textDrafts.ready) { origin in
                #if os(macOS)
                // Follow a closed window's draft to the first Library window,
                // exactly as for duplicate questions.
                let windows = LibraryWindowRouter.shared.registeredLibraryWindows.compactMap { ImportOrigin(window: $0) }
                guard let here = ImportOrigin(window: window), window?.attachedSheet == nil,
                      ImportDecisionQueue.askingWindow(for: origin, among: windows) == here else { return }
                #endif
                library.textDrafts.present(in: hub, of: library)
            }
            .sheet(item: $hub.model, onDismiss: {
                hub.screenClosed(in: library, from: ImportOrigin(window: window))
            }) { shown in
                editor(shown)
                    .onAppear { shown.watch() }
                    .onDisappear { shown.flush() }
            }
    }

    /// If the drive went away, a retry performs the same availability
    /// check as Try Again. Never create a library where a volume used to be.
    private func submit(_ shown: NewFromTextModel) {
        guard library.retryDataDirectory() else {
            shown.saveFailure = library.dataDirectoryUnavailability?.explanation
            return
        }
        hub.add(shown)
    }

    /// Keep the platform's own controls, including the Mac's external editor.
    @ViewBuilder private func editor(_ shown: NewFromTextModel) -> some View {
        #if os(macOS)
        TextInputView(model: shown, onAdd: { submit(shown) }, onCancel: { hub.cancel() })
        #else
        PhoneNewFromTextSheet(model: shown, onAdd: { submit(shown) }, onCancel: { hub.cancel() })
        #endif
    }
}
