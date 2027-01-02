import SwiftUI

/// The questions about temporary books (FR131), over whichever screen shows.
///
/// One comes after a book's reader has closed: Save to Library, once something can save, Delete, and Cancel, which goes back
/// into the book. On the iPhone a reader closes before anybody could be asked, so the book waits on the disk for this answer.
/// The other comes as a book is saved that the library has a copy of: whether to keep both.
struct PhoneTemporaryBookQuestion: ViewModifier {
    /// The session whose temporary books are asked about, in each list the first one first.
    @ObservedObject var session: PhoneSession

    func body(content: Content) -> some View {
        let asked = session.temporaryBookQuestions.first
        let saved = session.keepBothQuestions.first
        content.phoneAlert(
            asked.map { TemporaryBookWording.closeQuestion(title: $0.title) } ?? "",
            // An answer takes the book off the list, which is what closes the alert.
            isPresented: Binding(get: { asked != nil }, set: { _ in }),
            presenting: asked, about: asked?.id
        ) { book in
            if session.savesTemporaryBooks {
                Button(TemporaryBookWording.saveToLibrary) { session.answerTemporaryBookQuestion(about: book.id, .save) }
            }
            Button(CommonWording.delete, role: .destructive) { session.answerTemporaryBookQuestion(about: book.id, .delete) }
            Button(CommonWording.cancel, role: .cancel) { session.answerTemporaryBookQuestion(about: book.id, .cancel) }
        } message: { book in
            Text(TemporaryBookWording.closeMessage(changed: session.temporaryBookIsChanged(book.id)))
        }
        .phoneAlert(
            ImportDecisionWording.duplicateTitle,
            isPresented: Binding(get: { saved != nil }, set: { _ in }),
            presenting: saved, about: saved?.book.id
        ) { _ in
            Button(ImportDecisionChoiceWording.keepBoth.title) { session.answerKeepBothQuestion(keepsBoth: true) }
            Button(CommonWording.cancel, role: .cancel) { session.answerKeepBothQuestion(keepsBoth: false) }
        } message: { question in
            Text(TemporaryBookWording.keepBothQuestion(title: question.book.title, existing: question.existing.title))
        }
    }
}
