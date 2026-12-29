import Foundation
import TextMouthBase

/// What the Interface Language group of Settings says about the person's own interface lines (FR39), on the Mac (the top of
/// the Miscellaneous tab) and on the iPhone (its Language section), in one place so that the words on screen, VoiceOver, and
/// a braille display agree and tests can pin them.
///
/// The sentences are short, with the reason last, so that a list of them reads well one at a time.
enum InterfaceTextOverridesWording {
    // MARK: - Counts

    /// How many of the person's own lines are in use.
    static func inUse(_ count: Int) -> String {
        // Translators: Line in Interface Language settings (interface_text.json). %lld: active user-line count.
        InterfaceText.line("interfaceTextFile.inUse", "Your own lines in use: \(number: count)")
    }

    /// How many of the person's own lines are ignored.
    static func ignored(_ count: Int) -> String {
        // Translators: Line in Interface Language settings (interface_text.json). %lld: ignored user-line count.
        InterfaceText.line("interfaceTextFile.ignored", "Your own lines ignored: \(number: count)")
    }

    // MARK: - The lists

    /// One ignored line: its ID, its language, and the reason last.
    static func ignoredLine(id: String, language: String, reason: String) -> String {
        // Translators: Ignored-line row under Interface Language. First %@: line ID (common.sleepTimer); second: language; third: reason sentence. Keep reason last.
        InterfaceText.line("interfaceTextFile.ignoredLine", "Ignored line \(id) in \(language). \(reason)")
    }

    /// A line in use whose English has changed since the person wrote it.
    static func outdatedLine(id: String, language: String) -> String {
        // Translators: Row under Interface Language for changed English. First %@: line ID (common.sleepTimer); second: language name.
        InterfaceText.line("interfaceTextFile.outdatedLine", "Check line \(id) in \(language). Its English has changed since you wrote it, and your line still applies.")
    }

    /// The whole file has a problem.
    static func fileProblemLine(reason: String) -> String {
        // Translators: Line under Interface Language for a whole-file error. %@: reason sentence.
        InterfaceText.line("interfaceTextFile.fileProblem", "Problem with your file of own lines. \(reason)")
    }

    /// The list stopped short: how many more ignored lines there are.
    static func moreIgnored(_ count: Int) -> String {
        // Translators: Last line of long ignored-lines list under Interface Language. %lld: additional ignored lines.
        InterfaceText.line("interfaceTextFile.moreIgnored", "And \(number: count) more ignored lines. The debug log lists each one.")
    }

    /// The list of lines whose English changed stopped short: how many more there are.
    static func moreOutdated(_ count: Int) -> String {
        // Translators: Last line of long outdated-lines list under Interface Language. %lld: additional lines to check.
        InterfaceText.line("interfaceTextFile.moreOutdated", "And \(number: count) more lines to check, whose English has changed. They are in your file.")
    }

    // MARK: - Reasons

