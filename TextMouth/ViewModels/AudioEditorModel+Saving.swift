import Foundation
import os
import TextMouthBase
import TextMouthParsers

// MARK: - A Save or an Export Under Way

/// A save or an export under way, as its sheet shows it (FR04).
struct AudioEditorProgress: Equatable {
    /// Two successive saves can have identical titles and progress (B465).
    let id = UUID()
    /// What is under way: "Saving" or "Exporting".
    let title: String
    /// What it writes, in a sentence: the length and the format.
    let detail: String
    /// How far it is, from 0 to 1.
    var fraction: Double
    /// Nil while running. The iPhone must know the actual outcome even
    /// when a refused save reached the end of the progress bar (B464).
    var succeeded: Bool?
}

/// The Original audio choice of Audio Info (FR04): the global setting, or a
/// policy of the book's own.
enum AudioEditorPolicyChoice: String, CaseIterable, Identifiable, Sendable {
    /// Follow the global setting in Storage settings.
    case global
    /// Keep the original for good.
    case keep
    /// Keep no original.
    case delete
    /// Keep it for a number of days.
    case deleteAfterDays

    var id: String { rawValue }

    /// A book without an override follows the global setting, even when
    /// the setting happens to match one of the explicit choices.
    static func showing(_ policy: AudioOriginalPolicy?) -> Self {
        switch policy {
        case nil: return .global
        case .keep?: return .keep
        case .delete?: return .delete
        case .deleteAfter?: return .deleteAfterDays
        }
    }

    /// The override stored for the book. Only one choice uses the stepper.
    func policyOverride(days: Int) -> AudioOriginalPolicy? {
        switch self {
        case .global: return nil
        case .keep: return .keep
        case .delete: return .delete
        case .deleteAfterDays: return .deleteAfter(days: Double(days))
        }
    }
}

extension AudioRenderFormat {
    /// Whether a file in this format keeps chapter markers: an MPEG-4
    /// file's chapter track, an MP3's ID3 chapter frames (`MP3Tag`), a FLAC
    /// file's Vorbis comment (`FLACTag`), and a
    /// WAVE, AIFF, or CAF file's markers (FMT11, `AudioMarkerList`), which
    /// the renderer writes once the audio is, and a book of any such file
    /// reads back as its chapters (`FileChapterReaders`, DR29 for a CAF).
    /// Every format the editor writes keeps them; the warning that a file
    /// leaves them out (`AudioEditorWording.chaptersLeftOut`) stays for a
    /// format that would not.
    var holdsChapterMarkers: Bool {
        isMPEG4 || self == .mp3 || self == .flac || isPCM
    }
}

/// What closing the editor window needs first (FR04).
enum AudioEditorCloseNeed: Equatable {
    /// Nothing: it can close.
    case nothing
    /// An edit, a save, or an export is under way: wait for it.
    case working
    /// A punch-in records: stop it first.
    case recording
    /// Edits wait to be saved into the book's file: ask Save, Discard, or
    /// Cancel.
    case unsavedEdits
}

/// An answer to the question about an editor's unsaved edits, asked as its
/// window or screen closes, or as TextMouth quits (FR04).
enum AudioEditorUnsavedEditsAnswer: Equatable, Sendable {
    /// Save the edits into the book's file.
    case save
    /// Go back to the audio as saved; the edits stay for Redo.
    case discard
    /// Keep the editor open, and TextMouth with it.
    case cancel
}

// MARK: - Saving and Closing (FR04)

/// Save writes the edits into the book's file, in the format the book
/// keeps, with a sheet showing how far it is, announced at each quarter of
/// a long one; Export writes the edited audio to a file outside the
/// library in a format chosen; Revert to Original undoes every edit back to
/// the original, which Redo brings back; Audio Info gives the book an
/// original policy of its own. Closing with unsaved edits asks first.
extension AudioEditorModel {
    // MARK: Saving

