import CoreGraphics
import Foundation
import TextMouthBase
import TextMouthParsers

/// Describes a book's pictures: for each one, the facts found in it
/// (`PictureEvidenceReader`), the language model's sentence where the
/// device has a model (`PictureSentenceWriter`), held to those facts
/// (`PictureEvidenceCheck`), and TextMouth's own words for everything else
/// (`PictureDescriptionText`).
///
/// Everything runs on the device. It describes only on request, never at
/// import: the sentence takes seconds a picture. It is a value whose parts
/// tests replace, so no test runs Vision or a model through it.
struct PictureDescriber: Sendable {
    /// Finds the facts in a picture.
    var evidenceReader: any PictureEvidenceReader = VisionPictureEvidenceReader()
    /// Writes the sentence, or nil to describe from the facts alone.
    var sentenceWriter: (any PictureSentenceWriter)? = SystemPictureSentenceWriter()
    /// The interface language, as a BCP 47 tag: the language of the
    /// template's words, and of the sentence when the model writes it.
    var language: String
    /// The user's own instructions to the model, already validated.
    var userInstructions: String
    /// The operating system, as each description records it.
    var system: String = PictureDescriber.systemName
    /// The time, as each description records it.
    var now: @Sendable () -> Date = { Date() }
    /// The most pictures one run describes: `maximumPicturesPerRun`,
    /// unless a test states a smaller limit.
    var picturesPerRun = PictureDescriber.maximumPicturesPerRun

    /// The most pictures one run describes: a book with more is described
    /// in several runs, each of which the user asks for, so no run goes on
    /// for hours on a battery.
    static let maximumPicturesPerRun = 1_000

    /// The shortest side, in pixels, of a picture worth describing. A
    /// smaller one is a rule, a bullet, or a spacer, which reads as nothing
    /// today and goes on doing so.
    static let smallestDescribedSide = 32

    /// At most four MiB of opaque pixels beside the model. Vision reads
    /// the larger page first so it can still find small lettering.
    static let maximumCaptionSide = 1_024

    /// The operating system's name and version, as "macOS 26.3.1".
    static var systemName: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        let name = "macOS" // l10n: no (a record's field)
        #else
        let name = "iOS" // l10n: no (a record's field)
        #endif
        return "\(name) \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// The describer the app uses now: the interface language in use, and
    /// the user's instructions as `preferences` hold them.
    static func current(preferences: UserDefaults) -> PictureDescriber {
        PictureDescriber(
            language: InterfaceLanguage.current.language,
            userInstructions: PicturePreferences.instructions.read(from: preferences)
        )
    }

    // MARK: A Book's Pictures

    /// What describing a book's pictures gave.
    struct Outcome: Equatable, Sendable {
        /// The record to write: `existing`'s descriptions of pictures the
        /// book still holds, with the new ones.
        var record: PictureDescriptionRecord
        /// How many pictures were described in this run.
        var describedCount: Int
        /// How many pictures were left for another run: past the limit, not
        /// reached before the run was cancelled, or not read because text
        /// recognition stopped (B252).
        var leftCount: Int
        /// Whether the run was cancelled before it reached every picture.
        var wasCancelled: Bool
        /// Set when text recognition stopped working during the run (B252).
        var recognitionStop: TextRecognitionStop?
    }