    /// The reason a line is ignored, as a sentence.
    static func reason(_ reason: InterfaceTextIgnoredReason) -> String {
        switch reason {
        case .unknownLanguage:
            // Translators: Reason a user interface line is ignored.
            return InterfaceText.line("interfaceTextFile.reason.unknownLanguage", "TextMouth does not have that language.")
        case .unknownID:
            // Translators: Reason a user interface line is ignored.
            return InterfaceText.line("interfaceTextFile.reason.unknownID", "TextMouth has no line with that ID.")
        case .noEnglish:
            // Translators: Reason a user interface line is ignored.
            return InterfaceText.line("interfaceTextFile.reason.noEnglish", "TextMouth has no English for it to be compared with.")
        case .notALine:
            // Translators: Reason a user interface line is ignored: invalid entry format.
            return InterfaceText.line("interfaceTextFile.reason.notALine", "It is not a text or a set of plural forms.")
        case .noText:
            // Translators: Reason a user interface line is ignored: neither text nor plural forms.
            return InterfaceText.line("interfaceTextFile.reason.noText", "It has no text.")
        case .bothTextAndPlural:
            // Translators: Reason a user interface line is ignored.
            return InterfaceText.line("interfaceTextFile.reason.bothTextAndPlural", "It has both a text and plural forms.")
        case .textForPluralLine:
            // Translators: Reason a user interface line is ignored.
            return InterfaceText.line("interfaceTextFile.reason.textForPluralLine", "That line needs plural forms, not one text.")
        case .pluralForPlainLine:
            // Translators: Reason a user interface line is ignored.
            return InterfaceText.line("interfaceTextFile.reason.pluralForPlainLine", "That line takes one text, not plural forms.")
        case .unsupportedSpecifier:
            // Translators: Reason a user interface line is ignored: disallowed percent form (allowed: %@, %lld, %1$@, %1$lld, %%).
            return InterfaceText.line("interfaceTextFile.reason.unsupportedSpecifier", "It has a percent sign that is not an allowed placeholder.")
        case .mixedPlaceholders:
            // Translators: Reason a user interface line is ignored: mixes numbered (%1$@) and unnumbered (%@) placeholders.
            return InterfaceText.line("interfaceTextFile.reason.mixedPlaceholders", "It mixes numbered and unnumbered placeholders.")
        case .placeholdersDiffer:
            // Translators: Reason a user interface line is ignored: placeholders (%@, %lld) differ in count or kind.
            return InterfaceText.line("interfaceTextFile.reason.placeholdersDiffer", "Its placeholders differ from the English line's.")
        case .percentSignsDiffer:
            // Translators: Reason a user interface line is ignored: wrong count of %% (escaped percent sign).
            return InterfaceText.line("interfaceTextFile.reason.percentSignsDiffer", "Its doubled percent signs differ in number from the English line's.")
        case .wrongPluralForms:
            // Translators: Reason a user interface line is ignored.
            return InterfaceText.line("interfaceTextFile.reason.wrongPluralForms", "Its plural forms are not the ones this language uses.")
        case .emptyForm:
            // Translators: Reason a user interface line is ignored.
            return InterfaceText.line("interfaceTextFile.reason.emptyForm", "One of its texts is empty.")
        case .controlCharacter:
            // Translators: Reason a user interface line is ignored: invisible control character (not line break or tab).
            return InterfaceText.line("interfaceTextFile.reason.controlCharacter", "One of its texts has a control character.")
        case .shadowed:
            // Translators: Reason a user interface line is ignored: shadowed by another language key (such as pt and pt-BR).
            return InterfaceText.line("interfaceTextFile.reason.shadowed", "Another key in the file names the same language and has this line, and that one is used.")
        }
    }

    /// The reason a whole file is ignored, as a sentence.
    static func reason(_ problem: InterfaceTextFileProblem) -> String {
        switch problem {
        case .notJSON:
            // Translators: Whole-file error for user interface lines: invalid JSON.
            return InterfaceText.line("interfaceTextFile.problem.notJSON", "The file is not valid JSON.")
        case .notThisShape:
            // Translators: Whole-file error for user interface lines: wrong file structure.
            return InterfaceText.line("interfaceTextFile.problem.notThisShape", "The file is not a set of languages, each with its lines.")
        case .unknownVersion:
            // Translators: Whole-file error for user interface lines: unsupported version.
            return InterfaceText.line("interfaceTextFile.problem.unknownVersion", "The file's version is not one TextMouth reads.")
        case .tooLarge:
            // Translators: Whole-file error for user interface lines: file exceeds size limit.
            return InterfaceText.line("interfaceTextFile.problem.tooLarge", "The file is too large.")
        case .unreadable:
            // Translators: Whole-file error for user interface lines: file unreadable.
            return InterfaceText.line("interfaceTextFile.problem.unreadable", "The file could not be read, so the lines in use stay.")
        case .notARegularFile:
            // Translators: Whole-file error for user interface lines: path is not a file (such as a folder).
            return InterfaceText.line("interfaceTextFile.problem.notAFile", "The file's name holds something that is not a file, so the lines in use stay.")
        }
    }

    // MARK: - Commands

    /// The Mac's Edit Interface Text… button.
    static var editTitle: String {
        // Translators: Mac Settings button under Interface Language: opens user's interface text file.
        InterfaceText.line("interfaceTextFile.editTitle", "Edit Interface Text…")
    }

    /// The Mac's Edit Interface Text… hint.
    static var editHint: String {
        // Translators: VoiceOver hint of Mac Edit Interface Text button (opens interface_text.json).
        InterfaceText.line("interfaceTextFile.editHint", "Opens the file of your own lines in your editor. If it has none for this language, it first fills in every line as it reads now.")
    }

    /// The Export Interface Text… button, on both apps.
    static var exportTitle: String {
        // Translators: Settings button under Interface Language: exports all current interface lines.
        InterfaceText.line("interfaceTextFile.exportTitle", "Export Interface Text…")
    }

