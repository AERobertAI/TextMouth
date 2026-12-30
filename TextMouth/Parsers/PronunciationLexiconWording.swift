import Foundation
import TextMouthBase

/// What a pronunciation lexicon import or export says (FMT08): the
/// buttons' labels and hints, the alerts' titles, and their sentences. One
/// type holds them so a test pins every word; VoiceOver speaks all of them,
/// so none uses a file extension or an abbreviation read letter by letter
/// (the format is "a pronunciation lexicon file").
package enum PronunciationLexiconWording {
    // MARK: - The buttons

    /// The title of the Import button.
    package static var importButton: String {
        // Translators: Button in Settings, Text, Substitutions importing a lexicon.
        InterfaceText.line("pronunciationLexicon.importButton", "Import Rules…")
    }
    /// What VoiceOver reads for the Import button.
    package static var importLabel: String {
        // Translators: VoiceOver label of Import Rules button in Settings, Text, Substitutions.
        InterfaceText.line("pronunciationLexicon.importLabel", "Import rules from a pronunciation lexicon file")
    }
    /// The Import button's hint: what it takes and what it leaves.
    package static var importHint: String {
        // Translators: Hint of Import Rules button in Settings, Text, Substitutions.
        InterfaceText.line("pronunciationLexicon.importHint", "Adds the lexicon's entries after your rules; entries with only a phonetic spelling are set aside")
    }
    /// The title of the Export button.
    package static var exportButton: String {
        // Translators: Button in Settings, Text, Substitutions saving rules as a lexicon.
        InterfaceText.line("pronunciationLexicon.exportButton", "Export Rules…")
    }
    /// What VoiceOver reads for the Export button.
    package static var exportLabel: String {
        // Translators: VoiceOver label of Export Rules button in Settings, Text, Substitutions.
        InterfaceText.line("pronunciationLexicon.exportLabel", "Export rules as a pronunciation lexicon file")
    }
    /// The Export button's hint.
    package static var exportHint: String {
        // Translators: Hint of Export Rules button in Settings, Text, Substitutions.
        InterfaceText.line("pronunciationLexicon.exportHint", "Saves your plain text rules that are on; regular expression rules are left out")
    }
    /// The message of the Open panel Import chooses a file in.
    package static var importPanelMessage: String {
        // Translators: Message of the Open panel shown by Import Rules.
        InterfaceText.line("pronunciationLexicon.importPanelMessage", "Choose a pronunciation lexicon file to add as rules.")
    }
    /// The message of the Save panel Export names a file in.
    package static var exportPanelMessage: String {
        // Translators: Message of the Save panel that Export Rules shows.
        InterfaceText.line("pronunciationLexicon.exportPanelMessage", "Save your rules as a pronunciation lexicon file.")
    }
    /// The name the Save panel offers.
    package static let exportFileName = "Substitution Rules.pls" // l10n: no (file name offered by the Save panel, kept English like every file name TextMouth writes)

    // MARK: - Import

    /// The title of the alert after an import that added rules or found
    /// everything already there.
    package static var importedTitle: String {
        // Translators: Alert title after importing a pronunciation lexicon.
        InterfaceText.line("pronunciationLexicon.importedTitle", "Rules Imported")
    }
    /// The title of the alert after an import that could not read its file.
    package static var importFailedTitle: String {
        // Translators: Alert title when importing a pronunciation lexicon failed.
        InterfaceText.line("pronunciationLexicon.importFailedTitle", "Import Failed")
    }

    /// The sentence after an import: how many rules were added from the
    /// file, how many were already among the rules, and how many entries
    /// were set aside as phonetic only.
    ///
    /// "Added 3 rules from “names.pls”. 1 rule was already in your rules.
    /// 2 entries give only a phonetic spelling, which TextMouth cannot use,
    /// so they were set aside." A lexicon past the limit adds "7 entries were
    /// not read, because a lexicon adds at most 5000 rules at a time."
    package static func imported(fileName: String, added: Int, alreadyPresent: Int, setAside: Int, unread: Int = 0) -> String {
        var sentences = [
            added == 0
                // Translators: Sentence in lexicon import alert when nothing was added. %@: file name.
                ? InterfaceText.line("pronunciationLexicon.imported.noAdded", "No rules were added from “\(fileName)”.")
                // Translators: Sentence in lexicon import alert. %1$lld: added rule count. %2$@: file name.
                : InterfaceText.line("pronunciationLexicon.imported.added", "Added \(number: added) rules from “\(fileName)”.")
        ]
        if alreadyPresent > 0 {
            sentences.append(
                // Translators: Sentence in lexicon import alert. %lld: count of rules already present.
                InterfaceText.line("pronunciationLexicon.imported.already", "\(number: alreadyPresent) rules were already in your rules.")
            )
        }
        if setAside > 0 {
            sentences.append(
                // Translators: Sentence in lexicon import alert. %lld: count of phonetic-only entries.
                InterfaceText.line("pronunciationLexicon.imported.phonetic", "\(number: setAside) entries give only a phonetic spelling, so they were set aside.")
            )
        }
        if unread > 0 {
            // The limit is written grouped for the region ("5,000"), like every count of rules; it is
            // a fixed cap, always a plural count of rules, so the sentence's plural varies on `unread` only.
            let limit = PronunciationLexicon.ruleLimit.interfaceFormatted()
            sentences.append(
                // Translators: Sentence in lexicon import alert. %1$lld: unread entry count. %2$@: maximum rules per import (grouped, plural).
                InterfaceText.line("pronunciationLexicon.imported.because", "\(number: unread) entries were not read, because a lexicon adds at most \(limit) rules at a time.")
            )
        }
        return SentenceWording.joined(sentences)
    }

    /// Why a file could not be read as a lexicon.
    package static func importFailure(fileName: String, _ error: PronunciationLexicon.ReadError?) -> String {
        switch error {
        case .notXML?:
            // Translators: Alert when chosen lexicon file is invalid XML. %@: file name.
            return InterfaceText.line("pronunciationLexicon.importFailure.notXML", "“\(fileName)” is not a complete, valid XML file.")
        case .notALexicon?:
            // Translators: Alert when chosen XML file is not a pronunciation lexicon. %@: file name.
            return InterfaceText.line("pronunciationLexicon.importFailure.notALexicon", "“\(fileName)” is an XML file, but not a pronunciation lexicon.")
        case .declaresEntities?:
            // Translators: Alert when a pronunciation lexicon declares XML entities. %@: file name.
            return InterfaceText.line("pronunciationLexicon.declaresEntities", "“\(fileName)” uses XML entities of its own, which TextMouth does not read.")
        case .tooLarge?:
            // Translators: Alert when chosen pronunciation lexicon is too large. %@: file name.
            return InterfaceText.line("pronunciationLexicon.importFailure.tooLarge", "“\(fileName)” is too large to read.")
        case nil:
            // Translators: Alert when a pronunciation lexicon could not be read. %@: file name.
            return InterfaceText.line("pronunciationLexicon.importFailure.nil", "TextMouth could not read “\(fileName)”.")
        }
    }

    // MARK: - Export

    /// The title of the alert after rules were written.
    package static var exportedTitle: String {
        // Translators: Alert title after exporting rules as a pronunciation lexicon.
        InterfaceText.line("pronunciationLexicon.exportedTitle", "Rules Exported")
    }
    /// The title of the alert when no rule can be written, or the file could not be.
    package static var exportFailedTitle: String {
        // Translators: Alert title when exporting rules as a lexicon failed.
        InterfaceText.line("pronunciationLexicon.exportFailedTitle", "Export Failed")
    }

    /// The sentence after an export: how many rules were written, and how
    /// many were left out and why.
    ///
    /// "Exported 5 rules to “rules.pls”. 2 rules were left out, because a
    /// regular expression or a rule that is off cannot be written in a lexicon."
    package static func exported(fileName: String, written: Int, leftOut: Int) -> String {
        var sentences = [
            // Translators: Sentence in lexicon export alert. %1$lld: exported rule count. %2$@: file name.
            InterfaceText.line("pronunciationLexicon.exported.rules", "Exported \(number: written) rules to “\(fileName)”.")
        ]
        if leftOut > 0 {
            sentences.append(
                // Translators: Sentence in lexicon export alert. %lld: count of omitted rules.
                InterfaceText.line("pronunciationLexicon.exported.expressions", "\(number: leftOut) rules were left out: regular expressions and rules that are off cannot be written in a lexicon.")
            )
        }
        return SentenceWording.joined(sentences)
    }

    /// The sentence when no rule can be written at all.
    package static var nothingToExport: String {
        // Translators: Alert when Export Rules finds no exportable rules.
        InterfaceText.line("pronunciationLexicon.nothingToExport", "No rules to export: only plain text rules that are on can be written in a lexicon.")
    }

    /// The sentence when the file could not be saved.
    package static func exportWriteFailure(fileName: String) -> String {
        // Translators: Alert when saving a pronunciation lexicon failed. %@: file name.
        InterfaceText.line("pronunciationLexicon.exportWriteFailure", "TextMouth could not save “\(fileName)”.")
    }
}
