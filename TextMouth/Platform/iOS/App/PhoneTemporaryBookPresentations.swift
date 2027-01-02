import SwiftUI

/// The question about a temporary book whose reader has closed (FR131), over whichever screen shows: Save to Library,
/// once something can save, Delete, and Cancel, which goes back into the book. On the iPhone a reader closes before
/// anybody could be asked, so the book waits on the disk for this answer.
struct PhoneTemporaryBookQuestion: ViewModifier {
    /// The session whose closed temporary books are asked about, the first one first.
    @ObservedObject var session: PhoneSession

    func body(content: Content) -> some View {
        let asked = session.temporaryBookQuestions.first
        content.phoneAlert(
            asked.map { TemporaryBookWording.closeQuestion(title: $0.title) } ?? "",
            // An answer takes the book off the list, which is what closes the alert.
            isPresented: Binding(get: { asked != nil }, set: { _ in }),
            presenting: asked
        ) { book in
            if session.savesTemporaryBooks {
                Button(TemporaryBookWording.saveToLibrary) { session.answerTemporaryBookQuestion(about: book.id, .save) }
            }
            Button(CommonWording.delete, role: .destructive) { session.answerTemporaryBookQuestion(about: book.id, .delete) }
            Button(CommonWording.cancel, role: .cancel) { session.answerTemporaryBookQuestion(about: book.id, .cancel) }
        } message: { book in
            Text(TemporaryBookWording.closeMessage(changed: session.temporaryBookIsChanged(book.id)))
        }
    }
}