    /// Saves the edits into the book's file, saying the length and format
    /// first and the result after; returns whether the file holds them now.
    @discardableResult
    func save() async -> Bool {
        guard session.hasUnsavedEdits else {
            announce(AudioEditorWording.nothingToSave)
            return true
        }
        guard beginWork() else { return false }
        defer { isWorking = false }
        if playing == .previewing {
            endFilterPreview()
        }
        stopPlayingForEdit()
        let format = await readSaveFormat()
        let detail = AudioEditorWording.savingDetail(duration, format: format.map(AudioEditorWording.formatName))
            + chapterWarning(for: format)
        let fileBefore = session.audioFile
        let known = session.list
        let markerCount = session.timeline.chapters.count
        let cancellation = ImportCancellation()
        if session.timeline.sectionClock != nil { sectionSave = cancellation }
        defer { sectionSave = nil }
        progress = AudioEditorProgress(title: AudioEditorWording.savingTitle, detail: detail, fraction: 0)
        sheet = .progress
        announce(detail)
        do {
            let outcome = try await session.save(cancellation: cancellation, progress: progressReporter())
            sectionSave = nil
            endProgress(success: true)
            cursor = clamped(cursor)
            await loadPreview()
            // A file written in a format of another extension has a new name.
            let renamed = outcome.audioFile == fileBefore ? nil : (outcome.audioFile as NSString).lastPathComponent
            let saved = AudioEditorWording.saved(outcome.duration, renamedTo: renamed)
            announce(AudioEditorWording.reporting(outcome.chapterLoss, markers: markerCount, result: saved))
            return true
        } catch is CancellationError {
            endProgress(success: false)
            announce(AudioEditorWording.saveCancelled)
            await reloadPreview(ifChangedSince: known)
            return false
        } catch {
            DiagnosticLog.event(.storage, "AUDIO_EDITOR: \(bookTitle): the edits couldn't be saved (\(AudioEditorLauncher.describe(error)))")
            endProgress(success: false)
            announce(AudioEditorWording.saveFailed(error.localizedDescription))
            await reloadPreview(ifChangedSince: known)
            return false
        }
    }

    /// Only a section save works on a whole private package. The sheet
    /// stays up until the worker confirms it stopped or finished.
    func cancelSectionSave() {
        guard let sectionSave else { return }
        self.sectionSave = nil
        sectionSave.cancel()
        announce(ImportProgressWording.cancellingLine)
    }

    /// Reads the format a save writes the book's file in, for the save's
    /// sheet, keeping its name for Audio Info; nil when the file can't be
    /// read.
    @discardableResult
    func readSaveFormat() async -> AudioRenderFormat? {
        let format = try? await session.saveFormat()
        saveFormatName = format.map(AudioEditorWording.formatName)
        return format
    }

    /// The sentence, after a space, saying the chapter markers are left out
    /// of a file in `format`, which has no place for them; empty when there
    /// are none, or the file keeps them, or the format isn't known.
    func chapterWarning(for format: AudioRenderFormat?) -> String {
        let count = session.timeline.chapters.count
        guard let format, count > 0, !format.holdsChapterMarkers else { return "" }
        return " " + AudioEditorWording.chaptersLeftOut(count, format: AudioEditorWording.formatName(format))
    }

    // MARK: Exporting

    /// Exports the edited audio, saved or not, to a new file at `url` in
    /// `format`, the book's own file left as it is; says the result. With
    /// `exportsLabels`, the chapter markers and the markers go beside it as
    /// an Audacity label file (FMT06, `exportLabels(beside:)`).
    func export(as format: AudioExportFormat, to url: URL, replacing approved: BookExportService.ItemIdentity? = nil) async {
        guard beginWork() else { return }
        defer { isWorking = false }
        if playing == .previewing {
            endFilterPreview()
        }
        stopPlayingForEdit()
        let detail = AudioEditorWording.exportingDetail(duration, format: format.title, file: url.lastPathComponent)
            + chapterWarning(for: format.renderFormat)
        progress = AudioEditorProgress(title: AudioEditorWording.exportingTitle, detail: detail, fraction: 0)
        sheet = .progress
        announce(detail)
        let known = session.list
        do {
            let outcome = try await session.export(to: url, as: format, replacing: approved, progress: progressReporter())
            endProgress(success: true)
            let exported = exportLabelsIfAsked(beside: url)
            announce(AudioEditorWording.reporting(outcome.chapterLoss, markers: session.timeline.chapters.count, result: exported))
        } catch {
            DiagnosticLog.event(.storage, "AUDIO_EDITOR: \(bookTitle): the audio couldn't be exported (\(AudioEditorLauncher.describe(error)))")
            endProgress(success: false)
            announce(AudioEditorWording.exportFailed(error.localizedDescription))
            await reloadPreview(ifChangedSince: known)
        }
    }

    // MARK: Labels Beside an Export (FMT06)

