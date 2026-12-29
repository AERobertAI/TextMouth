import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Naming a Talking Book's Chapters (FMT63)

extension FileImportService {

    /// What hears a talking book's audio to name its chapters while it is
    /// imported: the system's recognizer, on the Mac and on the iPhone alike
    /// (D4). Where the device has no recognizer, or no model for the book's
    /// language, it names nothing and the import log says why.
    static var systemChapterNames: any ChapterNameTranscriber {
        SystemChapterNameTranscriber()
    }

    /// Names the chapters of the talking book whose manifest is at
    /// `manifestURL`, as the import's own step (`ImportStep.namingChapters`),
    /// once the book's audio is converted, and returns how that went: the
    /// manifest has its generic chapter names replaced by the names
    /// `transcriber` hears in the audio in `audioDirectory` (`ChapterNaming`).
    /// A nil `transcriber` names nothing, and so does a book with no generic
    /// name, no language, or no installed model for its language, all of
    /// which return nil.
    ///
    /// The reader's Cancel (`ImportCancellation`) during the step stops the
    /// naming alone, and so does the iPhone app's leaving the screen
    /// (`ChapterNamingStop`): the manifest keeps the book's own names, the
    /// book goes on to be imported, and the report says what stopped it.
    /// - Parameters:
    ///   - language: the book's `dc:language`.
    ///   - run: the import under way, which the step is begun on.
    ///   - package: the staged package, which the step works on.
    /// - Throws: what the import's step observer throws as the step begins,
    ///   or the manifest's file cannot be read or written.
    static func nameChapters(
        manifestAt manifestURL: URL,
        language: String,
        audioDirectory: URL,
        by transcriber: (any ChapterNameTranscriber)?,
        run: inout ImportRun,
        in package: URL
    ) throws -> ChapterNamingReport? {
        guard let transcriber else { return nil }
        var manifest = try AudioManifest.decoded(from: Data(contentsOf: manifestURL))
        let stop = ChapterNamingStop()
        let report = try stop.watching(ImportCancellation.current) {
            try ChapterNaming.name(
                &manifest,
                language: language,
                audioDirectory: audioDirectory,
                by: transcriber,
                stoppedBy: stop,
                progress: { done, total in try run.begin(.namingChapters(done: done, of: total), in: package) }
            )
        }
        if let report {
            if report.named > 0 {
                try StoredJSON.encoder([.prettyPrinted, .sortedKeys]).encode(manifest).write(to: manifestURL)
            }
            DiagnosticLog.event(.import, "CHAPTER_NAMING: named \(report.named) of \(report.heard) stopped=\(report.stopped.map { "\($0)" } ?? "no")") // l10n: no (debug log)
        }
        return report
    }

    /// Runs `rest`, the rest of the import of a book whose chapters were
    /// named as `naming` says, and returns what it returns. A Cancel pressed
    /// during the naming stopped only the naming, and the book is kept, as
    /// the overlay's "Cancelling after this book" says: so `rest` runs as if
    /// Cancel had not been pressed, and a conversion of the book's audio
    /// goes on to the end.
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
