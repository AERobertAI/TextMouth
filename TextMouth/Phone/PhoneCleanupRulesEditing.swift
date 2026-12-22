import Foundation
import TextMouthBase

/// Edit Rules… of the iPhone's Clean Up sheet (FR96): the user's copy of the
/// transcript cleanup's rules, transcript-cleanup.json, edited in TextMouth's
/// own editor (FR84).
///
/// The Mac makes the copy from TextMouth's own file and opens it in the user's
/// text editor (`TranscriptCleanupRuleFile.prepareUserCopy`), and the user goes
/// back to TextMouth's own rules by deleting it. The iPhone's data folder is
/// out of the user's reach, so the editor does both: it opens on TextMouth's
/// own file while there is no copy, Save makes the copy, and saving an emptied
/// text removes it. Cancel leaves everything as it was.
///
/// Save checks the text as every read of the copy does, and refuses one that
/// can't be used, so nothing written here is ever set aside later.
///
/// Shared code, so the Mac's test host tests it; only the iPhone app opens an
/// editor.
@MainActor
enum PhoneCleanupRulesEditing {
    /// Reads the user's copy at `url` for the editor, usable or not, or gives
    /// TextMouth's own file, `builtInBytes`, when there is none.
    /// - Returns: What the editor shows, or why nothing opens: a sentence, said
    ///   after "Couldn't open the rules:"
    ///   (`TranscriptCleanupWording.editRulesFailed(reason:)`).
    static func open(
        at url: URL = TextMouthPaths.transcriptCleanupRulesFile,
        reader: @escaping @Sendable (URL) throws -> Data = SavedFile.readWithoutDownloading,
        builtInBytes: Data? = TranscriptCleanupRuleFile.builtInBytes()
    ) async -> Result<PhoneFileEditorDocument, PhoneFileEditorRefusal> {
        // A copy in a data folder the library found unavailable (FR02) would
        // look like none, and TextMouth's own rules be saved over it.
        guard !TextMouthPaths.isDataDirectoryUnavailable else {
            return .failure(PhoneFileEditorRefusal(TranscriptCleanupError.libraryUnavailable.localizedDescription))
        }
        return await OffMainWork.run { opening(of: SavedFile.read(url, using: reader), orElse: builtInBytes) }.map { opening in
            // The text in the editor replaces the whole file, so no other device's rules may arrive in it meanwhile.
            SyncRuleHost.isCleanupBeingEdited = true
            return PhoneFileEditorDocument(
                kind: .cleanupRules,
                title: PhoneFileEditorWording.cleanupRulesTitle,
                text: opening.text,
                notice: opening.notice,
                save: { text in await OffMainWork.run { save(text, at: url) } },
                close: {
                    SyncRuleHost.isCleanupBeingEdited = false
                    SyncCenter.shared.libraryDidChange()
                }
            )
        }
    }

    /// What the editor opens with.
    private struct Opening: Sendable {
        /// The rules file's text.
        let text: String
        /// Why the copy can't be used, when it can't.
        let notice: String?
    }

    /// What the editor opens with for the user's copy, read as `copy`, or for
    /// `builtInBytes` when there is none; or why it can't open.
    private nonisolated static func opening(
        of copy: SavedFile.Read,
        orElse builtInBytes: Data?
    ) -> Result<Opening, PhoneFileEditorRefusal> {
        let bytes: Data
        switch copy {
        case .contents(let own):
            bytes = own
        case .missing:
            guard let builtInBytes else {
                return .failure(PhoneFileEditorRefusal(TranscriptCleanupError.libraryUnavailable.localizedDescription))
            }
            bytes = builtInBytes
        case .inCloud:
            return .failure(PhoneFileEditorRefusal(TranscriptCleanupWording.userCopyInCloud))
        case .unreadable(let reason):
            return .failure(PhoneFileEditorRefusal(reason))
        }
        switch PhoneFileEditorLimits.text(from: bytes) {
        case .success(let text):
            return .success(Opening(text: text, notice: whyUnusable(bytes).map(TranscriptCleanupWording.userCopyUnusable)))
        case .failure(.tooLarge(let sizes)):
            return .failure(PhoneFileEditorRefusal(sizes))
        case .failure(.notText):
            let reason = "it is not UTF-8 text" // l10n: no (a rule file's damage reason, English by question 3)
            return .failure(PhoneFileEditorRefusal(TranscriptCleanupWording.userCopyUnusable(.init(reason: reason, line: nil))))
        }
    }

    /// Saves `text` as the user's copy at `url`, in one step, as storage work,
    /// or removes the copy when `text` is empty or only white space. A text
    /// that can't be used as rules is refused, and so is any while the data
    /// folder is unavailable; nothing is written or removed then.
    private nonisolated static func save(_ text: String, at url: URL) -> PhoneFileEditorSaveOutcome {
        let bytes = Data(text.utf8)
        let isEmptied = text.allSatisfy(\.isWhitespace)
        if !isEmptied, let unusable = whyUnusable(bytes) {
            return .refused(PhoneFileEditorWording.cleanupRulesNotSaved(unusable))
        }
        do {
            try StorageBoundary.shared.perform(.textExtraction) { _ in
                guard !TextMouthPaths.isDataDirectoryUnavailable else { throw DataDirectoryUnavailableError(root: TextMouthPaths.root) }
                if isEmptied {
                    try FileManager.default.removeItem(at: url)
                } else {
                    try bytes.write(to: url, options: .atomic)
                }
            }
        } catch where isEmptied && BookCloudStorageService.isMissingItem(error) {
            // There was no copy to remove.
        } catch {
            return .refused(PhoneFileEditorWording.cleanupRulesNotSaved(reason: error.localizedDescription))
        }
        // The sheet under the editor says what the rules change now.
        return .saved(announcement: nil)
    }

    /// Why `bytes` can't be used as rules, and the line at fault; nil when they
    /// can.
    private nonisolated static func whyUnusable(_ bytes: Data) -> TranscriptCleanupRuleSet.Unusable? {
        do {
            _ = try TranscriptCleanupRuleSet.decoded(bytes)
            return nil
        } catch {
            return error
        }
    }
}
