import Foundation
import TextMouthBase
import TextMouthParsers

/// The words for deleting the original file of a book just imported, in the
/// mode the Trash preference chooses (TODO S09). The "After Importing a
/// Book" preference deletes it automatically or asks first, and the
/// deletion goes to the Trash or is permanent like every other removal, so
/// these words are built from `RemovalMode` and always say which.
///
/// Every sentence is a whole localized string for each mode and each way of
/// naming the file (FR34), never an English verb glued to a noun.
struct OriginalFileDeletionWording: Equatable {
    /// To the Trash, or permanently.
    let mode: RemovalMode
    /// The file's name, when one is known.
    let fileName: String?
    /// The names of the other volumes read with it, which go with it (FU122);
    /// none for one file.
    let otherFileNames: [String]

    /// The words for deleting the file named `fileName` with "Move to Trash
    /// instead of deleting" set to `movesToTrash`.
    init(movesToTrash: Bool, fileName: String? = nil, otherFileNames: [String] = []) {
        mode = .deleting(movesToTrash: movesToTrash)
        self.fileName = fileName
        self.otherFileNames = otherFileNames
    }

    /// The volumes' names, the first five and how many more there are, since
    /// a set can hold dozens and VoiceOver reads the whole question:
    /// "“a.part1.rar” and “a.part2.rar”". Nil for one file.
    private var fileList: String? {
        guard let fileName, !otherFileNames.isEmpty else { return nil }
        return CountWording.quotedNames([fileName] + otherFileNames)
    }

    // MARK: The Confirmation

    /// The confirmation's title: "Move Original File to Trash?" or "Delete
    /// Original File Permanently?"
    var confirmationTitle: String {
        if !otherFileNames.isEmpty {
            return mode == .moveToTrash
                // Translators: Confirmation title after importing a multi-file book. Title case.
                ? InterfaceText.line("originalFileDeletion.confirmTrashTitle.files", "Move Original Files to Trash?")
                // Translators: Confirmation title after importing a multi-file book. Title case.
                : InterfaceText.line("originalFileDeletion.confirmDeleteTitle.files", "Delete Original Files Permanently?")
        }
        if mode == .moveToTrash {
            // Translators: Confirmation title after importing a single-file book. Title case.
            return InterfaceText.line("originalFileDeletion.confirmTrashTitle", "Move Original File to Trash?")
        }
        // Translators: Confirmation title after importing a single-file book. Title case.
        return InterfaceText.line("originalFileDeletion.confirmDeleteTitle", "Delete Original File Permanently?")
    }

    /// The confirmation's deleting button: "Move to Trash" or "Delete
    /// Permanently". The title and message name the file.
    var buttonTitle: String {
        mode.buttonTitle()
    }

    /// What the confirmation asks: "The book was imported.
    /// Move the original file “Notes.epub” to the Trash? You can recover it
    /// from the Trash until the Trash is emptied."
    var confirmationMessage: String {
        // Translators: First sentence of post-import original-file confirmation; question follows.
        let imported = InterfaceText.line("originalFileDeletion.confirmationMessage", "The book was imported.")
        return SentenceWording.joined([imported, question, consequence])
    }

    /// The question of the confirmation: whether to move or delete the
    /// original file, by name when the name is known. One whole sentence for
    /// each mode and each way of naming the file.
    private var question: String {
        if let fileList {
            return mode == .moveToTrash
                // Translators: Post-import confirmation for multi-file book. %@: quoted file names (may end with count of others).
                ? InterfaceText.line("originalFileDeletion.question.moveFiles", "Move the original files \(fileList) to the Trash?")
                // Translators: Post-import confirmation for multi-file book. %@: quoted file names (may end with count of others).
                : InterfaceText.line("originalFileDeletion.question.deleteFiles", "Delete the original files \(fileList) permanently?")
        }
        switch (mode == .moveToTrash, fileName) {
        case (true, let name?):
            // Translators: Post-import confirmation for original file. %@: file name.
            return InterfaceText.line("originalFileDeletion.question.moveNamed", "Move the original file “\(name)” to the Trash?")
        case (true, nil):
            // Translators: Post-import confirmation for original file when file name is unknown.
            return InterfaceText.line("originalFileDeletion.question.moveTrash", "Move the original file to the Trash?")
        case (false, let name?):
            // Translators: Post-import confirmation for original file. %@: file name.
            return InterfaceText.line("originalFileDeletion.question.deleteNamed", "Delete the original file “\(name)” permanently?")
        case (false, nil):
            // Translators: Post-import confirmation for original file when file name is unknown.
            return InterfaceText.line("originalFileDeletion.question.deletePermanently", "Delete the original file permanently?")
        }
    }

