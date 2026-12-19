import Combine
import SwiftUI

/// What the import slice presents over every screen: the Add to Library sheet,
/// when the Library asks for it (`PhoneImportCopier.showAddToLibrary(at:)`),
/// the import question waiting, which can't be swiped away, and the question
/// of a protected or large archive being imported. The progress
/// card isn't here: it sits at the top of the Library's list
/// (`PhoneImportProgressCard`), as the spec places it.
///
/// It starts the process's copier as the root first appears, which takes the
/// files other apps send from then on.
struct PhoneImportPresentations: ViewModifier {
    /// Only the screen on top restores focus, and only after the final
    /// answer. The next alert or question has its own landing.
    static let passwordSheetClosed = PassthroughSubject<PhoneRoute?, Never>()

    /// The app's one model.
    let model: PhoneAppModel
    /// The process's copier, whose requests and questions are presented.
    @ObservedObject private var copier: PhoneImportCopier

    /// The presentations over `model`.
    init(model: PhoneAppModel) {
        self.model = model
        copier = PhoneImportCopier.shared
    }

    func body(content: Content) -> some View {
        content
            // A question that arose while this sheet showed couldn't be
            // presented over it; it is offered again once the sheet is gone. So is the Add Feed sheet, when the
            // sheet's Add Feed… chose it, and the New Recording screen, when New Recording… did (FR53).
            .sheet(item: $copier.addToLibraryFolder, onDismiss: {
                copier.presentQuestionAgain()
                PhoneFeedsHub.shared.showRequestedAddFeed(in: model.library)
                PhoneAddFromURLHub.shared.showRequested(in: model.library)
                PhoneNewFromTextHub.shared.showRequested()
                RecordingWindowController.shared.showRequested()
            }) { request in
                PhoneAddToLibrarySheet(request: request, copier: copier)
            }
            // An offer to transcribe accepted in the question's sheet opens the Transcribe Audio sheet once this one
            // has gone, and no other question waits (DR27).
            .sheet(item: questionBinding, onDismiss: {
                PhoneTranscriptionHub.shared.showAcceptedOffer(in: model.library, questionWaiting: copier.question != nil)
            }, content: { question in
                PhoneImportQuestionSheet(question: question) { answer in
                    await copier.answer(question, with: answer)
                }
            })
            // A protected or large archive's question, which its import
            // waits on (FR65, FR66), in the panel the Mac shows.
            .importPasswordSheet(for: model.library) {
                guard !model.library.hasWaitingImportPresentation, !model.library.isAlertUp,
                      model.library.listenerPlace() == .library else { return }
                Self.passwordSheetClosed.send(model.path.last)
            }
            // The Add from URL sheet, when the Add to Library sheet's row chose it (FR67).
            .modifier(PhoneAddFromURLPresentation())
            // The New Book from Text screen, when the Add to Library sheet's row chose it (FR85).
            .modifier(PhoneNewFromTextPresentation(library: model.library))
            .onAppear {
                copier.rootAppeared()
            }
    }

    /// The question to present. Only an answer settles a question, which the
    /// copier then hears from the library, so the sheet's own attempts to
    /// clear it are ignored.
    private var questionBinding: Binding<PhoneImportQuestion?> {
        Binding(get: { copier.question }, set: { _ in })
    }
}

extension View {
    /// The import slice's presentations, over this view.
    func phoneImportPresentations(_ model: PhoneAppModel) -> some View {
        modifier(PhoneImportPresentations(model: model))
    }
}