    /// The Export Interface Text… hint.
    static var exportHint: String {
        // Translators: VoiceOver hint of Export Interface Text button; user-edited lines are marked.
        InterfaceText.line("interfaceTextFile.exportHint", "Saves every line of the interface language as it reads now, with your own lines marked, to a file you choose.")
    }

    /// Why Edit could not make the file.
    static var editFailed: String {
        // Translators: VoiceOver announcement when Edit Interface Text fails to create or open user file.
        InterfaceText.line("interfaceTextFile.editFailed", "The file of your own lines could not be made.")
    }

    /// Edit made or found the file, but the editor could not open it.
    static var editOpenFailed: String {
        // Translators: VoiceOver announcement when Edit Interface Text cannot open user file in editor.
        InterfaceText.line("interfaceTextFile.editOpenFailed", "The file of your own lines could not be opened.")
    }

    /// Edit left a file of a version it does not know as it is.
    static var editVersionUnknown: String {
        // Translators: VoiceOver announcement: user interface-text file has unknown version; opened unchanged.
        InterfaceText.line("interfaceTextFile.editVersionUnknown", "The file's version is not one TextMouth knows, so it was left as it is.")
    }

    /// Why Export could not write the file.
    static var exportFailed: String {
        // Translators: VoiceOver announcement when Export Interface Text fails to write file.
        InterfaceText.line("interfaceTextFile.exportFailed", "The interface text could not be exported.")
    }

    /// Export wrote its file.
    static func exported(fileName: String) -> String {
        // Translators: VoiceOver announcement after Export Interface Text saves. %@: file name.
        InterfaceText.line("interfaceTextFile.exported", "Exported the interface text to \(fileName).")
    }
}

/// What the group says now, from what reading the person's file came to: the two counts, then the sentences, one for each
/// problem, which the Mac and the iPhone each draw in their own rows.
struct InterfaceTextOverridesSummary: Equatable {
    /// The most ignored lines listed; the counts stay exact, and the debug log lists each one.
    static let largestList = 50

    /// "Your own lines in use: 3".
    let inUse: String
    /// "Your own lines ignored: 1".
    let ignored: String
    /// A sentence for the file's problem if it has one, each ignored line, a line saying how many more there are when the
    /// list is cut, and each line in use whose English has changed; empty when there is nothing to say.
    let details: [String]

    /// The summary of `outcome`, naming each language by `languageName` (its name in the interface language).
    init(_ outcome: InterfaceTextOverridesOutcome, languageName: (String) -> String = { code in
        InterfaceLanguagePicker.name(of: code, in: InterfaceLanguage.current.language)
    }) {
        inUse = InterfaceTextOverridesWording.inUse(outcome.inUse.count)
        ignored = InterfaceTextOverridesWording.ignored(outcome.ignored.count)
        var sentences: [String] = []
        if let problem = outcome.fileProblem {
            sentences.append(InterfaceTextOverridesWording.fileProblemLine(reason: InterfaceTextOverridesWording.reason(problem)))
        }
        for line in outcome.ignored.prefix(Self.largestList) {
            sentences.append(InterfaceTextOverridesWording.ignoredLine(
                id: line.key.id,
                language: languageName(line.key.language),
                reason: InterfaceTextOverridesWording.reason(line.reason)
            ))
        }
        if outcome.ignored.count > Self.largestList {
            sentences.append(InterfaceTextOverridesWording.moreIgnored(outcome.ignored.count - Self.largestList))
        }
        for key in outcome.outdatedEnglish.prefix(Self.largestList) {
            sentences.append(InterfaceTextOverridesWording.outdatedLine(id: key.id, language: languageName(key.language)))
        }
        if outcome.outdatedEnglish.count > Self.largestList {
            sentences.append(InterfaceTextOverridesWording.moreOutdated(outcome.outdatedEnglish.count - Self.largestList))
        }
        details = sentences
    }
}

/// How an Export Interface Text… ended on the iPhone, from what the system's file exporter reported (FR39): the file was
/// saved, the person cancelled (which says nothing), or it failed.
enum InterfaceTextExportOutcome: Equatable {
    /// The file was saved; its name.
    case exported(fileName: String)
    /// The person closed the exporter without saving.
    case cancelled
    /// The export failed; the system's error as the debug log may hold it (its domain and code, never a path).
    case failed(reason: String)

    /// The outcome of the exporter's result.
    init(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            self = .exported(fileName: url.lastPathComponent)
        case .failure(let error):
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.userCancelled.rawValue {
                self = .cancelled
            } else {
                self = .failed(reason: nsError.logSummary)
            }
        }
    }
}