    /// What an export says once its audio at `url` is written: that alone;
    /// or, with `exportsLabels`, with the label file written beside it, or
    /// why it could not be, or that there was no marker to write.
    private func exportLabelsIfAsked(beside url: URL) -> String {
        let exported = url.lastPathComponent
        guard exportsLabels else { return AudioEditorWording.exported(file: exported) }
        guard !labelEntries.isEmpty else { return AudioEditorWording.exportedWithoutLabels(file: exported) }
        do {
            let labels = try exportLabels(beside: url)
            return AudioEditorWording.exported(file: exported, labels: labels.lastPathComponent)
        } catch {
            DiagnosticLog.event(.storage, "AUDIO_EDITOR: \(bookTitle): the labels couldn't be exported (\(AudioEditorLauncher.describe(error)))")
            return AudioEditorWording.exported(file: exported, labelsFailed: error.localizedDescription)
        }
    }

    /// The labels the editor's places make, in time order: each chapter
    /// marker titled by its title, and each marker by its name, or "Marker
    /// N" without one, as the list numbers it; each a point.
    var labelEntries: [AudacityLabels.Label] {
        let chapterLabels = chapters.map { AudacityLabels.Label(start: $0.start, end: $0.start, text: $0.title) }
        let markerLabels = orderedMarkers.enumerated().map { index, marker in
            AudacityLabels.Label(
                start: marker.time,
                end: marker.time,
                text: marker.name.nonBlank ?? AudioEditorWording.markerName(index + 1, named: "")
            )
        }
        return (chapterLabels + markerLabels).sortedStably { $0.start < $1.start }
    }

    /// Writes `labelEntries` as an Audacity label file beside the exported
    /// audio at `url`, under its stem with .txt, or, when a file has that
    /// name, "<stem> 2.txt" and on, so no file is ever replaced; Audacity
    /// imports it as a label track beside the audio (File, Import, Labels).
    /// - Returns: the label file.
    /// - Throws: the file system's error.
    @discardableResult
    func exportLabels(beside url: URL) throws -> URL {
        let folder = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        var number = 1
        var labels = folder.appendingPathComponent("\(stem).\(AudacityLabels.fileExtension)")
        while FileManager.default.fileExists(atPath: labels.path) {
            number += 1
            labels = folder.appendingPathComponent("\(stem) \(number).\(AudacityLabels.fileExtension)")
        }
        try Data(AudacityLabels.text(of: labelEntries).utf8).write(to: labels, options: .withoutOverwriting)
        return labels
    }

    /// The name an export offers its file: the book's title, and the
    /// track's, with `format`'s extension.
    func exportFileName(for format: AudioExportFormat) -> String {
        let name = trackTitle.map { "\(bookTitle) - \($0)" } ?? bookTitle
        return TextImportPolicy.fileName(for: name, extension: format.fileExtension)
    }

    // MARK: Progress

    /// What a save or an export tells of how far it is: on the main actor,
    /// once for each whole percent, however often the render reports.
    private func progressReporter() -> @Sendable (Double) -> Void {
        let id = progress?.id
        let started = Date()
        let lastPercent = OSAllocatedUnfairLock(initialState: -1)
        return { [weak self] fraction in
            let percent = Int((min(max(fraction, 0), 1) * 100).rounded(.down))
            let isNew = lastPercent.withLock { last -> Bool in
                guard percent > last else { return false }
                last = percent
                return true
            }
            guard isNew else { return }
            Task { @MainActor in
                // This update may have waited behind the start of a retry.
                guard let self, self.progress?.id == id else { return }
                self.progressed(to: Double(percent) / 100, since: started)
            }
        }
    }

    /// Shows `fraction` in the sheet, and announces each quarter passed
    /// once the work has taken a few seconds, so a short save stays quiet.
    private func progressed(to fraction: Double, since started: Date) {
        guard var current = progress else { return }
        let quarterBefore = Int(current.fraction * 4)
        let quarterNow = Int(fraction * 4)
        current.fraction = fraction
        progress = current
        if quarterNow > quarterBefore, (1...3).contains(quarterNow), Date().timeIntervalSince(started) >= 3 {
            announce(AudioEditorWording.percentDone(quarterNow * 25))
        }
    }

    /// Closes the progress sheet. Publish the outcome first, while it
    /// still identifies the operation the task belongs to.
    func endProgress(success: Bool) {
        progress?.succeeded = success
        progress = nil
        if sheet == .progress {
            sheet = nil
        }
    }

    // MARK: Reverting

