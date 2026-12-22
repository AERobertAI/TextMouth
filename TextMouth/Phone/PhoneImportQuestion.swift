import Foundation

/// What the iPhone's import question sheet shows for the question an import
/// waits on (the spec's "Import questions"): the Mac's title and message,
/// then the Mac's choices with their words and hints, in a vertical list in
/// the Mac's order, and for a ZIP archive's books the Mac's folder name
/// field.
///
/// On iOS the Mac's presenter never shows a question, so without this sheet
/// a duplicate would wait for ever. One kind is never shown, and is
/// answered at once instead (`automaticAnswer(for:)`): the question whether
/// to delete an original file, since every original the shared import sees
/// on the phone is a scratch copy the app made, which the spec says is never
/// asked about. The offer to transcribe an audiobook just imported is shown,
/// with the Mac's Transcribe and Not Now (DR27).
struct PhoneImportQuestion: Equatable, Identifiable {
    /// One choice in the list.
    struct Choice: Equatable, Identifiable {
        /// What the choice answers, with the folder name for Create Folder
        /// read when it is pressed.
        /// The raw values are the case names, written out: `id` is built from
        /// them, so the ID never depends on how a case prints.
        enum Action: String, Equatable {
            case keepBoth
            case replaceExisting
            case cancel
            case createFolder
            case transcribe
            case continueDrafts
        }

        /// The Mac's title, which is the button's label, and its hint.
        let words: ImportDecisionChoiceWording
        /// What pressing it answers.
        let action: Action

        /// Tells the choices apart in a list: no question has two of one.
        var id: String { action.rawValue }

        /// The answer this choice gives, with `folderName` the text of the
        /// folder name field for Create Folder.
        func answer(folderName: String) -> ImportDecisionAnswer {
            switch action {
            case .keepBoth: return .keepBoth
            case .replaceExisting: return .replaceExisting
            case .cancel: return .cancel
            case .createFolder: return .createFolder(named: folderName)
            case .transcribe: return .transcribe
            case .continueDrafts: return .continueDrafts
            }
        }
    }

    /// The question it shows, whose answer must name it.
    let decisionID: ImportDecision.ID

    /// Tells one question's sheet from the next one's.
    var id: ImportDecision.ID { decisionID }
    /// The Mac's title, with its place among the questions waiting: the
    /// sheet's heading.
    let title: String
    /// The Mac's question, where focus lands as the sheet appears
    /// (`sendsVoiceOver`).
    let message: String
    /// Whether VoiceOver is sent to the question as its sheet appears, as it
    /// always was for what an import asks. The question about unsaved text
    /// is announced instead, and VoiceOver stays where iOS puts it: the user
    /// names each new place it is sent to (B104).
    let sendsVoiceOver: Bool
    /// The choices, in the order the list shows them.
    let choices: [Choice]
    /// For a ZIP archive's books, the folder name field's first text, the
    /// archive's name without its extension; nil when the question has no
    /// field.
    let suggestedFolderName: String?
    /// For a duplicate, the new copy's title, which the sheet names while
    /// Replace Existing works (`DuplicateCopyWording.replacing(bookTitle:)`);
    /// nil for any other question.
    let duplicateTitle: String?

    /// The sheet for `decision`, whose words are `wording`; nil for a
    /// question the phone answers itself (`automaticAnswer(for:)`).
    /// `replaceHint` makes Replace Existing's hint of the Mac's.
    init?(decision: ImportDecision, wording: ImportDecisionWording, replaceHint: (String) -> String = { $0 }) {
        decisionID = decision.id
        title = wording.title
        message = wording.message
        if case .textDrafts = decision.kind { sendsVoiceOver = false } else { sendsVoiceOver = true }
        switch decision.kind {
        case .duplicate(let duplicate):
            duplicateTitle = duplicate.book.title
            let replace = ImportDecisionChoiceWording.replaceExisting(acrossKinds: wording.replacesAcrossKinds)
            // "Keep Both", "Replace Existing", "Cancel": the Mac's row, top
            // to bottom, the choice that removes nothing first.
            choices = [
                Choice(words: .keepBoth, action: .keepBoth),
                Choice(
                    words: ImportDecisionChoiceWording(title: replace.title, hint: replaceHint(replace.hint)),
                    action: .replaceExisting
                ),
                Choice(words: .cancelDuplicate, action: .cancel),
            ]
            suggestedFolderName = nil
        case .zipFolder(let batch):
            choices = [
                Choice(words: .createFolder, action: .createFolder),
                Choice(words: .declineFolder, action: .cancel),
            ]
            suggestedFolderName = batch.suggestedFolderName
            duplicateTitle = nil
        case .textDrafts:
            choices = [
                Choice(words: .continueDrafts, action: .continueDrafts),
                Choice(words: .laterDrafts, action: .cancel),
            ]
            suggestedFolderName = nil
            duplicateTitle = nil
        case .transcriptionOffer:
            // "Transcribe", then "Not Now": the Mac's row, the default first.
            choices = [
                // The Mac's title, with the iPhone's hint, since the Mac's names the Mac.
                Choice(
                    words: ImportDecisionChoiceWording(
                        title: TranscriptionWording.offerTranscribeTitle,
                        hint: PhoneTranscriptionWording.offerTranscribeHint
                    ),
                    action: .transcribe
                ),
                Choice(words: .notNow, action: .cancel),
            ]
            suggestedFolderName = nil
            duplicateTitle = nil
        case .originalFile:
            return nil
        }
    }

    /// The question for the sheet to show now: the one `library` waits on,
    /// unless another sheet or alert comes first; nil when there
    /// is none, or one the phone answers itself. Replace Existing's hint says
    /// when it stops the library's copy playing, whose reader it closes (B192).
    @MainActor
    static func toShow(in library: LibraryViewModel) -> PhoneImportQuestion? {
        guard library.mayPresentImportSheet(.decision),
              let decision = library.importDecisions.current,
              let wording = library.currentImportDecisionWording else { return nil }
        return PhoneImportQuestion(decision: decision, wording: wording) { hint in
            guard case .duplicate(let duplicate) = decision.kind,
                  let match = library.duplicateMatch(for: duplicate.book) else { return hint }
            return library.deletionMessage(hint, deleting: [match])
        }
    }

    /// The answer the phone gives at once to a question of `kind`, which it
    /// never shows: Keep for an original file, which is the app's own
    /// scratch copy, swept once the import is over. Nil for the questions the
    /// sheet asks, the offer to transcribe among them (DR27).
    static func automaticAnswer(for kind: ImportDecision.Kind) -> ImportDecisionAnswer? {
        switch kind {
        case .originalFile: return .cancel
        case .duplicate, .zipFolder, .transcriptionOffer, .textDrafts: return nil
        }
    }

    /// Whether Create Folder can be pressed with `folderName` in the field:
    /// when it makes a folder name, by the Mac's rule, as its sheet dims the
    /// button.
    static func canCreateFolder(named folderName: String) -> Bool {
        BookFolder.normalizedName(folderName) != nil
    }

    /// Whether `choice` can be pressed with `folderName` in the field: every
    /// choice but Create Folder always can.
    func isEnabled(_ choice: Choice, folderName: String) -> Bool {
        choice.action != .createFolder || Self.canCreateFolder(named: folderName)
    }
}
