#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Saving or Exporting

/// The sheet of a save or an export under way (FR04): what it writes, the
/// length and the format, and a progress bar VoiceOver reads as a percent,
/// where it starts. The sheet can't be dismissed: it closes as the work
/// ends, and its quarters are announced when the work takes a while.
struct AudioEditorProgressSheet: View {
    /// The window's model.
    @ObservedObject var model: AudioEditorModel

    var body: some View {
        let fraction = model.progress?.fraction ?? 0
        VStack(alignment: .leading, spacing: 12) {
            Text(model.progress?.title ?? AudioEditorWording.savingTitle).sectionHeading()
            Text(model.progress?.detail ?? "")
                .fixedSize(horizontal: false, vertical: true)
            ProgressView(value: fraction)
                .accessibilityLabel(AudioEditorWording.progressLabel)
                .accessibilityValue(AudioEditorWording.percentDone(Int((fraction * 100).rounded(.down))))
                .modifier(InitialVoiceOverFocusModifier(isTarget: true))
            if model.sectionSave != nil {
                Button(CommonWording.cancel) { model.cancelSectionSave() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding()
        .audioEditorSheetFrame(minWidth: 440)
        .interactiveDismissDisabled()
    }
}

// MARK: - Export

/// Export (FR04): the formats TextMouth can write the edited audio in, MP3
/// among them, which TextMouth writes itself, a checkbox that writes the
/// markers beside it as Audacity labels too (FMT06), then Export…, which
/// asks where in a save panel and writes the file there, the book's own
/// file left as it is. VoiceOver starts on the Format pop-up; Tab reaches
/// the checkbox, which VoiceOver reads with its hint.
///
/// On the iPhone (FR53, phase E2) Export… asks for a folder in the system's
/// folder picker, as the phone's Export sheet for books does, and writes a
/// new file there, named for the book, never over a file already there
/// (`AudioEditorExportDestination`).
struct AudioEditorExportSheet: View {
    /// The window's model.
    @ObservedObject var model: AudioEditorModel
    /// The formats offered.
    private let formats: [AudioExportFormat]
    /// The format chosen.
    @State private var format: AudioExportFormat
    /// Whether the folder picker shows; only the iPhone's sheet shows one.
    @State private var isChoosingFolder = false

    /// The sheet for `model`, offering its session's formats.
    init(model: AudioEditorModel) {
        self.model = model
        let formats = model.session.exportFormats
        self.formats = formats
        _format = State(initialValue: formats.first ?? .m4a)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AudioEditorWording.exportTitle).sectionHeading()
            ChoicePicker(AudioEditorWording.formatLabel, selection: $format, values: formats, named: \.title)
                .pickerStyle(.menu)
                .accessibilityLabel(AudioEditorWording.formatLabel)
                .modifier(InitialVoiceOverFocusModifier(isTarget: true))
            // The markers as an Audacity label file beside the audio (FMT06);
            // its hint says when there is none to write.
            Toggle(AudioEditorWording.exportLabelsToggle, isOn: $model.exportsLabels)
                .accessibilityHint(
                    model.labelEntries.isEmpty ? AudioEditorWording.exportLabelsNothingHint : AudioEditorWording.exportLabelsHint
                )
            Text(AudioEditorWording.exportButtonHint).secondaryCaption(wraps: true)
            HStack {
                Spacer()
                Button(CommonWording.cancel) { model.sheet = nil }
                    #if os(iOS)
                    .keyboardShortcut(.phoneCancelButton)
                    #else
                    .keyboardShortcut(.cancelAction)
                    #endif
                Button(AudioEditorWording.exportButton, action: chooseDestination)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityHint(AudioEditorWording.exportButtonHint)
            }
        }
        .padding()
        .audioEditorSheetFrame(minWidth: 420)
        #if os(iOS)
        // The system's folder picker; a folder outside the app is reached
        // through the security-scoped URL it returns.
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let folder) = result {
                export(into: folder)
            }
        }
        #endif
    }

    #if os(iOS)
    /// Closes the sheet and exports a new file into `folder`, the folder the
    /// picker returned, holding access to it until the export has ended.
    private func export(into folder: URL) {
        let chosen = format
        let letGoOfFolder = PhoneExportFolder.holdAccess(to: folder)
        let url = AudioEditorExportDestination.file(named: model.exportFileName(for: chosen), in: folder)
        model.sheet = nil
        Task {
            await model.export(as: chosen, to: url)
            letGoOfFolder()
        }
    }
    #endif

    /// Asks where to export to, in a save panel named for the book, then
    /// closes the sheet and exports there. On the iPhone, asks for a folder.
    private func chooseDestination() {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.title = AudioEditorWording.exportTitle
        panel.nameFieldStringValue = model.exportFileName(for: format)
        panel.allowedContentTypes = UTType(filenameExtension: format.fileExtension).map { [$0] } ?? []
        panel.canCreateDirectories = true
        let choice = AudioEditorReplacement(fileExtension: format.fileExtension)
        panel.delegate = choice
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let approved = choice.replacement(at: url)
        let chosen = format
        model.sheet = nil
        Task { await model.export(as: chosen, to: url, replacing: approved) }
        #else
        #if DEBUG
        // A UI test names the folder at launch, since no test can drive the
        // system's picker (`PhoneLaunchRequest.exportFolderVariable`).
        if let folder = PhoneLaunchRequest.exportFolder(ProcessInfo.processInfo.environment) {
            return export(into: folder)
        }
        #endif
        isChoosingFolder = true
        #endif
    }
}

