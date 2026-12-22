import Foundation
import TextMouthBase
import TextMouthParsers

/// The two lists of rules on this device, for the sync (FR117): what it reads
/// of them, and what a merge writes to them (`SyncRules` has the merge).
///
/// Both are read on the main thread, in the same moment as the library. They
/// are small files on this device's own disk, as a library that syncs always
/// is; a file only in the cloud is never waited for.
@MainActor
struct SyncRuleHost {
    /// Keeps the text rules. A test gives its own, and its own `copy` and `editorHoldsCopy`.
    var service = TextSubstitutionService.shared
    /// Where the user's copy of the cleanup rules is.
    var copy = TextMouthPaths.transcriptCleanupRulesFile
    /// Whether that copy is open in TextMouth's own editor, which only the
    /// iPhone has: the Mac opens it in the user's.
    var editorHoldsCopy: @MainActor () -> Bool = {
        #if os(iOS)
        PhoneFileEditorHub.shared.holdsCleanupRules
        #else
        false
        #endif
    }

    /// Both lists as they are now.
    func files() -> SyncRuleFiles {
        SyncRuleFiles(text: service.rulesForSync, textStandsIn: service.rulesMayLackTheirOwn, cleanup: cleanupCopy())
    }

    /// The user's copy of the cleanup rules, no bytes for no copy; nil while
    /// it can't be read, or is open in TextMouth's own editor.
    /// An empty file is no list either: a write cut short leaves one, and it
    /// would delete every rule elsewhere.
    private func cleanupCopy() -> Data? {
        guard !editorHoldsCopy(), !TextMouthPaths.isDataDirectoryUnavailable else { return nil }
        switch SavedFile.read(copy, using: SavedFile.readWithoutDownloading) {
        case .missing: return Data()
        case .contents(let bytes) where !bytes.isEmpty: return bytes
        case .contents, .inCloud, .unreadable: return nil
        }
    }

    /// Writes the lists that a merge changed.
    /// - Returns: The lists it did not reach, because they were changed since
    ///   the merge was made or can't be written now: their keys are offered
    ///   again at the next sync.
    func apply(_ application: SyncRuleApplication) -> Set<SyncRuleList> {
        // While an operation holds the storage work, such as a move copying the library, the copy could miss what is
        // written here, and the rules it lacks would count as deleted ones.
        guard StorageBoundary.shared.heldFor == nil else { return Set(SyncRuleList.allCases) }
        var waiting = Set<SyncRuleList>()
        let changed = Dictionary(uniqueKeysWithValues: application.changed.map { ($0.list, $0) })
        if let start = application.start.text {
            let merged = changed[.text]?.textRules(keeping: start)
            if !service.takeSynced(merged, from: start) { waiting.insert(.text) }
        }
        if let start = application.start.cleanup, let merged = changed[.cleanup], !writeCleanup(merged, over: start) {
            waiting.insert(.cleanup)
        }
        return waiting
    }

    /// Writes `rules` into the user's copy of the cleanup rules, which was
    /// `start`, or into a new one made from TextMouth's own file. The copy is
    /// never deleted, also when no rule is left in it: it can hold more of the
    /// user's than rules.
    private func writeCleanup(_ rules: SyncRules, over start: Data) -> Bool {
        guard cleanupCopy() == start,
              let file = rules.cleanupFile(from: start.isEmpty ? TranscriptCleanupRuleFile.builtInBytes() ?? Data() : start)
        else { return false }
        do {
            try file.write(to: copy, options: .atomic)
            return true
        } catch {
            DiagnosticLog.event(.storage, "SYNC_RULES: the cleanup rules could not be written: \(error.localizedDescription)") // l10n: no (debug log text)
            return false
        }
    }
}