    /// Whether Revert to Original can act: some edit can be undone, back to
    /// the original as imported or recorded.
    var canRevert: Bool {
        session.canUndo && session.list.baseCursor == 0
    }

    /// Asks to confirm Revert to Original, or says why it can't act.
    func askToRevert() {
        guard canRevert else {
            return announce(session.canUndo ? AudioEditorWording.revertNoOriginal : AudioEditorWording.nothingToRevert)
        }
        confirmingRevert = true
    }

    /// Undoes every edit, back to the original, saying how many Redo brings
    /// back; the markers are deleted, and said to be.
    func revertToOriginal() async {
        confirmingRevert = false
        guard canRevert else { return announce(AudioEditorWording.nothingToRevert) }
        guard beginWork() else { return }
        defer { isWorking = false }
        stopPlayingForEdit()
        let count = session.list.cursor, markersDeleted = markers.count
        let known = session.list
        do {
            let preview = try await session.revertToOriginal(deleting: markers)
            markers = []
            clearSelectionQuietly()
            usePreview(preview)
            measureLevels()
            announce(AudioEditorWording.reverted(count, markers: markersDeleted))
        } catch {
            await refuse(error, since: known)
        }
    }

    /// Undoes, or redoes, back to the edits the book's file holds, as
    /// Discard does when the window closes; false when the file holds edits
    /// the history no longer has, which stay to be saved or undone later.
    @discardableResult
    func discardUnsavedEdits() async -> Bool {
        guard let saved = session.list.renderedCursor else { return false }
        stopPlayingForEdit()
        let known = session.list
        do {
            while session.list.cursor > saved, try await session.undo() != nil {}
            while session.list.cursor < saved, try await session.redo() != nil {}
        } catch {
            await refuse(error, since: known)
            return false
        }
        // The window may stay open, as when the listener then cancels quitting at the next editor's question.
        await reloadPreview(ifChangedSince: known)
        return !session.hasUnsavedEdits
    }

    // MARK: The Book's Original Policy

    /// The setting the book follows while it has no policy of its own: the
    /// one its audio was last edited under, which travels with the book
    /// (FU29), or else the global original policy, in Storage settings. An
    /// original kept since before books recorded one follows what the sweep
    /// deletes it by (`AudioOriginalPolicy.forOlderBooks(in:)`).
    var globalPolicy: AudioOriginalPolicy {
        if let atLastEdit = session.policyAtLastEdit { return atLastEdit }
        return session.list.original == nil ? .global(in: store) : .forOlderBooks(in: store)
    }

    /// The book's Original audio choice, as Audio Info shows it.
    var policyChoice: AudioEditorPolicyChoice {
        AudioEditorPolicyChoice.showing(session.policyOverride)
    }

    /// The days the book keeps its original under its own "keep for a
    /// number of days", or the global setting's days.
    var policyDays: Int {
        if case .deleteAfter(let days)? = session.policyOverride {
            return Int(days.rounded())
        }
        if case .deleteAfter(let days) = globalPolicy {
            return Int(days.rounded())
        }
        return Int(AudioOriginalPolicy.daysPreference.read(from: store).rounded())
    }

    /// Gives the book the policy `choice` names, keeping the original
    /// `days` days for a choice of days, saying what it does now.
    func setPolicy(_ choice: AudioEditorPolicyChoice, days: Int) async {
        let policy = choice.policyOverride(days: days)
        guard policy != session.policyOverride else { return }
        do {
            try await session.setPolicyOverride(policy)
            announce(AudioEditorWording.policyChanged(policy, global: globalPolicy))
        } catch {
            announceFailure(error)
        }
    }

    // MARK: Closing

    /// What closing the window needs first, now.
    var closeNeed: AudioEditorCloseNeed {
        if punchIn != nil { return .recording }
        if isWorking { return .working }
        return session.hasUnsavedEdits ? .unsavedEdits : .nothing
    }

    /// Carries out `answer` about the unsaved edits: Save saves them, and
    /// Discard goes back to the audio as saved, saying so when the edits
    /// stay. Returns whether what asked may go on: false for Cancel, and for
    /// a save that failed, which the editor says.
    func carryOut(_ answer: AudioEditorUnsavedEditsAnswer) async -> Bool {
        switch answer {
        case .save:
            return await save()
        case .discard:
            if await !discardUnsavedEdits() {
                announce(AudioEditorWording.discardKept)
            }
            return true
        case .cancel:
            return false
        }
    }
}
