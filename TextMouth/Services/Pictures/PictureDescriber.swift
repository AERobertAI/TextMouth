import CoreGraphics
import Foundation
import TextMouthBase
import TextMouthParsers

/// Describes a book's pictures. An opening can come from the picture
/// (`PictureCaptionCheck`), the facts alone (`PictureEvidenceCheck`), or
/// TextMouth's own template. Vision's findings always follow it.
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
    /// Give an image and its fallback one budget between progress
    /// announcements. Tests can exercise the limit without a long wait.
    var captionTimeLimit: Duration = .seconds(30)
    /// Where to continue a long book after a batch or an interruption.
    var resumeAt: String?
    /// Save completed descriptions between pictures, leaving the reader's text alone.
    var checkpoint: (@MainActor @Sendable (PictureDescriptionRecord) async throws -> Void)?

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
        /// Pictures the file lost or ImageIO could not decode. Neither
        /// tiny ornaments nor a refused caption upgrade count as failures.
        var unreadableCount: Int
        /// Digest of the next picture to try, if a batch stopped short.
        var nextPicture: String?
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
    /// A device that can see pictures tries to improve older machine
    /// descriptions after the pictures that have none. Only a checked
    /// caption replaces one. A person's words and a caption already made
    /// are always left as they are. A description of a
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
        preservingOtherDescriptions: Bool = false,
        loadingEach load: (BookPicturePlace) -> BookPicture?,
        progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> Outcome {
        var record = existing ?? PictureDescriptionRecord()
        // A view of an edited text, or one with missing files, is not
        // an inventory of the whole book. A later Redo may need these.
        if !preservingOtherDescriptions { record = record.keeping(digests: Set(places.map(\.digest))) }
        record.app = .current
        // Replacing an earlier description in place preserves the order
        // of the record without searching the whole book for each one.
        var positions: [String: Int] = [:]
        for index in record.pictures.indices { positions[record.pictures[index].digest] = index }
        var candidates = places.filter { positions[$0.digest] == nil }
        if !positions.isEmpty, availableWriter?.canCaption == true {
            candidates += places.filter { place in
                guard let index = positions[place.digest] else { return false }
                let old = record.pictures[index]
                return old.source == .machine && old.tier != .caption
            }
        }
        // A batch of undecodable pictures or tiny decorations leaves
        // no record, just as refused upgrades leave the old one intact.
        // Resume past either. If the next picture has gone, start afresh.
        let start = resumeAt.flatMap { digest in candidates.firstIndex { $0.digest == digest } }
        let waiting = candidates[(start ?? candidates.startIndex)...]
        let batch = waiting.prefix(max(0, picturesPerRun))
        var described = 0
        var unreadable = 0
        var reached = 0
        var unread = 0
        var firstUnread: String?
        var stops = TextRecognitionStops()
        var lastSave = now(), savedCount = 0
        for place in batch {
            guard !Task.isCancelled, !stops.isSettled else { break }
            progress(reached, batch.count)
            do {
                let index = positions[place.digest]
                let old = index.map { record.pictures[$0] }
                guard let picture = load(place), picture.digest == place.digest else {
                    throw PageImageError.cannotDecode
                }
                if let description = try await description(of: picture, improving: old) {
                    if let index {
                        record.pictures[index] = description
                    } else {
                        record.pictures.append(description)
                    }
                    described += 1
                    // Only newly recognized text can tell us OCR recovered.
                    if old?.evidence == nil, description.evidence?.textLines.isEmpty == false { stops.wordsWereRead() }
                } else if Task.isCancelled {
                    break
                }
            } catch where Task.isCancelled {
                // Recognition can fail while the phone backgrounds.
                // Keep completed pictures and retry the interrupted one.
                break
            } catch is PageImageError {
                unreadable += 1
            } catch where PDFTextRecognitionError.isStop(error) {
                stops.pageFailed()
                // Unlike decoration, a failed recognition needs another try.
                firstUnread = firstUnread ?? place.digest
                unread += 1
            }
            reached += 1
            // A cancellation, a recognition stop and the last picture
            // all go through the command's final save instead.
            if let checkpoint, described > savedCount, reached < batch.count,
               !Task.isCancelled, !stops.isSettled, now().timeIntervalSince(lastSave) >= 180 {
                try await checkpoint(record)
                savedCount = described
                lastSave = now()
            }
        }
        return Outcome(
            record: record, describedCount: described, unreadableCount: unreadable,
            nextPicture: firstUnread ?? waiting.dropFirst(reached).first?.digest,
            leftCount: waiting.count - reached + unread,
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
        do {
            return try await description(of: picture, improving: nil)
        } catch is PageImageError {
            return nil
        }
    }

    /// A refused or interrupted upgrade leaves the entire old entry
    /// intact, including the language, date and original findings.
    private func description(of picture: BookPicture, improving old: PictureDescription?) async throws -> PictureDescription? {
        guard !Task.isCancelled, let (evidence, image) = try await read(picture.bytes, previous: old?.evidence) else { return nil }
        let written = await sentence(for: evidence, image: image, captionOnly: old != nil)
        guard !Task.isCancelled, old == nil || written?.tier == .caption else { return nil }
        // The listener may change languages while a long book is being
        // described. Keep the mark and findings in the requested language.
        return InterfaceLanguage.$scopedLanguage.withValue(InterfaceLanguage.resolve(language)) {
            let text = PictureDescriptionText.description(
                of: evidence, opening: written?.sentence, isCaption: written?.tier == .caption
            )
            return PictureDescription(
                digest: picture.digest, chapter: picture.chapter, order: picture.order, source: .machine,
                mark: text.isEmpty ? PictureWording.noDescription : PictureWording.machineMark,
                text: text, language: language,
                tier: written?.tier ?? .facts,
                engine: written == nil ? "Vision" : "Vision, FoundationModels", // l10n: no (a record's field)
                system: system,
                createdAt: Date(timeIntervalSince1970: now().timeIntervalSince1970.rounded(.down)),
                evidence: evidence
            )
        }
    }

    /// Vision's facts and, for a writer that takes one, a small image.
    /// The picture is decoded within the limits
    /// every picture from a book is decoded within (`PageImageDecoding`)
    /// and flattened onto white; read again on black when nothing was found
    /// in a picture with transparency, where white would hide light print.
    /// Nil for a picture too small to describe, or a recognition failure.
    /// An unreadable image throws `PageImageError` for the run to count.
    /// - Throws: `PDFTextRecognitionError.unavailable` or `.stopped`, which
    ///   say nothing of this picture.
    private func read(_ bytes: Data, previous: PictureEvidence?) async throws -> (PictureEvidence, CGImage?)? {
        // Release ImageIO's temporary buffers before asking for evidence.
        // A large file shares the phone's reduced decode on both devices.
        let decoded = try autoreleasepool {
            let source = try PageImageSource(data: bytes)
            guard let index = source.pageIndexes.first else { throw PageImageError.cannotDecode }
            return try source.decodedPage(at: index, within: .phone, forDescription: true)
        }
        guard min(decoded.image.width, decoded.image.height) >= Self.smallestDescribedSide else { return nil }
        // The digest names these exact bytes. Save another recognition
        // pass and keep the original transcription. The record does not
        // tell us which backing revealed it, so keep both shades visible.
        if let previous {
            let background: DecodedPage.Background = decoded.hasAlpha ? .neutral : .white
            return (previous, try? decoded.flattened(onto: background, maximumSide: Self.maximumCaptionSide))
        }
        guard let onWhite = try? decoded.flattened(onto: .white) else { return nil }
        do {
            var evidence = try await evidenceReader.evidence(in: onWhite)
            var background = DecodedPage.Background.white
            var image = onWhite
            if evidence.saysNothing, decoded.hasAlpha, !Task.isCancelled, let onBlack = try? decoded.flattened(onto: .black) {
                evidence = try await evidenceReader.evidence(in: onBlack)
                // An empty second reading gives black no preference
                // over white. Black would erase a dark line drawing.
                background = evidence.saysNothing ? .neutral : .black
                image = onBlack
            }
            // Let the large buffers go before the model loads. A failed
            // reduction still leaves the facts for the ordinary description.
            guard !Task.isCancelled, availableWriter?.canCaption == true else { return (evidence, nil) }
            if background == .neutral || max(image.width, image.height) > Self.maximumCaptionSide {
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

    /// The checked opening and how it was made.
    private struct WrittenSentence: Sendable {
        var sentence: String
        var tier: PictureDescriptionTier
    }

    /// Both kinds of request require a ready model that writes the
    /// interface language. An unsupported language keeps its own template.
    private var availableWriter: (any PictureSentenceWriter)? {
        guard let sentenceWriter, sentenceWriter.unavailability == nil, sentenceWriter.writes(language: language) else { return nil }
        return sentenceWriter
    }

    /// Stop a slow image request, including any text fallback, without
    /// abandoning a session to run beside the next picture. Ending the
    /// group waits for the writer to acknowledge cancellation. The
    /// text-only path keeps its original timing.
    private func sentence(for evidence: PictureEvidence, image: CGImage?, captionOnly: Bool) async -> WrittenSentence? {
        guard let image else {
            guard !captionOnly else { return nil }
            return await opening(for: evidence, image: nil, captionOnly: false)
        }
        return await withTaskGroup(of: WrittenSentence?.self) { group in
            group.addTask { await opening(for: evidence, image: image, captionOnly: captionOnly) }
            group.addTask {
                try? await Task.sleep(for: captionTimeLimit)
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }

    /// Prefer a caption when its thumbnail is available. If the model
    /// refuses it, the ordinary sentence from the facts can still stand.
    private func opening(for evidence: PictureEvidence, image: CGImage?, captionOnly: Bool) async -> WrittenSentence? {
        guard !Task.isCancelled, let writer = availableWriter else { return nil }
        let request = PictureSentenceRequest(evidence: evidence, language: language, userInstructions: userInstructions)
        // Even if Vision found nothing, the image is evidence in its own
        // right. The caption check does not require an English word list.
        if let image, writer.canCaption, case .sentence(let raw) = await writer.caption(ofPicture: image, for: request),
           !Task.isCancelled, let caption = PictureCaptionCheck.checked(raw, against: evidence, language: language) {
            return WrittenSentence(sentence: caption, tier: .caption)
        }

        // The text-only model must still be held to the vocabulary of the
        // facts, which TextMouth can do only in English.
        guard !captionOnly, !Task.isCancelled, !evidence.saysNothing, PictureEvidenceCheck.checksWords(in: language),
              case .sentence(let raw) = await writer.sentence(for: request) else { return nil }
        let sentence = PictureEvidenceCheck.cleaned(raw)
        guard PictureEvidenceCheck.failure(of: sentence, against: evidence, language: language) == nil else { return nil }
        return WrittenSentence(sentence: sentence, tier: .sentence)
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
    /// sync. A person's words take precedence on either device, then a
    /// caption made from the picture itself. Between two edits or two
    /// captions, the one now in the package stands. For older machine
    /// descriptions the run takes what arrived unless it wrote a new one.
    /// The description of a picture that this record hasn't
    /// got is added, unless the run found it there: it left that one out,
    /// since the book no longer holds the picture.
    /// - Returns: The merged record, how many of this run's descriptions
    ///   it adds and whether any of them replaces a description on disk.
    func takingChanges(
        in current: PictureDescriptionRecord, since existing: PictureDescriptionRecord?
    ) -> (record: Self, describedCount: Int, replacedEarlierDescription: Bool) {
        let found = existing?.descriptionsByDigest ?? [:], now = current.descriptionsByDigest
        var described = 0
        var replaced = false
        var merged = self
        merged.pictures = pictures.map { description in
            let made = found[description.digest] != description
            let other = now[description.digest]
            if let other {
                // An edited caption still has the caption tier. Check who
                // wrote the words before comparing how they were generated.
                if other.source != .machine { return other }
                if description.source == .machine {
                    if other.tier == .caption { return other }
                    if !made && description.tier != .caption { return other }
                }
            }
            // A simultaneous edit can displace a caption. Conversely,
            // the first description may have arrived during this run.
            if made && other != description {
                described += 1
                if other != nil { replaced = true }
            }
            return description
        }
        if !current.pictures.isEmpty {
            let own = Set(pictures.map(\.digest))
            merged.pictures += current.pictures.filter { !own.contains($0.digest) && found[$0.digest] == nil }
        }
        return (merged, described, replaced)
    }
}

extension PictureDescriptionStore {
    /// Totals for one run. Only its first successful write may replace
    /// the previous copy, even if a later picture is the first upgrade.
    struct RunSave: Sendable {
        var describedCount = 0
        var keptPrevious = false
        var total = 0
        /// Nil until a write, then whether a record was there to keep.
        fileprivate var copied: Bool?
        /// This run's words at its last save, before merging other devices'
        /// changes. Only descriptions made since then are new next time.
        fileprivate var checkpoint: PictureDescriptionRecord?
    }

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
    /// - Returns: How many new descriptions the run installed, whether
    ///   it kept any they replaced and how many are now in the record.
    /// - Throws: `LibraryEditFailure` where the descriptions there can't be
    ///   read now, or a later TextMouth wrote them, since those are never
    ///   written over, and where others came each time; else what writing
    ///   throws.
    @discardableResult
    static func writeDescribed(
        _ record: PictureDescriptionRecord, since existing: PictureDescriptionRecord?, for book: Book,
        after previous: RunSave = RunSave(),
        swap: (URL, URL) -> Int32? = SavedFile.swapItems
    ) throws -> RunSave {
        let package = book.tmbDirectory, url = TextMouthPaths.pictureDescriptionsPath(in: package)
        // Another file came in each time round, which can't go on for ever.
        for _ in 1...5 {
            // The exchange acts on the name itself. Refuse a link
            // before its target's contents could replace the backup.
            guard let before = try? PackageFileBeforeInstall(checkingTextAt: url) else { break }
            let earlier = before.keptFile
            var current: PictureDescriptionRecord?
            if let earlier {
                switch read(from: package, using: { _ in earlier.bytes }) {
                case .found(let record): current = record
                case .unsupportedVersion: throw LibraryEditFailure(message: PictureWording.newerVersion)
                // An unusable one is preserved beside itself by now.
                case .missing, .inCloud, .unusable: break
                }
            }
            let merged = record.takingChanges(in: current ?? PictureDescriptionRecord(), since: previous.checkpoint ?? existing)
            // If an edit or a caption arrived for every picture we
            // worked on, a redundant exchange would replace the only
            // previous copy with a duplicate of the current file.
            var saved = previous
            saved.checkpoint = record
            saved.total = merged.record.pictures.count
            if merged.record.pictures == current?.pictures { return saved }
            // Two valid records can together exceed the reader's limit.
            // Leave both the record and its previous copy usable.
            guard merged.record.validationFailure() == nil else { throw CocoaError(.fileWriteUnknown) }
            // A long run may outlive the book or its source. A package
            // holding a record must still name both before we touch either copy.
            guard !MaintenanceFileAccess.hasItem(at: TextMouthPaths.bookInfoPath(in: package))
                    || book.ownStoredRecord()?.metadata.md5Hash == book.md5Hash else { break }
            let first = previous.copied == nil
            if earlier != nil, !SavedFile.canSwapItems(at: url) {
                let write = try writeReportingCopy(merged.record, into: package, keepingPrevious: first)
                if first { saved.copied = write.keptPrevious }
            } else {
                // Keep the previous copy intact if the findings cannot
                // be encoded, just as writeReportingCopy does.
                let bytes = try encoded(merged.record)
                if first, let earlier {
                    try SavedFile.write(earlier.bytes, to: TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: package))
                }
                // A free name takes the file only if it is still free.
                guard try TranscriptStore.installText(bytes, replacing: earlier, for: book, at: url, swap: swap) != nil else { continue }
                if first { saved.copied = earlier != nil }
            }
            saved.describedCount += merged.describedCount
            if merged.replacedEarlierDescription, saved.copied == true { saved.keptPrevious = true }
            return saved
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
