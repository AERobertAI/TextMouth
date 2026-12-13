import Foundation
import TextMouthParsers
import UniformTypeIdentifiers

/// What an import of a pronunciation lexicon did to the rules (FMT08).
struct LexiconImportReport: Equatable {
    /// How many new rules were added.
    var added = 0
    /// How many of the lexicon's rules were already among the rules.
    var alreadyPresent = 0
    /// How many lexemes were set aside, having phonemes but no alias.
    var setAside = 0
    /// How many lexemes were not read, the lexicon being past the most
    /// rules one import adds (`PronunciationLexicon.ruleLimit`).
    var unread = 0
}

extension TextSubstitutionService {
    /// Adds the rules a lexicon's alias entries make after the existing
    /// rules, saving once. A rule is skipped as already present when a plain
    /// text rule with the same pattern (in any capitals) and the same
    /// replacement exists. Nothing changes, and nothing is saved, when no
    /// rule is added.
    @discardableResult
    func importLexicon(_ lexicon: PronunciationLexicon) -> LexiconImportReport {
        var report = LexiconImportReport(setAside: lexicon.setAsideCount, unread: lexicon.unreadCount)
        // Each existing plain rule as "pattern, replacement", so a lexicon
        // that repeats a rule adds nothing the second time it is imported.
        func key(_ rule: SubstitutionRule) -> String { rule.pattern.lowercased() + "\u{0}" + rule.replacement }
        var known = Set(rules.filter { !$0.isRegex }.map(key))
        var added: [SubstitutionRule] = []
        for rule in lexicon.substitutionRules {
            if known.insert(key(rule)).inserted {
                added.append(rule)
            } else {
                report.alreadyPresent += 1
            }
        }
        report.added = added.count
        guard !added.isEmpty else { return report }
        rules.append(contentsOf: added)
        saveRules()
        return report
    }

    /// The rules as a lexicon, with a count of those left out.
    func exportedLexicon() -> PronunciationLexicon.Export {
        PronunciationLexicon.export(rules)
    }
}

/// What a lexicon import or export tells the reader: an alert's title and
/// its sentence. VoiceOver reads the alert as it appears.
struct LexiconFileOutcome: Equatable {
    var title: String
    var message: String
}

/// The file side of lexicon import and export, apart from the panels that
/// choose the file, so a test can run it on a file of its own.
enum LexiconFileActions {
    /// The file types of a pronunciation lexicon, for the panel or picker
    /// that chooses one: its own extension first, then any XML file, as
    /// lexicons are often saved as .xml.
    static var fileTypes: [UTType] {
        [UTType(filenameExtension: "pls"), .xml].compactMap { $0 }
    }

    /// Reads the lexicon at `url` and adds its rules to `service`.
    /// - Returns: What to tell the reader: the rules added, or why the file
    ///   could not be read (the rules are untouched then).
    @MainActor
    static func importLexicon(at url: URL, into service: TextSubstitutionService) -> LexiconFileOutcome {
        importLexicon(named: url.lastPathComponent, into: service) { try PronunciationLexicon.read(from: url) }
    }

    /// Adds to `service` the rules of the lexicon that `read` gives, which
    /// came from the file named `name`: the Mac reads the file where it is,
    /// and the iPhone hands over the bytes it read off the main thread.
    /// - Returns: What to tell the reader: the rules added, or why `read`
    ///   failed (the rules are untouched then).
    @MainActor
    static func importLexicon(
        named name: String,
        into service: TextSubstitutionService,
        reading read: () throws -> PronunciationLexicon
    ) -> LexiconFileOutcome {
        do {
            let lexicon = try read()
            let report = service.importLexicon(lexicon)
            return LexiconFileOutcome(
                title: PronunciationLexiconWording.importedTitle,
                message: PronunciationLexiconWording.imported(
                    fileName: name,
                    added: report.added,
                    alreadyPresent: report.alreadyPresent,
                    setAside: report.setAside,
                    unread: report.unread
                )
            )
        } catch {
            return LexiconFileOutcome(
                title: PronunciationLexiconWording.importFailedTitle,
                message: PronunciationLexiconWording.importFailure(
                    fileName: name,
                    error as? PronunciationLexicon.ReadError
                )
            )
        }
    }

    /// Writes `service`'s rules to `url` as a lexicon. Nothing is written
    /// when no rule can be.
    /// - Returns: What to tell the reader.
    @MainActor
    static func exportLexicon(from service: TextSubstitutionService, to url: URL) -> LexiconFileOutcome {
        guard let export = preparedExport(from: service) else { return nothingToExport }
        let name = url.lastPathComponent
        do {
            try export.data.write(to: url, options: .atomic)
        } catch {
            return writeFailure(fileName: name)
        }
        return export.outcome(fileName: name)
    }

    /// A lexicon ready to be written: its bytes, and the counts its alert
    /// gives. The Mac writes the bytes itself; the iPhone hands them to the
    /// system's file exporter, and words the alert once that has saved them.
    struct PreparedExport: Equatable {
        /// The lexicon's XML.
        let data: Data
        /// How many rules it holds.
        let written: Int
        /// How many rules were left out of it.
        let leftOut: Int

        /// What to tell the reader once the bytes are in the file named
        /// `fileName`.
        func outcome(fileName: String) -> LexiconFileOutcome {
            LexiconFileOutcome(
                title: PronunciationLexiconWording.exportedTitle,
                message: PronunciationLexiconWording.exported(fileName: fileName, written: written, leftOut: leftOut)
            )
        }
    }

    /// `service`'s rules as a lexicon ready to be written, or nil when no
    /// rule can be written in one (`nothingToExport` says so).
    @MainActor
    static func preparedExport(from service: TextSubstitutionService) -> PreparedExport? {
        let export = service.exportedLexicon()
        guard export.written > 0 else { return nil }
        return PreparedExport(data: export.lexicon.xmlData(), written: export.written, leftOut: export.leftOut)
    }

    /// What Export Rules… tells the reader when no rule can be written.
    static var nothingToExport: LexiconFileOutcome {
        LexiconFileOutcome(
            title: PronunciationLexiconWording.exportFailedTitle,
            message: PronunciationLexiconWording.nothingToExport
        )
    }

    /// What Export Rules… tells the reader when the file named `fileName`
    /// could not be saved.
    static func writeFailure(fileName: String) -> LexiconFileOutcome {
        LexiconFileOutcome(
            title: PronunciationLexiconWording.exportFailedTitle,
            message: PronunciationLexiconWording.exportWriteFailure(fileName: fileName)
        )
    }
}
