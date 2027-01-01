import Foundation
import TextMouthBase

/// Edit Interface Text… on the iPhone (FR84): the person's own interface
/// lines, `interface_text.json`, edited in TextMouth's own editor.
///
/// The Mac fills the file with the interface language's lines when it has
/// none for the language, opens it in the person's editor, and reads it
/// again whenever it is saved (`InterfaceTextEditing`,
/// `InterfaceTextOverrides`). The iPhone's file sits in the app's own data
/// folder, which no other app reaches, so the same fill is followed by the
/// editor's screen, and its Save is the service's own
/// (`InterfaceTextOverrides.saveEdited`): the text is checked as every read
/// of the file checks it, written, and read again, so the person's lines
/// take effect as on the Mac. A text with a problem of the whole file is
/// not written, and its problem is said in the words Settings shows for it.
///
/// Shared code, so the Mac's test host tests it; only the iPhone app opens
/// an editor.
@MainActor
enum PhoneInterfaceTextEditing {
    /// Readies the person's file for the editor: fills it for `language`
    /// when it has none of its lines, as the Mac does, and reads it.
    /// - Returns: What the editor shows, or why nothing opens, in the Mac's
    ///   words: the file could not be made, or could not be opened.
    static func open(
        service: InterfaceTextOverrides = .shared,
        language: String = InterfaceLanguage.current.language,
        scope: InterfaceTextOverrides.EditScope = .automatic
    ) async -> Result<PhoneFileEditorDocument, PhoneFileEditorRefusal> {
        let filled = await service.fillFileForEditing(language: language, limit: PhoneFileEditorLimits.largestTextBytes, scope: scope)
        if case .failed(let reason) = filled {
            InterfaceTextOverrides.logEditFailure(reason)
            return .failure(PhoneFileEditorRefusal(InterfaceTextOverridesWording.editFailed))
        }
        let data: Data
        let editing: String?
        if case .languageOnly(let page) = filled {
            data = page
            editing = language
        } else if scope != .languageOnly, let file = await service.fileDataForEditing() {
            data = file
            editing = nil
        } else {
            InterfaceTextOverrides.logEditFailure("the file could not be read for the editor") // l10n: no (debug log text)
            return .failure(PhoneFileEditorRefusal(InterfaceTextOverridesWording.editOpenFailed))
        }
        let text: String
        switch PhoneFileEditorLimits.text(from: data) {
        case .success(let read):
            text = read
        case .failure(.tooLarge(let sizes)):
            return .failure(PhoneFileEditorRefusal(SentenceWording.joined([InterfaceTextOverridesWording.editOpenFailed, sizes])))
        case .failure(.notText):
            InterfaceTextOverrides.logEditFailure("the file is not UTF-8 text") // l10n: no (debug log text)
            return .failure(PhoneFileEditorRefusal(InterfaceTextOverridesWording.editOpenFailed))
        }
        return .success(PhoneFileEditorDocument(
            kind: editing.map(PhoneFileEditorDocument.Kind.interfaceLanguage) ?? .interfaceText,
            title: PhoneFileEditorWording.interfaceTextTitle,
            text: text,
            // A file of a version this TextMouth does not know opens as it is, and the screen says it was left alone,
            // as the Mac says it.
            notice: editing != nil ? PhoneFileEditorWording.oneLanguage
                : (filled == .unknownVersion ? InterfaceTextOverridesWording.editVersionUnknown : nil),
            save: { text in await save(text, to: service, language: editing) },
            close: {}
        ))
    }

    /// Saves `text` as the person's file through `service`, and says what
    /// came of it: how many of the person's lines are in use, and how many
    /// are ignored when any is, in the words Settings shows; or, for a text
    /// with a problem of the whole file, that problem, with nothing written.
    static func save(_ text: String, to service: InterfaceTextOverrides, language: String? = nil) async -> PhoneFileEditorSaveOutcome {
        let limit = PhoneFileEditorLimits.largestTextBytes
        guard text.utf8.count <= limit else {
            return .refused(PhoneFileEditorWording.tooLarge(bytes: text.utf8.count, limit: limit))
        }
        switch await service.saveEdited(Data(text.utf8), replacingLanguage: language, limit: limit) {
        case .saved(let outcome):
            var sentences = [InterfaceTextOverridesWording.inUse(outcome.inUse.count)]
            if !outcome.ignored.isEmpty {
                sentences.append(InterfaceTextOverridesWording.ignored(outcome.ignored.count))
            }
            return .saved(announcement: SentenceWording.joined(sentences), includesNotice: !outcome.ignored.isEmpty)
        case .refused(let problem):
            return .refused(InterfaceTextOverridesWording.fileProblemLine(reason: InterfaceTextOverridesWording.reason(problem)))
        case .notThisLanguage:
            return .refused(InterfaceTextOverridesWording.fileProblemLine(reason: PhoneFileEditorWording.oneLanguage))
        case .failed(let reason):
            InterfaceTextOverrides.logEditFailure(reason)
            return .refused(InterfaceTextOverridesWording.editFailed)
        }
    }
}
