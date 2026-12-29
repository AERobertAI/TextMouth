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
    /// Where VoiceOver goes after the last deletion; nil until the first.
    @State private var landing: Landing?
    @Environment(\.dismiss) private var dismiss

    /// Where VoiceOver goes after a deletion, and what it says there (B326).
    private struct Landing {
        /// The copy whose row that is; nil for Done, once no copy is left.
        let copy: URL?
        /// How many deletions there have been, since one row can be the place twice.
        let number: Int
        /// What VoiceOver says once it is there.
        let said: String
    }

    init(book: Book, library: LibraryViewModel) {
        _model = StateObject(wrappedValue: KeptCopiesModel(book: book, library: library))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Words.title).sectionHeading()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.copies) { copy in
                        Self.row(Words.row(copy), commands: commands(for: copy), isWorking: model.isWorking)
                            .modifier(landingMark(on: copy.id))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            OperationFailureNotice(message: model.problem)
            if model.isWorking || model.isLoading { SheetWorkIndicator(label: Words.working) }
            HStack {
                Spacer()
                Button(CommonWording.done) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isWorking)
                    .modifier(landingMark(on: nil))
            }
        }
        .padding()
        .frame(width: 560, height: 360)
        // As the list closes, VoiceOver goes back to the button it was opened from, as on the iPhone (the user's answer to
        // question 17). No control here is marked before a deletion, so nothing is asked as the list opens.
        .background { VoiceOverFocus(returnsVoiceOverOnClose: true) }
        .background(confirmations.windowObserver)
        .onDisappear(perform: confirmations.close)
        .onDisappear(perform: model.stop)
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
        ) { [model, request = model.question, stillOpen = confirmations.stillOpen] in
            guard let request else { return }
            let goesOn = request.isDeleting ? goOn(from: request.copy.id, while: stillOpen) : nil
            Self.say(in: model, confirming: goesOn) { await model.carryOut(request) }
        }
    }

    /// What follows the deletion of the copy `id`, given the words about it: VoiceOver goes to the next copy, to the one before
    /// after the last in the list, or to Done after the only one, and then says the words (B326). The iPhone's list does the
    /// same, with its title for Done.
    ///
    /// It waits for the question to close, and for VoiceOver to come back by itself, as after any sheet. Where the list has
    /// closed meanwhile (`stillOpen`), the words are said all the same, since the copy is gone.
    private func goOn(from id: URL, while stillOpen: @escaping @MainActor () -> Bool) -> @MainActor (String) -> Void {
        { [before = model.copies] said in
            VoiceOverAnnouncer.afterSheetCloses {
                guard stillOpen() else { return VoiceOverAnnouncer.announceAfterSheetCloses(said, from: nil) }
                landing = Landing(copy: model.returnRow(for: id, before: before), number: (landing?.number ?? 0) + 1, said: said)
            }
        }
    }

    /// Marks the row of `copy`, or Done for nil, as VoiceOver's place, if it is the one after the last deletion.
    ///
    /// The words about the deletion come at medium priority, after the name of what VoiceOver has come to: at high priority
    /// they cut that name off after 0.6 seconds, 18 of 18 on GitHub's Mac.
    private func landingMark(on copy: URL?) -> InitialVoiceOverFocusModifier {
        guard let landing, landing.copy == copy else { return InitialVoiceOverFocusModifier(isTarget: false) }
        return InitialVoiceOverFocusModifier(isTarget: true, request: landing.number, afterArrival: {
            VoiceOverAnnouncer.announce(landing.said, priority: .medium)
        })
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
        var commands: [VoiceOverAction] = []
        if copy.audio?.canBeHeard == true {
            commands.append(VoiceOverAction(Words.playOrStop(isPlaying: model.playing == copy.id)) {
                let play = model.requestPlayOrStop(copy)
                Self.say(in: model) {
                    await play.value
                    return nil
                }
            })
        }
        commands.append(VoiceOverAction(BookExportWording.commandTitle) { export(copy) })
        if model.canPutBack(copy) {
            commands.append(VoiceOverAction(RemovalText.withEllipsis(Words.putBack)) { model.ask(about: copy, isDeleting: false) })
        }
        if copy.audio?.hold == nil {
            commands.append(VoiceOverAction(LibraryViewsSettingsWording.deleteAction) { model.ask(about: copy, isDeleting: true) })
        }
        return commands
    }

    /// Asks for a folder, and copies the files of `copy` there.
    private func export(_ copy: KeptCopiesModel.Copy) {
        model.stop()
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
    /// Every command here but Play follows a question or a folder panel, and a deletion is over before that has closed.
    /// VoiceOver's landing back in the list would cut off words said at once (REV11 F6), so they wait for it, as the iPhone's
    /// do.
    /// - Parameter confirm: Says a success its own way: an export's only while the list is open, a deletion's once VoiceOver
    ///   has gone on (`goOn(from:while:)`).
    /// - Returns: The work, for a test to wait for.
    @discardableResult
    static func say(
        in model: KeptCopiesModel, confirming confirm: (@MainActor (String) -> Void)? = nil,
        _ command: @escaping @MainActor () async -> String?
    ) -> Task<Void, Never> {
        // Only an export's success is a plain confirmation, which the list's
        // closing retires. Put Back can warn about losing a transcript, and
        // Delete reports a removal.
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
