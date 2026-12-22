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
enum SyncRuleHost {
    /// Whether the cleanup rules are open in TextMouth's own editor (the
    /// iPhone's). Its Save writes the whole file, so nothing is read from it
    /// or written to it until the editor closes.
    static var isCleanupBeingEdited = false

    /// Both lists as they are now.
    static func files() -> SyncRuleFiles {
        let service = TextSubstitutionService.shared
        return SyncRuleFiles(text: service.rulesForSync, textStandsIn: service.rulesMayLackTheirOwn, cleanup: cleanupCopy())
    }

    /// The user's copy of the cleanup rules, no bytes for no copy; nil while
    /// it can't be read or is being edited. An empty file is no list either: a
    /// write cut short leaves one, and it would delete every rule elsewhere.
    private static func cleanupCopy() -> Data? {
        guard !isCleanupBeingEdited, !TextMouthPaths.isDataDirectoryUnavailable else { return nil }
        switch SavedFile.read(TextMouthPaths.transcriptCleanupRulesFile, using: SavedFile.readWithoutDownloading) {
        case .missing: return Data()
        case .contents(let bytes) where !bytes.isEmpty: return bytes
        case .contents, .inCloud, .unreadable: return nil
        }
    }

    /// Writes the lists that a merge changed.
    /// - Returns: The lists it did not reach, because they were changed since
    ///   the merge was made or could not be written: their keys are offered
    ///   again at the next sync.
    static func apply(_ application: SyncRuleApplication) -> Set<SyncRuleList> {
        var waiting = Set<SyncRuleList>()
        let changed = Dictionary(uniqueKeysWithValues: application.changed.map { ($0.list, $0) })
        if let start = application.start.text {
            let merged = changed[.text]?.textRules(keeping: start)
            if !TextSubstitutionService.shared.takeSynced(merged, from: start) { waiting.insert(.text) }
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
    private static func writeCleanup(_ rules: SyncRules, over start: Data) -> Bool {
        guard cleanupCopy() == start,
              let file = rules.cleanupFile(from: start.isEmpty ? TranscriptCleanupRuleFile.builtInBytes() ?? Data() : start)
        else { return false }
        do {
            try StorageBoundary.shared.perform(.textExtraction) { _ in
                try file.write(to: TextMouthPaths.transcriptCleanupRulesFile, options: .atomic)
            }
            return true
        } catch {
            DiagnosticLog.event(.storage, "SYNC_RULES: the cleanup rules could not be written: \(error.localizedDescription)") // l10n: no (debug log text)
            return false
        }
    }
}
