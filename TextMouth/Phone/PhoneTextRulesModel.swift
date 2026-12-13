import Foundation
import TextMouthBase
import TextMouthParsers

// The decisions of the iPhone's Text screen (DR32), in plain types the Mac's
// test host can run: what the Settings row says, what a file picked for
// Import Rules… comes to, what Export Rules… hands the system's file exporter
// and says afterwards, and what Reset to Defaults does and announces. The
// rules themselves, their checks, their words, and their moves are the Mac's
// (`TextSubstitutionService`, `SubstitutionRule`, `SubstitutionsWording`,
// `LexiconFileActions`); `PhoneTextRulesView`, on iOS, only draws them.

/// The steps of the iPhone's Text screen that are the phone's alone.
@MainActor
enum PhoneTextRulesModel {
    // MARK: - The Row in Settings

    /// What the Text row of Settings says as its value: how many rules there
    /// are and how many are on, in the Mac's footer's words, such as
    /// "16 rules (15 enabled)".
    static func summary(of service: TextSubstitutionService) -> String {
        SubstitutionsSettingsView.ruleCountText(
            rules: service.rules.count,
            enabled: service.rules.filter(\.isEnabled).count
        )
    }

    // MARK: - A Rule's Row

    /// The name of the row's command that turns `rule` off or on: the Mac's
    /// menu's Disable or Enable.
    static func toggleTitle(for rule: SubstitutionRule) -> String {
        rule.isEnabled ? SubstitutionsWording.disableTitle : SubstitutionsWording.enableRuleTitle
    }

    /// Turns `rule` off or on in `service`.
    ///
    /// - Returns: What VoiceOver is told, since the command leaves focus on
    ///   the row and a changed value is not always read: the rule's name
    ///   and its new state, such as "Dr., Off". Nil when the list no longer
    ///   holds the rule, and nothing changed.
    static func toggle(_ rule: SubstitutionRule, in service: TextSubstitutionService) -> String? {
        service.toggleRule(id: rule.id)
        guard let now = service.rules.first(where: { $0.id == rule.id }) else { return nil }
        return SentenceWording.commaJoined([now.displayName, SubstitutionsWording.stateValue(isOn: now.isEnabled)])
    }

    // MARK: - Import Rules…

    /// Reads the bytes of a file picked in Files.
    typealias ReadPicked = @Sendable (URL) async throws -> Data

    /// What a file picked for Import Rules… comes to: its rules added to
    /// `service`, and the Mac's alert saying how many, or why not.
    ///
    /// - Parameters:
    ///   - result: What the system's file picker returned.
    ///   - service: The rules to add to.
    ///   - read: Reads the picked file's bytes: the phone's own way
    ///     (`readPicked`), unless a test passes another.
    /// - Returns: The alert to show; nil when nothing was picked, which says
    ///   nothing.
    static func importPicked(
        _ result: Result<[URL], Error>,
        into service: TextSubstitutionService,
        read: ReadPicked = PhoneTextRulesModel.readPicked
    ) async -> LexiconFileOutcome? {
        switch result {
        case .failure(let error):
            guard !isCancellation(error) else { return nil }
            // The picker itself failed, with no file to name: the system's own words, as Share Logs gives them.
            return LexiconFileOutcome(title: PronunciationLexiconWording.importFailedTitle, message: error.localizedDescription)
        case .success(let urls):
            guard let url = urls.first else { return nil }
            // Read off the main thread, then parsed and added here, where the rules live.
            let bytes: Result<Data, Error>
            do {
                bytes = .success(try await read(url))
            } catch {
                bytes = .failure(error)
            }
            return LexiconFileActions.importLexicon(named: url.lastPathComponent, into: service) {
                try PronunciationLexicon.parse(bytes.get())
            }
        }
    }

    /// The bytes of a lexicon file picked in Files, refused unread when it
    /// is larger than a lexicon may be (`PronunciationLexicon.byteLimit`).
    ///
    /// The file may be another app's or iCloud Drive's, so it is read with
    /// its security scope open, through a file coordinator, on a thread of
    /// its own, and given up after the app's limit for a coordinated call
    /// (`SyncFolderIO.coordinationLimit`), so a file that never arrives
    /// holds neither the main thread nor the Import button for good.
    nonisolated static func readPicked(_ url: URL) async throws -> Data {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        return try await SyncFolderIO.awaitDetached {
            try SyncFolderIO.coordinated(reading: url) { try PronunciationLexicon.bytes(of: $0) }
        }
    }

    // MARK: - Export Rules…

    /// What pressing Export Rules… starts.
    enum ExportStart: Equatable {
        /// The lexicon to hand the system's file exporter.
        case export(LexiconFileActions.PreparedExport)
        /// The alert to show instead: no rule can be written in a lexicon.
        case refused(LexiconFileOutcome)
    }

    /// What pressing Export Rules… starts for `service`'s rules: the file to
    /// hand the exporter, or, with no rule a lexicon can hold, the Mac's
    /// alert saying so, without asking where to save.
    static func startExport(from service: TextSubstitutionService) -> ExportStart {
        LexiconFileActions.preparedExport(from: service).map(ExportStart.export) ?? .refused(LexiconFileActions.nothingToExport)
    }

    /// What to tell the reader once the system's file exporter has ended
    /// with `result` for `export`: the Mac's alert with the saved file's
    /// name and the counts, or that it could not be saved, under the name
    /// the exporter offered. Nil for a cancel, which says nothing.
    static func exportFinished(
        _ result: Result<URL, Error>,
        of export: LexiconFileActions.PreparedExport
    ) -> LexiconFileOutcome? {
        switch InterfaceTextExportOutcome(result) {
        case .exported(let fileName):
            return export.outcome(fileName: fileName)
        case .cancelled:
            return nil
        case .failed:
            return LexiconFileActions.writeFailure(fileName: PronunciationLexiconWording.exportFileName)
        }
    }

    // MARK: - Reset to Defaults

    /// Replaces `service`'s rules with the defaults, as the Mac's Reset
    /// does.
    ///
    /// - Returns: What VoiceOver is told once the question has closed: how
    ///   many rules the list now holds (`summary(of:)`). Focus comes back to
    ///   the button, far from the list, so nothing else would say that the
    ///   rules changed.
    @discardableResult
    static func resetToDefaults(_ service: TextSubstitutionService) -> String {
        service.resetToDefaults()
        return summary(of: service)
    }

    // MARK: - Helpers

    /// Whether `error` is the person closing a picker without choosing.
    private static func isCancellation(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain && error.code == CocoaError.userCancelled.rawValue
    }
}