    /// What becomes of the file once it is removed this way.
    var consequence: String {
        if !otherFileNames.isEmpty {
            return mode == .moveToTrash
                // Translators: Multi-file post-import confirmation text and Move to Trash button hint.
                ? InterfaceText.line("originalFileDeletion.consequence.recoverFiles", "You can recover them from the Trash until the Trash is emptied.")
                // Translators: Multi-file post-import confirmation text and Delete Permanently button hint.
                : InterfaceText.line("originalFileDeletion.consequence.filesRecovered", "They cannot be recovered.")
        }
        return mode == .moveToTrash
            // Translators: Single-file post-import confirmation text and Move to Trash button hint.
            ? InterfaceText.line("originalFileDeletion.consequence.recover", "You can recover it from the Trash until the Trash is emptied.")
            // Translators: Single-file post-import confirmation text and Delete Permanently button hint.
            : InterfaceText.line("originalFileDeletion.consequence.recovered", "It cannot be recovered.")
    }

    // MARK: Storage Settings

    /// What "Delete After Import" does, as Storage settings explain it:
    /// "The original file will be moved to the Trash after a successful
    /// import."
    var automaticDeletionExplanation: String {
        mode == .moveToTrash
            // Translators: Storage settings caption for delete-after-import when moving to Trash.
            ? InterfaceText.line("originalFileDeletion.trashAfterImport", "The original file will be moved to the Trash after a successful import.")
            // Translators: Storage settings caption for delete-after-import when deleting permanently.
            : InterfaceText.line("originalFileDeletion.deleteAfterImport", "The original file will be permanently deleted after a successful import.")
    }

    /// What "Ask Each Time" does, as Storage settings explain it: "You will
    /// be asked whether to move the original file to the Trash after each
    /// import."
    var askingExplanation: String {
        mode == .moveToTrash
            // Translators: Storage settings caption for ask-after-import when moving to Trash.
            ? InterfaceText.line("originalFileDeletion.askingExplanation.trash", "You will be asked whether to move the original file to the Trash after each import.")
            // Translators: Storage settings caption for ask-after-import when deleting permanently.
            : InterfaceText.line("originalFileDeletion.asking.permanently", "You will be asked whether to delete the original file permanently after each import.")
    }

    // MARK: Failure

    /// A deletion that failed, then `reason`, as one sentence: "The original
    /// file “Notes.epub” could not be moved to the Trash: <reason>".
    func failureSentence(reason: String) -> String {
        switch (mode == .moveToTrash, fileName) {
        case (true, let name?):
            // Translators: Post-import Trash failure alert. %1$@: file name. %2$@: system reason sentence.
            return InterfaceText.line("originalFileDeletion.failureSentence.value", "The original file “\(name)” could not be moved to the Trash: \(reason)")
        case (true, nil):
            // Translators: Post-import Trash failure alert (unknown file name). %@: system reason sentence.
            return InterfaceText.line("originalFileDeletion.failureSentence.notMoved", "The original file could not be moved to the Trash: \(reason)")
        case (false, let name?):
            // Translators: Post-import delete failure alert. %1$@: file name. %2$@: system reason sentence.
            return InterfaceText.line("originalFileDeletion.failureSentence.valueNot", "The original file “\(name)” could not be deleted: \(reason)")
        case (false, nil):
            // Translators: Post-import delete failure alert (unknown file name). %@: system reason sentence.
            return InterfaceText.line("originalFileDeletion.failureSentence.notDeleted", "The original file could not be deleted: \(reason)")
        }
    }
}

/// Why an original file stays although "After Importing a Book" would delete
/// it: another file may lie at its path now (B265).
struct OriginalFileChanged: LocalizedError {
    /// The reason in `OriginalFileDeletionWording.failureSentence(reason:)`.
    var errorDescription: String? {
        // Translators: Reason original file wasn't removed; follows deletion failure. "It" is the file.
        InterfaceText.line("originalFileDeletion.changedSinceImport", "It changed after TextMouth began to import it.")
    }
}

extension OriginalFileStamp {
    /// Checks that the file at `url` is still the one an import read with
    /// this stamp. A file that has gone since is no other file, and the copy
    /// made of it may be the only one left.
    /// - Throws: `OriginalFileChanged` when another file lies there, or this
    ///   one has another size or date.
    func checkUnchanged(at url: URL) throws {
        if let now = OriginalFileStamp(of: url), !now.matches(self) { throw OriginalFileChanged() }
    }
}

/// Why an original file could not go: nothing lies at its path any more, but
/// other volumes of its set still lie at theirs, so it was renamed or moved
/// (FU122).
struct OriginalFileMissing: LocalizedError {
    /// The reason in `OriginalFileDeletionWording.failureSentence(reason:)`.
    var errorDescription: String? {
        // Translators: Reason one of several original files wasn't removed; follows failure sentence. "It" is that file.
        InterfaceText.line("originalFileDeletion.missingSinceImport", "It is no longer where it was when TextMouth imported it.")
    }
}

/// Why none of a book's several original files went (FU122): one of them
/// couldn't, which the failure names.
struct OriginalSetKept: LocalizedError {
    /// Why that one couldn't.
    let reason: any Error

    /// That reason, and what becomes of the others.
    var errorDescription: String? {
        // Translators: Follows failure reason for one of several original files: others stay too.
        let othersStay = InterfaceText.line("originalFileDeletion.othersStay", "The book's other original files stay too.")
        return SentenceWording.joined([reason.localizedDescription, othersStay])
    }
}