    /// Describes the pictures at `places`, a book's pictures that have no
    /// alternative text, beside the descriptions it already has.
    ///
    /// A picture already described is left as it is, whether the computer
    /// described it or the user changed its words; a description of a
    /// picture the book no longer holds is dropped, since it has no place
    /// to be read at. A picture that cannot be loaded or decoded, or is too
    /// small to be more than decoration, gets no description and reads as
    /// nothing. Cancelling the task stops the run after the picture in
    /// hand; what was described until then is kept. So it is when the
    /// system's text recognition stops working (B252,
    /// `TextRecognitionStops`): the pictures it wasn't read on wait for
    /// another run.
    ///
    /// Only the picture in hand is in memory: `load` is asked for each
    /// picture's bytes as its turn comes, and they are let go before the
    /// next is asked for, so a book with more pictures than the device has
    /// memory for is described all the same.
    /// - Parameters:
    ///   - load: Gives the picture at a place, with its bytes, or nil when
    ///     it can no longer be read there.
    ///   - progress: Told, before each picture is described, how many are
    ///     done and how many this run describes.
    /// - Throws: `PDFTextRecognitionError.unavailable` when recognition
    ///   cannot run on this device at all; nothing is described then.
    func describing(
        _ places: [BookPicturePlace],
        beside existing: PictureDescriptionRecord?,
        loadingEach load: (BookPicturePlace) -> BookPicture?,
        progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> Outcome {
        var record = (existing ?? PictureDescriptionRecord()).keeping(digests: Set(places.map(\.digest)))
        record.app = .current
        // The digests already described, as a set: asking the record for
        // each picture would read its whole list each time.
        let alreadyDescribed = Set(record.pictures.map(\.digest))
        let waiting = places.filter { !alreadyDescribed.contains($0.digest) }
        let batch = waiting.prefix(max(0, picturesPerRun))
        var described = 0
        var reached = 0
        var unread = 0
        var stops = TextRecognitionStops()
        for place in batch {
            guard !Task.isCancelled, !stops.isSettled else { break }
            progress(reached, batch.count)
            do {
                if let picture = load(place), let description = try await description(of: picture) {
                    // A waiting picture has no description, and each place
                    // names another picture, so this one is new to the record.
                    record.pictures.append(description)
                    described += 1
                    if description.evidence?.textLines.isEmpty == false { stops.wordsWereRead() }
                }
            } catch where PDFTextRecognitionError.isStop(error) {
                stops.pageFailed()
                unread += 1
            }
            reached += 1
        }
        return Outcome(
            record: record, describedCount: described, leftCount: waiting.count - reached + unread,
            wasCancelled: !stops.isSettled && reached < batch.count, recognitionStop: stops.stop
        )
    }

    // MARK: One Picture

    /// The description of `picture`, or nil when it is no picture
    /// TextMouth decodes, is too small to describe, or could not be read.
    /// - Throws: `PDFTextRecognitionError.unavailable` when recognition
    ///   cannot run on this device at all, `.stopped` when it stopped
    ///   working in this run of the app.
    func description(of picture: BookPicture) async throws -> PictureDescription? {
        guard let (evidence, image) = try await read(picture.bytes) else { return nil }
        let written = await sentence(for: evidence, image: image)
        let text = PictureDescriptionText.description(of: evidence, opening: written?.sentence)
        return PictureDescription(
            digest: picture.digest, chapter: picture.chapter, order: picture.order, source: .machine,
            mark: text.isEmpty ? PictureWording.noDescription : PictureWording.machineMark,
            text: text,
            language: written?.language ?? language,
            tier: written?.tier ?? .facts,
            engine: written == nil ? "Vision" : "Vision, FoundationModels", // l10n: no (a record's field)
            system: system,
            createdAt: Date(timeIntervalSince1970: now().timeIntervalSince1970.rounded(.down)),
            evidence: evidence
        )
    }

    /// Vision's facts and, for a writer that takes one, a small image.
    /// The picture is decoded within the limits
    /// every picture from a book is decoded within (`PageImageDecoding`)
    /// and flattened onto white; read again on black when nothing was found
    /// in a picture with transparency, where white would hide light print.
    /// Nil for bytes that are no picture, for a picture too small to
    /// describe, and for one recognition failed on.
    /// - Throws: `PDFTextRecognitionError.unavailable` or `.stopped`, which
    ///   say nothing of this picture.
    private func read(_ bytes: Data) async throws -> (PictureEvidence, CGImage?)? {
        guard let source = try? PageImageSource(data: bytes), let index = source.pageIndexes.first,
              let decoded = try? source.decodedPage(at: index),
              min(decoded.image.width, decoded.image.height) >= Self.smallestDescribedSide,
              let onWhite = try? decoded.flattened(onto: .white) else { return nil }
        do {
            var evidence = try await evidenceReader.evidence(in: onWhite)
            var background = DecodedPage.Background.white
            var image = onWhite
            if evidence.saysNothing, decoded.hasAlpha, !Task.isCancelled, let onBlack = try? decoded.flattened(onto: .black) {
                evidence = try await evidenceReader.evidence(in: onBlack)
                background = .black
                image = onBlack
            }
            // Let the large buffers go before the model loads. A failed
            // reduction still leaves the facts for the ordinary description.
            guard !Task.isCancelled, availableWriter?.canCaption == true else { return (evidence, nil) }
            if max(image.width, image.height) > Self.maximumCaptionSide {
                return (evidence, try? decoded.flattened(onto: background, maximumSide: Self.maximumCaptionSide))
            }
            return (evidence, image)
        } catch {
            switch error as? PDFTextRecognitionError {
            // No picture would be read now, so this one is not passed over.
            case .unavailable?, .stopped?: throw error
            case .failed?, nil: return nil
            }
        }
    }

    /// A sentence the model wrote and the facts bear out.
    struct WrittenSentence: Equatable, Sendable {
        var sentence: String
        var language: String
        var tier: PictureDescriptionTier
    }

    /// Both kinds of request require a ready model that writes the
    /// interface language. An unsupported language keeps its own template.
    private var availableWriter: (any PictureSentenceWriter)? {
        guard let sentenceWriter, sentenceWriter.unavailability == nil, sentenceWriter.writes(language: language) else { return nil }
        return sentenceWriter
    }

    /// Prefer a caption when its thumbnail is available. If the model
    /// refuses it, the ordinary sentence from the facts can still stand.
    private func sentence(for evidence: PictureEvidence, image: CGImage?) async -> WrittenSentence? {
        guard !Task.isCancelled, let writer = availableWriter, !evidence.saysNothing,
              PictureEvidenceCheck.checksWords(in: language) else { return nil }
        let request = PictureSentenceRequest(evidence: evidence, language: language, userInstructions: userInstructions)
        if let image {
            let caption = await writer.caption(ofPicture: image, for: request)
            if let sentence = checked(caption, against: evidence, language: language) {
                return WrittenSentence(sentence: sentence, language: language, tier: .caption)
            }
        }
        guard !Task.isCancelled else { return nil }
        let outcome = await writer.sentence(for: request)
        return checked(outcome, against: evidence, language: language).map {
            WrittenSentence(sentence: $0, language: language, tier: .sentence)
        }
    }

    /// The sentence `outcome` holds, cleaned, when it passes the evidence
    /// check; nil for every other outcome.
    private func checked(
        _ outcome: PictureSentenceOutcome, against evidence: PictureEvidence, language: String
    ) -> String? {
        guard case .sentence(let raw) = outcome else { return nil }
        let sentence = PictureEvidenceCheck.cleaned(raw)
        return PictureEvidenceCheck.failure(of: sentence, against: evidence, language: language) == nil ? sentence : nil
    }
}

// MARK: - Edits

extension PictureDescriptionRecord {
    /// Takes into the record the descriptions the user changed in Edit
    /// Text, as `chapters`, the book's text as they saved it, show them: a
    /// picture whose words no longer match what TextMouth wrote
    /// (`PictureLine.source` is `edited`) has those words as its
    /// description from now on, as the user's own, so describing the book
    /// again leaves them alone and reading the book again writes them back.
    /// - Returns: Whether anything changed.
    @discardableResult
    mutating func takeEdits(in chapters: [Chapter], at date: Date) -> Bool {
        var changed = false
        for chapter in chapters {
            for picture in chapter.pictures where picture.source == .edited {
                guard let prefix = picture.digest, let known = description(forDigestPrefix: prefix) else { continue }
                let start = chapter.text.index(atUTF16Offset: picture.range.lowerBound)
                let end = chapter.text.index(atUTF16Offset: picture.range.upperBound)
                let words = PictureEvidence.collapsingWhitespace(String(chapter.text[start..<end]))
                guard !words.isEmpty, known.source != .edited || known.line != words else { continue }
                var edited = known
                edited.source = .edited
                // The user's words are the whole line: no mark of ours
                // stands before them.
                edited.mark = ""
                edited.text = String(words.prefix(PictureDescription.maximumTextLength))
                edited.editedAt = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
                set(edited)
                changed = true
            }
        }
        return changed
    }
}

extension PictureDescriptionRecord {
    /// The record with what came into `current`, the record the package
    /// holds now, since the run of Describe Pictures that made this one
    /// read `existing`, or nothing.
    ///
    /// A run reads the record as it starts and writes its own minutes
    /// later. In between the user can edit a description here
    /// (`takeEdits(in:at:)`), and another device's descriptions can come by
    /// sync. So a description that the run only found and kept is as
    /// `current` has it, and one that the run wrote gives way to the
    /// user's words. The description of a picture that this record hasn't
    /// got is added, unless the run found it there: it left that one out,
    /// since the book no longer holds the picture.
    func takingChanges(in current: PictureDescriptionRecord, since existing: PictureDescriptionRecord?) -> PictureDescriptionRecord {
        let found = existing?.descriptionsByDigest ?? [:], now = current.descriptionsByDigest, own = descriptionsByDigest
        var merged = self
        merged.pictures = pictures.map { description in
            guard let current = now[description.digest] else { return description }
            return current.isEdited || found[description.digest] == description ? current : description
        }
        merged.pictures += current.pictures.filter { own[$0.digest] == nil && found[$0.digest] == nil }
        return merged
    }
}

extension PictureDescriptionStore {
    /// Writes `record`, which a run of Describe Pictures made from
    /// `existing`, into the package of `book`, with what came in there while
    /// the run went on (`PictureDescriptionRecord.takingChanges(in:since:)`),
    /// and keeps the record it replaces beside it. The caller runs it as
    /// storage work.
    ///
    /// Another device's descriptions can come at any moment. So it writes
    /// only over the file it has just read, and where another has taken
    /// that one's place, it reads that and begins again. A volume that
    /// can't exchange two files takes the new one unasked, as it takes
    /// the sync's (`StoreFetch.install`).
    /// - Parameter swap: Exchanges two files. A test has a file come in
    ///   just before.
    /// - Throws: `LibraryEditFailure` where the descriptions there can't be
    ///   read now, or a later TextMouth wrote them, since those are never
    ///   written over, and where others came each time; else what writing
    ///   throws.
    static func writeDescribed(
        _ record: PictureDescriptionRecord, since existing: PictureDescriptionRecord?, for book: Book,
        swap: (URL, URL) -> Int32? = SavedFile.swapItems
    ) throws {
        let package = book.tmbDirectory, url = TextMouthPaths.pictureDescriptionsPath(in: package)
        // Another file came in each time round, which can't go on for ever.
        for _ in 1...5 {
            let before = PackageFileBeforeInstall(url)
            guard before.isKept else { break }
            // A free name takes the record as it is.
            guard let earlier = before.keptFile else {
                if try TranscriptStore.installText(encoded(record), replacing: nil, for: book, at: url) != nil { return }
                continue
            }
            var merged = record
            switch read(from: package, using: { _ in earlier.bytes }) {
            case .found(let current): merged = record.takingChanges(in: current, since: existing)
            case .unsupportedVersion: throw LibraryEditFailure(message: PictureWording.newerVersion)
            // An unusable one is preserved beside itself by now.
            case .missing, .inCloud, .unusable: break
            }
            guard SavedFile.canSwapItems(at: url) else {
                try write(merged, into: package, keepingPrevious: true)
                return
            }
            try SavedFile.write(earlier.bytes, to: TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package))
            if try TranscriptStore.installText(encoded(merged), replacing: earlier, for: book, at: url, swap: swap) != nil { return }
        }
        throw LibraryEditFailure(message: PictureWording.tryAgain)
    }

    /// Takes an edit of a book's text into its picture descriptions
    /// (`PictureDescriptionRecord.takeEdits(in:at:)`), as
    /// `TranscriptStore.takeEdit` takes one into a transcript: `chapters`
    /// are the text the user saved, in the package at `tmbDir`. A package
    /// with no descriptions, or with ones that cannot be read now, is left
    /// as it is; so is one the edit changes nothing in. A failure to write
    /// is logged, never thrown: the user's words still stand in their
    /// text, and the next edit taken tries again.
    static func takeEdit(of chapters: [Chapter], in tmbDir: URL, at date: Date = Date()) {
        // Most books have no picture whose words came from a record.
        guard chapters.contains(where: { $0.pictures.contains { $0.source == .edited } }),
              var record = read(from: tmbDir).record, record.takeEdits(in: chapters, at: date) else { return }
        do {
            try write(record, into: tmbDir)
        } catch {
            DiagnosticLog.event(.storage, "\(logTag): could not save edited picture descriptions: \(error.localizedDescription)")
        }
    }
}
