import SwiftUI

/// What transcription presents over every iPhone screen (DR27): the Transcribe Audio sheet, the Clean Up sheet (FR96),
/// and one alert for the question before Delete Transcript, the question before a file's transcript replaces the book's
/// own, and the notice saying why a command did nothing. The Mac's windows show the same on themselves
/// (`TranscriptionPresentation`); the phone has one window, so the root shows them for every screen, and the Library's
/// rows and the reader's Book Actions only hand their commands to the hub (`PhoneTranscriptionHub`).
///
/// One alert modifier serves the three, as the Library's own does (`PhoneLibraryAlert`), so the root holds as few
/// presentations as it can. Attach Transcript…'s file picker is not among them: the reader, the one screen that offers
/// the command, holds it (`PhoneTranscriptAttachPicker`), since a system file dialog at the root would sit above every
/// other screen's own (Settings' Sync and Export Interface Text…), and SwiftUI is not known to keep two of them working
/// in one view hierarchy.
struct PhoneTranscriptionPresentations: ViewModifier {
    /// The app's model, whose library the commands work on.
    let model: PhoneAppModel
    /// What is presented, shared with every screen.
    @ObservedObject private var presenter: TranscriptionPresenter
    /// The hub, told when what it showed has closed. Not observed: its card's progress changes nothing here.
    private let hub = PhoneTranscriptionHub.shared

    /// The presentations over `model`.
    init(model: PhoneAppModel) {
        self.model = model
        presenter = PhoneTranscriptionHub.shared.presenter
    }

    func body(content: Content) -> some View {
        content
            // A question that arose while a sheet showed couldn't be presented over it: it is offered again once the
            // sheet is gone, as after the Add to Library sheet.
            .sheet(item: $presenter.sheet, onDismiss: { sheetClosed() }, content: { sheet in
                PhoneTranscribeSheet(model: sheet)
            })
            .sheet(item: $presenter.cleanup, onDismiss: { sheetClosed() }, content: { sheet in
                PhoneTranscriptCleanupSheet(model: sheet)
            })
            .phoneAlert(alert?.title ?? "", isPresented: isShowingAlert, presenting: alert) { shown in
                switch shown {
                case .deletion(let request):
                    Button(TranscriptionWording.deleteButtonTitle, role: .destructive) {
                        Task { await presenter.deleteConfirmed(request) }
                    }
                    Button(TranscriptionWording.cancelTitle, role: .cancel) {}
                case .replacement(let request):
                    Button(TranscriptionWording.replaceButtonTitle, role: .destructive) {
                        Task { await presenter.replaceConfirmed(request) }
                    }
                    Button(TranscriptionWording.cancelTitle, role: .cancel) {}
                case .notice:
                    Button(TranscriptionWording.okTitle, role: .cancel) {}
                }
            } message: { shown in
                Text(shown.message)
            }
            .onAppear {
                PhoneTranscriptionHub.shared.listen(to: model.library)
            }
    }

    // MARK: - The Alert

    /// The alert to show: the notice first, since it says why what was asked did nothing, then the two questions.
    private var alert: PhoneTranscriptionAlert? {
        PhoneTranscriptionAlert(notice: presenter.notice, deletion: presenter.deletion, replacement: presenter.attachReplacement)
    }

    /// Whether the alert shows; dismissing it forgets what it showed, as each of the Mac's three alerts does, and a
    /// question dismissed without its button answers no.
    private var isShowingAlert: Binding<Bool> {
        Binding(
            get: { alert != nil },
            set: { isPresented in
                guard !isPresented, let shown = alert else { return }
                switch shown {
                case .notice: presenter.notice = nil
                case .deletion: presenter.deletion = nil
                case .replacement: presenter.attachReplacement = nil
                }
                // A turn later, once a button's own work has had its say (Delete clears its question itself).
                DispatchQueue.main.async { hub.presentationClosed() }
            }
        )
    }

    // MARK: - The Sheet

    /// A sheet of the hub's has closed: focus returns to its book's row or control, an import question that waited
    /// behind it is offered again, and an offer accepted meanwhile opens its sheet.
    private func sheetClosed() {
        hub.presentationClosed()
        PhoneImportCopier.shared.presentQuestionAgain()
        hub.showAcceptedOffer(in: model.library, questionWaiting: PhoneImportCopier.shared.question != nil)
    }
}

