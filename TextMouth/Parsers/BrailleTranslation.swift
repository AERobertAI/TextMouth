import Foundation
import os
import TextMouthBase

/// The braille translation the parsers ask for (FMT21): print to braille and
/// back through liblouis, which only the app runs, in a helper on the Mac and
/// in its own process on the iPhone (`BrailleTranslator`). The braille readers
/// name this seam alone (FR76): the app's translator conforms to
/// `BrailleTranslating`, and `LaunchSeams.install()` installs it first thing
/// at launch (`install(_:)`). Until then every translation fails as a missing
/// helper does (`Failure.failed`), with a `BRAILLE_TRANSLATOR_MISSING` line in
/// the debug log, so a braille book read without the app, in a test or a tool,
/// is refused with the import's own sentence, and nothing traps.
package enum BrailleTranslation {
    // MARK: Direction

    /// Which way a translation goes. The raw values are the helper's own
    /// mode arguments.
    package enum Direction: String, Sendable {
        /// Print text to braille cells.
        case printToBraille = "forward"
        /// Braille cells to print text.
        case brailleToPrint = "back"
    }

    // MARK: Failures

    /// Why a translation could not be made; each sentence is read to the
    /// listener after the import's own ("Could not import “book.brf”.
    /// Reading its text failed: "), so none names the file.
    package enum Failure: LocalizedError, LogDescribing, Equatable {
        /// TextMouth has no braille table of this name.
        case unknownTable(String)
        /// The watchdog stopped the helper, or the iPhone's own limits the
        /// translation in the app, for this reason.
        case stopped(reason: StopReason)
        /// The helper could not translate: it is missing, could not start,
        /// failed, or wrote something other than one line for each piece.
        case failed
        /// One of this Mac's tables could not be checked before its use, for
        /// the reason `why` gives (`MacBrailleTableCheck`, review R7). The
        /// table is not refused: the next use checks it again.
        case uncheckedTable(String, why: String)
        /// A book was read with one of this Mac's tables under liblouis
        /// `then`, and the Mac's tables now have version `now` (nil when they
        /// name none): reading the book again could move its text, so it is
        /// refused (review R2, decision 8).
        case changedTable(String, then: String, now: String?)

        package var errorDescription: String? {
            switch self {
            // A table's name is liblouis's or macOS's own, and a liblouis
            // version is a version identifier: neither is translated.
            case let .unknownTable(name):
                // Translators: Why a braille translation was refused: no braille table has this name. %@ is the table's name as liblouis or macOS gives it.
                return InterfaceText.line("failure.unknownTable", "TextMouth has no braille table named \u{201C}\(name)\u{201D}.")
            case let .stopped(reason):
                // Translators: Why a braille translation ended: it ran too long, used too much memory, or wrote too much. %@ is the reason, a clause that follows "because", such as "it ran longer than 62 seconds".
                return InterfaceText.line("failure.stopped.translation", "TextMouth stopped the braille translation because \(reason.clause).")
            case .failed:
                // Translators: Why a braille translation failed, when no more is known.
                return InterfaceText.line("failure.failed", "TextMouth could not translate this braille.")
            case let .uncheckedTable(name, why):
                // Translators: Why a braille translation was refused: one of this Mac's braille tables could not be checked. %1$@ is the table's name as macOS gives it and %2$@ the reason, such as "the braille helper failed".
                return InterfaceText.line("failure.uncheckedTable", "TextMouth could not check this Mac's braille table \u{201C}\(name)\u{201D}: \(why). Try again.")
            #if os(iOS)
            case let .changedTable(name, then, now):
                // Translators: Why a book is not read with its braille table again on an iPhone: the table's liblouis version is not the one the book was read with. %1$@ is the table's name, %2$@ the liblouis version on this iPhone, and %3$@ the version the book was read with.
                return InterfaceText.line("failure.changedTable.phoneBraille", "The braille table \u{201C}\(name)\u{201D} on this iPhone is liblouis \(now ?? BrailleTableCatalog.bundledLiblouisVersion), not liblouis \(then) as when the book was read, so TextMouth keeps the book's text as it was.")
            #else
            case let .changedTable(name, then, now?):
                // Translators: Why a book is not read with its braille table again: the table changed. %1$@ is the table's name as macOS gives it, %2$@ the liblouis version the book was read with, and %3$@ the version now.
                return InterfaceText.line("failure.changedTable.brailleLiblouisSince", "This Mac's braille table \u{201C}\(name)\u{201D} changed from liblouis \(then) to \(now) since the book was read, so TextMouth keeps the book's text as it was.")
            case let .changedTable(name, then, nil):
                // Translators: Why a book is not read with its braille table again: the table may have changed. %1$@ is the table's name as macOS gives it and %2$@ the liblouis version the book was read with.
                return InterfaceText.line("failure.changedTable.brailleSinceLiblouis", "This Mac's braille table \u{201C}\(name)\u{201D} may have changed since liblouis \(then) read the book, so TextMouth keeps the book's text as it was.")
            #endif
            }
        }

        /// The failure in English for the debug log (FR34).
        package var logDescription: String {
            switch self {
            case let .unknownTable(name):
                return "TextMouth has no braille table named \u{201C}\(name)\u{201D}." // l10n: no (debug log)
            case let .stopped(reason):
                return "TextMouth stopped the braille translation because \(reason.words)." // l10n: no (debug log)
            case .failed:
                return "TextMouth could not translate this braille." // l10n: no (debug log)
            case let .uncheckedTable(name, why):
                return "TextMouth could not check the braille table \u{201C}\(name)\u{201D}: \(why)." // l10n: no (debug log)
            case let .changedTable(name, then, now):
                return "The book was read with the braille table \u{201C}\(name)\u{201D} of liblouis \(then), " // l10n: no (debug log)
                    + "and the table is now of \(now ?? "a version not known"), so the book keeps its text." // l10n: no (debug log)
            }
        }
    }

    // MARK: The Translator

    /// The app's translator, once installed (`install(_:)`); nil before.
    private static let installed = OSAllocatedUnfairLock<(any BrailleTranslating)?>(initialState: nil)

    /// Sets the translator every translation of the parsers goes through: the
    /// app's (`BrailleTranslator.ForParsers`), once, at launch
    /// (`LaunchSeams.install()`).
    package static func install(_ translator: any BrailleTranslating) {
        installed.withLockUnchecked { $0 = translator }
    }

    /// The translator installed now, or nil before the app installs one.
    package static var installedTranslator: (any BrailleTranslating)? {
        installed.withLockUnchecked { $0 }
    }

    /// The translation of each of `texts`, in order, with its emphasis, by the
    /// installed translator, which says how it is made
    /// (`BrailleTranslator.translate(_:table:direction:workingIn:)`).
    /// - Throws: what the translator throws: `Failure`, `ImportCancelled`, or
    ///   `CancellationError`. Before the app installs one, `Failure.failed`.
    package static func translate(
        _ texts: [EmphasizedText],
        table: String,
        direction: Direction,
        workingIn folder: URL
    ) throws -> [EmphasizedText] {
        try translate(texts, table: table, direction: direction, workingIn: folder, by: installedTranslator)
    }

    /// The translation of `texts` by `translator`; with none, the failure of
    /// a missing helper (`Failure.failed`), after one debug log line that
    /// names the direction and the table. The installed translator's way in,
    /// and a test's, which passes its own or none.
    package static func translate(
        _ texts: [EmphasizedText],
        table: String,
        direction: Direction,
        workingIn folder: URL,
        by translator: (any BrailleTranslating)?
    ) throws -> [EmphasizedText] {
        guard let translator else {
            DiagnosticLog.event(.import, "BRAILLE_TRANSLATOR_MISSING: \(direction.rawValue) \(table): no braille translator is installed")
            throw Failure.failed
        }
        return try translator.translate(texts, table: table, direction: direction, workingIn: folder)
    }

    /// The translation of each of `texts`, in order, without emphasis: the
    /// words alone, for the readers that need nothing else.
    package static func translate(
        _ texts: [String],
        table: String,
        direction: Direction,
        workingIn folder: URL
    ) throws -> [String] {
        try translate(texts.map { EmphasizedText($0) }, table: table, direction: direction, workingIn: folder).map(\.text)
    }
}

/// What translates braille for the parsers: the app's translator
/// (`BrailleTranslator.ForParsers`), installed at launch
/// (`BrailleTranslation.install(_:)`).
package protocol BrailleTranslating: Sendable {
    /// The translation of each of `texts`, in order, with its emphasis.
    func translate(
        _ texts: [EmphasizedText],
        table: String,
        direction: BrailleTranslation.Direction,
        workingIn folder: URL
    ) throws -> [EmphasizedText]
}
