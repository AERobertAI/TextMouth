import AppKit
import SwiftUI
import TextMouthExport

/// Kept Copies on the Mac (FU104): the iPhone's list (`PhoneKeptCopies`), with the same model, words and questions. Each
/// row is one pop-up menu, so VoiceOver reads it whole, and its commands are the row's VoiceOver actions too. Where the
/// iPhone shares a copy, the Mac exports it to a folder.
struct KeptCopiesSheet: View {
    typealias Words = KeptCopyWording
    @StateObject private var model: KeptCopiesModel
    @State private var confirmations = SheetConfirmations()
    @Environment(\.dismiss) private var dismiss

    init(book: Book, library: LibraryViewModel) {
        _model = StateObject(wrappedValue: KeptCopiesModel(book: book, library: library))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Words.title).sectionHeading()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.copies) { copy in
                        Self.row(copy.label, commands: commands(for: copy), isWorking: model.isWorking)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            OperationFailureNotice(message: model.problem)
            if model.isWorking { SheetWorkIndicator(label: Words.working) }
            HStack {
                Spacer()
                Button(CommonWording.done) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isWorking)
            }
        }
        .padding()
        .frame(width: 560, height: 360)
        // As the list closes, VoiceOver goes back to the button it was opened from, as on the iPhone (the user's answer to
        // question 17). No control here is marked, so nothing is asked as the list opens.
        .background { VoiceOverFocus(returnsVoiceOverOnClose: true) }
        .background(confirmations.windowObserver)
        .onDisappear(perform: confirmations.close)
        .task {
            await model.reload()
            // The last copy went since the row was drawn. After a deletion here, the list stays open.
            if model.copies.isEmpty, !Task.isCancelled {
                // Said once the list has closed: VoiceOver's return to Book Settings would cut it off.
                VoiceOverAnnouncer.announceAfterSheetCloses(Words.unavailable, from: nil)
                dismiss()
            }
        }
        .alertWithSafeKeys(
            model.question?.title ?? "", message: model.question?.message ?? "",
            isPresented: Binding(get: { model.question != nil }, set: { if !$0 { model.question = nil } }),
            cancel: CommonWording.cancel, answer: model.question?.answer ?? "", isDestructive: model.question?.isDeleting ?? false
        ) { [model, request = model.question] in
            if let request { Self.say(in: model) { await model.carryOut(request) } }
        }
    }

    /// The row of a kept copy. While a command runs, keep the name in place but offer no second command, either in
    /// the menu or as a VoiceOver action. The model can only carry out one answer at a time.
    static func row(_ label: String, commands: [VoiceOverAction], isWorking: Bool) -> some View {
        Menu(label) {
            ForEach(Array(commands.enumerated()), id: \.offset) { _, command in Button(command.name, action: command.perform) }
        }
        .voiceOverActions(isWorking ? [] : commands)
        .disabled(isWorking)
        .help(label)
    }

    /// What can be done with `copy`, in the iPhone's order.
    private func commands(for copy: KeptCopiesModel.Copy) -> [VoiceOverAction] {
        var commands = [VoiceOverAction(BookExportWording.commandTitle) { export(copy) }]
        if model.canPutBack(copy) {
            commands.append(VoiceOverAction(RemovalText.withEllipsis(Words.putBack)) { model.question = .init(copy: copy, isDeleting: false) })
        }
        commands.append(VoiceOverAction(LibraryViewsSettingsWording.deleteAction) { model.question = .init(copy: copy, isDeleting: true) })
        return commands
    }

    /// Asks for a folder, and copies the files of `copy` there.
    private func export(_ copy: KeptCopiesModel.Copy) {
        let panel = BookExportModel.makeDestinationPanel(startingIn: BookExportModel.defaultDestination).makePanel()
        // The panel's answer can arrive after this list has closed.
        panel.present(on: NSApp.keyWindow) { [model, confirm = confirmations.say] response in
            guard response == .OK, let folder = panel.url else { return }
            Self.say(in: model, confirming: confirm) { await model.export(copy, to: folder) }
        }
    }

    /// Runs `command` on `model`'s copies, and has VoiceOver say what it came to. A failure is said as the sheet shows it,
    /// and the list is looked at again, since a copy may have changed or gone.
    ///
    /// Every command here follows a question or a folder panel, and a deletion is over before that has closed. VoiceOver's
    /// landing back in the list would cut off words said at once (REV11 F6), so they wait for it, as the iPhone's do.
    /// - Returns: The work, for a test to wait for.
    @discardableResult
    static func say(
        in model: KeptCopiesModel, confirming confirm: (@MainActor (String) -> Void)? = nil,
        _ command: @escaping @MainActor () async -> String?
    ) -> Task<Void, Never> {
        // Only an export's success is a plain confirmation. Put Back can
        // warn about losing a transcript, and Delete reports a removal.
        Task {
            if let said = await command() {
                if let confirm { confirm(said) }
                else { VoiceOverAnnouncer.announceAfterSheetCloses(said, from: nil) }
            } else if let problem = model.problem {
                VoiceOverAnnouncer.announceAfterSheetCloses(problem, from: nil)
                await model.reload()
            }
        }
    }
}