extension View {
    /// Transcription's presentations, over this view.
    func phoneTranscriptionPresentations(_ model: PhoneAppModel) -> some View {
        modifier(PhoneTranscriptionPresentations(model: model))
    }
}

// MARK: - Attach Transcript's Picker

/// Attach Transcript…'s file picker (DR27): the Files app's picker, for the Mac's kinds of transcript file, shown while
/// the hub names a book for it (`PhoneTranscriptionHub.attachChoice`). The file chosen is attached through the Mac's
/// presenter, whose questions and notices the root shows.
///
/// It hangs on the reader, the one screen whose Book Actions offer the command, on an element of its own, apart from
/// the reader's sheets and alerts, as Settings hangs Sync's picker apart from its file exporter: SwiftUI is not known
/// to keep two of the system's file dialogs working on one view, or in one view hierarchy.
struct PhoneTranscriptAttachPicker: ViewModifier {
    /// The library the file's transcript is saved into.
    let library: LibraryViewModel
    /// The hub, whose picker's book is observed.
    @ObservedObject private var hub = PhoneTranscriptionHub.shared

    func body(content: Content) -> some View {
        content.background {
            Color.clear
                .fileImporter(
                    isPresented: isChoosingFile,
                    allowedContentTypes: TranscriptAttachments.fileTypes,
                    allowsMultipleSelection: false
                ) { result in
                    fileChosen(result)
                }
        }
    }

    /// Whether the file picker shows; closing it forgets the book it was for, once the file it gave has been taken.
    private var isChoosingFile: Binding<Bool> {
        Binding(
            get: { hub.attachChoice != nil },
            set: { isPresented in
                guard !isPresented else { return }
                // The book stays with the hub for the file the picker gives (`takeAttachBook()`).
                hub.attachChoice = nil
                // A turn later, once a file given has begun to be attached: its own end returns focus then.
                DispatchQueue.main.async { hub.presentationClosed() }
            }
        )
    }

    /// The picker gave `result` for the book it was opened for: a file is attached, and a cancellation leaves the book
    /// as it was. A failure of the picker itself is said in the Mac's notice.
    private func fileChosen(_ result: Result<[URL], Error>) {
        guard let book = hub.takeAttachBook() else { return }
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            Task {
                await hub.attach(fileAt: url, to: book, in: library)
                hub.presentationClosed()
            }
        case .failure(let error):
            hub.presenter.notice = TranscriptionNotice(
                title: TranscriptionWording.attachNoticeTitle,
                message: error.localizedDescription
            )
        }
    }
}

extension View {
    /// Attach Transcript…'s file picker, on this view, attaching into `library`.
    func phoneTranscriptAttachPicker(library: LibraryViewModel) -> some View {
        modifier(PhoneTranscriptAttachPicker(library: library))
    }
}

// MARK: - Joining the Hub to the App

/// Gives transcription's hub what the iPhone app has for it, once, at launch (DR27): the system's continued task, the
/// life cycle's holds, and word of the app becoming active and leaving the screen.
@MainActor
enum PhoneTranscriptionWiring {
    /// Joins the app's hub to `model`.
    static func install(on model: PhoneAppModel) {
        let hub = PhoneTranscriptionHub.shared
        // A transcription goes on with the phone locked, shown on the Lock Screen, as a book's export does.
        hub.tasking = .platform
        hub.beginHold = { [lifeCycle = model.lifeCycle] name in lifeCycle.beginHold(name) }
        // Progress is read on request on the iPhone, from the sheet, the card, or the Live Activity: only a
        // transcription's start and end are said.
        TranscriptionJobCenter.shared.announcesMilestones = false
        model.lifeCycle.onDidBecomeActive { [weak hub, weak model] in
            guard let hub, let model else { return }
            hub.appChanged(isActive: true)
            // Another device that shares the library may have transcribed a book meanwhile.
            hub.lookForTranscripts(in: model.library)
        }
        model.lifeCycle.onDidEnterBackground { [weak hub] in
            hub?.appChanged(isActive: false)
        }
    }
}
