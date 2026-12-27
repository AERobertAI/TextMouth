import Foundation
import TextMouthBase
import TextMouthParsers

// The decisions of the iPhone's Text screen (DR32), in plain types the Mac's
// test host can run: what the Settings row says, what a file picked for
// Import Rules… comes to, what Export Rules… hands the system's file exporter
// and says afterwards, what Reset to Defaults does and announces, where
// VoiceOver goes when a rule is deleted, and when the words that follow a
// closed sheet or question are said. The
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

    // MARK: - Delete

    /// What deleting a rule leaves for VoiceOver.
    struct Deletion: Equatable {
        /// The rule whose row VoiceOver's focus goes to, since the row it was
        /// on is gone: the rule after the deleted one, else the one before
        /// it (the Mac's rule, as the bookmarks sheet follows it); nil when
        /// no rule is left, and focus goes to Add Rule.
        let focus: UUID?
        /// The Mac's words for the delete, such as "Dr. deleted", to say
        /// once focus has landed (`sayOnceFocusIsBack`).
        let words: [String]
    }

    /// Deletes `rule` from `service`, as the Mac's Delete does, keeping the
    /// Mac's announcement back instead of posting it: said as the row goes,
    /// VoiceOver's reading of the row it lands on would cut it off.
    ///
    /// - Returns: Where focus goes and what to say; nil when the list no
    ///   longer holds the rule, and nothing changed.
    static func delete(_ rule: SubstitutionRule, from service: TextSubstitutionService) -> Deletion? {
        let before = service.rules.map(\.id)
        guard before.contains(rule.id) else { return nil }
        let said = VoiceOverAnnouncer.collectingAnnouncements {
            SubstitutionsSettingsView.delete(rule, from: service)
        }
        let focus = PhoneListFocus.fallback(forGone: rule.id, oldRows: before, newRows: service.rules.map(\.id), otherwise: nil)
        return Deletion(focus: focus, words: said.map(\.message))
    }

    // MARK: - Words After Focus Returns

    /// Waits for what was over the screen to close, then runs its work.
    typealias WaitForClose = @MainActor (@escaping @MainActor () -> Void) -> Void

    /// Says `words`, as one announcement, once a sheet, a question, or a
    /// deleted row has gone and VoiceOver is back on a control of the
    /// screen: after the Mac's moment for a closing sheet
    /// (`VoiceOverAnnouncer.afterSheetCloses`), and queued behind VoiceOver's
    /// own speech (`PhoneAnnouncer.say`, iOS's low priority).
    ///
    /// On return, VoiceOver may land by itself or be asked back to the
    /// control. Words posted at the ordinary priority are "interruptible if
    /// a new speech utterance is started" (Apple's
    /// `UIAccessibilityConstants.h`), so that reading would cut them off;
    /// queued, they follow it. Unverified on a phone.
    ///
    /// - Parameters:
    ///   - words: What to say; nothing is said when all are empty.
    ///   - service: Supply for a count, to check it again before speaking.
    ///   - screen: Supply only for a confirmation, never for a removal or failure.
    ///   - wait: Waits for the close; a test's own runs its work at once.
    static func sayOnceFocusIsBack(
        _ words: [String],
        service: TextSubstitutionService? = nil,
        confirmingIn screen: SheetConfirmations? = nil,
        after wait: WaitForClose = { VoiceOverAnnouncer.afterSheetCloses($0) }
    ) {
        guard let sentence = PhoneAnnouncer.joined(words) else { return }
        let stillOpen = screen?.stillOpen
        // Counts can change while another result is being spoken. A
        // deletion, on the other hand, is a report of a completed action.
        wait {
            PhoneAnnouncer.sayResult(sentence) {
                guard stillOpen?() != false else { return false }
                guard let service else { return true }
                return summary(of: service) == sentence
            }
        }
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
        read: ReadPicked = { try await PhoneTextRulesModel.readPicked($0) }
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
    ///
    /// A file still in iCloud Drive is downloaded by the coordinated read
    /// itself: Apple's `NSFileCoordinator.h` says a read waits for "any
    /// downloading of contents" unless it asks for the metadata alone. So a
    /// file whose size on record is already over the limit is refused
    /// before that read, and never downloaded.
    ///
    /// - Parameters:
    ///   - url: The file picked.
    ///   - coordinate: Runs a body with the file coordinated for reading:
    ///     the app's (`SyncFolderIO.coordinated(reading:)`), unless a test
    ///     passes its own.
    nonisolated static func readPicked(
        _ url: URL,
        coordinating coordinate: @escaping CoordinatedRead = { try SyncFolderIO.coordinated(reading: $0, $1) }
    ) async throws -> Data {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        return try await SyncFolderIO.awaitDetached {
            guard !PronunciationLexicon.isKnownTooLarge(url) else { throw PronunciationLexicon.ReadError.tooLarge }
            return try coordinate(url) { try PronunciationLexicon.bytes(of: $0) }
        }
    }

    /// Runs a body with a file coordinated for reading, and gives back what
    /// the body read.
    typealias CoordinatedRead = @Sendable (URL, @escaping @Sendable (URL) throws -> Data) throws -> Data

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