#if os(macOS)
/// Looks at what has the chosen name as Save is pressed, before the panel
/// asks whether to replace it: a file that arrives during the question isn't
/// the one it is about (B469).
@MainActor
final class AudioEditorReplacement: NSObject, NSOpenSavePanelDelegate {
    /// The format's extension, which the panel adds only after the look.
    private let fileExtension: String
    /// What was there, by path: nil for a name that was free.
    private var seen: [String: BookExportService.ItemIdentity?] = [:]

    init(fileExtension: String) {
        self.fileExtension = fileExtension
    }

    /// Looks at each press of Save, not at every letter typed.
    func panel(_ sender: Any, userEnteredFilename filename: String, confirmed: Bool) -> String? {
        if confirmed, let folder = (sender as? NSSavePanel)?.directoryURL { look(at: filename, in: folder) }
        return filename
    }

    /// Looks at `filename` in `folder`, as typed and with the extension.
    func look(at filename: String, in folder: URL) {
        let typed = folder.appendingPathComponent(filename)
        seen = [:]
        for url in [typed, typed.appendingPathExtension(fileExtension)] {
            seen.updateValue(BookExportService.ItemIdentity(ofItemAt: url), forKey: url.path)
        }
    }

    /// The file that the export may replace at `url`, the panel's answer;
    /// nil for a free name, a folder, or a link. A name the panel made up
    /// after the look, such as one with its extension changed, counts as it
    /// is now: the panel has asked about that one itself.
    func replacement(at url: URL) -> BookExportService.ItemIdentity? {
        let file = seen[url.path] ?? BookExportService.ItemIdentity(ofItemAt: url)
        return file?.stamp == nil ? nil : file
    }
}
#endif

/// Where an export goes when a folder was chosen for it and not a file (the
/// iPhone, whose folder picker asks nothing about a file already there): a
/// new file in the folder, so an export never replaces anything.
enum AudioEditorExportDestination {
    /// A file in `folder` that is not there yet: one named `name`, or else
    /// "Harbour Survey 2.m4a", "Harbour Survey 3.m4a", and so on, the number
    /// before the extension. `exists` asks whether a file is there: the file
    /// system, unless a test answers.
    static func file(
        named name: String,
        in folder: URL,
        exists: (URL) -> Bool = { BookExportService.ItemIdentity(ofItemAt: $0) != nil }
    ) -> URL {
        let plain = folder.appendingPathComponent(name)
        guard exists(plain) else { return plain }
        let base = (name as NSString).deletingPathExtension
        let fileExtension = (name as NSString).pathExtension
        // Bounded, so a folder that answers yes to everything ends the search.
        for number in 2...10_000 {
            let numbered = fileExtension.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(fileExtension)" // l10n: no (a file's name with a number, not interface text)
            let candidate = folder.appendingPathComponent(numbered)
            if !exists(candidate) { return candidate }
        }
        return folder.appendingPathComponent("\(base) \(UUID().uuidString).\(fileExtension)") // l10n: no (a file's name, not interface text)
    }
}

