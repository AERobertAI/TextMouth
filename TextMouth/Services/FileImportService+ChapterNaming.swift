import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Naming a Talking Book's Chapters (FMT63)

extension FileImportService {

    /// What hears a talking book's audio to name its chapters while it is
    /// imported: the Mac's recognizer. The iPhone names none, whatever it
    /// imports, until naming is timed there (FMT63, D4): its imports keep the
    /// names their books give.
    static var systemChapterNames: (any ChapterNameTranscriber)? {
        #if os(macOS)
        SystemChapterNameTranscriber()
        #else
        nil
        #endif
    }

    /// Names the chapters of the talking book `conversion` made, as the
    /// import's own step (`ImportStep.namingChapters`), once the book's audio
    /// is converted, and returns how that went: the converted manifest has its
    /// generic chapter names replaced by the names `transcriber` hears in the
    /// audio in `audioDirectory` (`ChapterNaming`). A nil `transcriber`
    /// names nothing, and so does a book with no generic name, no language,
    /// or no installed model for its language, all of which return nil.
    ///
    /// The reader's Cancel (`ImportCancellation`) during the step stops the
    /// naming alone: the manifest keeps the book's own names, the book goes on
    /// to be imported, and the report says it was cancelled.
    /// - Parameters:
    ///   - run: the import under way, which the step is begun on.
    ///   - package: the staged package, which the step works on.
    /// - Throws: what the import's step observer throws as the step begins.
    static func nameChapters(
        of conversion: inout DAISYAudioConversion,
        audioDirectory: URL,
        by transcriber: (any ChapterNameTranscriber)?,
        run: inout ImportRun,
        in package: URL
    ) throws -> ChapterNamingReport? {
        guard let transcriber else { return nil }
        let report = try ChapterNaming.name(
            &conversion.manifest,
            language: conversion.language,
            audioDirectory: audioDirectory,
            by: transcriber,
            isCancelled: { ImportCancellation.current?.isCancelled ?? false },
            progress: { done, total in try run.begin(.namingChapters(done: done, of: total), in: package) }
        )
        if let report {
            DiagnosticLog.event(.import, "CHAPTER_NAMING: named \(report.named) of \(report.heard) cancelled=\(report.wasCancelled)") // l10n: no (debug log)
        }
        return report
    }

    /// Runs `rest`, the rest of the import of a book whose chapters were
    /// named as `naming` says, and returns what it returns. A Cancel pressed
    /// during the naming stopped only the naming, and the book is kept, as
    /// the overlay's "Cancelling after this book" says: so `rest` runs as if
    /// Cancel had not been pressed, and a conversion of the book's audio
    /// (`convertTracks`, which reads the same Cancel) goes on to the end.
    /// The books after it in the batch still read the Cancel, and are not
    /// imported.
    static func finishingImport<Outcome>(
        afterNaming naming: ChapterNamingReport?,
        _ rest: () throws -> Outcome
    ) rethrows -> Outcome {
        guard naming?.wasCancelled == true else { return try rest() }
        return try ImportCancellation.$current.withValue(nil, operation: rest)
    }
}