// MARK: - Audio Info

/// Audio Info (FR04): the audio's length, its file, the format a save
/// writes, its edits, and whether its original is kept; and what happens
/// to this book's original audio, the global setting first. Each fact is
/// one element VoiceOver reads by its label and value; the policy is a
/// pop-up, where VoiceOver starts, with a stepper for the days when that is
/// the choice. A change applies at once.
struct AudioEditorInfoSheet: View {
    /// The window's model.
    @ObservedObject var model: AudioEditorModel
    /// The days the stepper shows.
    @State private var days: Int

    /// The sheet for `model`.
    init(model: AudioEditorModel) {
        self.model = model
        _days = State(initialValue: model.policyDays)
    }

    var body: some View {
        let session = model.session
        VStack(alignment: .leading, spacing: 10) {
            Text(AudioEditorWording.infoTitle).sectionHeading()
            fact(AudioEditorWording.lengthLabel, AudioEditorWording.spoken(model.duration))
            fact(AudioEditorWording.fileLabel, (session.audioFile as NSString).lastPathComponent)
            fact(AudioEditorWording.savedAsLabel, model.saveFormatName ?? "…")
            fact(AudioEditorWording.editsLabel, AudioEditorWording.edits(session.list.cursor, unsaved: session.hasUnsavedEdits))
            fact(
                AudioEditorWording.originalLabel,
                AudioEditorWording.originalStatus(kept: session.list.original != nil, deletedAt: session.list.originalDeletedAt)
            )
            Divider()
            ChoicePicker(
                AudioEditorWording.policyLabel,
                selection: Binding(
                    get: { model.policyChoice },
                    set: { choice in Task { await model.setPolicy(choice, days: days) } }
                ),
                values: AudioEditorPolicyChoice.allCases
            ) { AudioEditorWording.choiceTitle($0, global: model.globalPolicy) }
            .pickerStyle(.menu)
            .accessibilityLabel(AudioEditorWording.policyLabel)
            .accessibilityHint(AudioEditingSettingsWording.policyHint)
            .modifier(InitialVoiceOverFocusModifier(isTarget: true))
            if model.policyChoice == .deleteAfterDays {
                Stepper(
                    value: Binding(get: { days }, set: { newDays in
                        days = newDays
                        Task { await model.setPolicy(.deleteAfterDays, days: newDays) }
                    }),
                    in: Int(SettingsPolicy.recordingOriginalDays.range.lowerBound)...Int(SettingsPolicy.recordingOriginalDays.range.upperBound)
                ) {
                    Text(AudioEditingSettingsWording.daysTitle(days))
                }
                // A stepper's title does not become its accessibility label.
                .accessibilityLabel(AudioEditingSettingsWording.daysLabel)
                .accessibilityValue(AudioEditingSettingsWording.days(days))
            }
            Text(AudioEditorWording.policyChanged(model.session.policyOverride, global: model.globalPolicy))
                .secondaryCaption(wraps: true)
            HStack {
                Spacer()
                Button(CommonWording.close) { model.sheet = nil }
                    #if os(iOS)
                    .keyboardShortcut(.phoneCancelButton)
                    #else
                    .keyboardShortcut(.cancelAction)
                    #endif
            }
        }
        .padding()
        .audioEditorSheetFrame(minWidth: 460)
    }

    /// One fact: its label and value, read by VoiceOver as one element.
    private func fact(_ label: String, _ value: String) -> some View {
        Text(AudioEditorWording.labeled(label, value))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
    }
}
