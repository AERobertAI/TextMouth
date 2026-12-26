import SwiftUI

/// The question about a scan's pages over the phone's reader (B225, FU98), the
/// Mac's (`ReaderScanQuestionAlert`) in its words. It reads the question from
/// the session's snapshot, as `PhoneReaderErrorAlert` reads the error.
struct PhoneScanQuestionAlert: ViewModifier {
    /// The question to ask, or nil for none.
    let question: ScanQuestion?
    /// The reader that asks, and does what a button says.
    let reader: ReaderViewModel?
    /// Called once the alert has closed.
    let closed: @MainActor () -> Void

    func body(content: Content) -> some View {
        content.phoneAlert(
            question.map(ScanReadingWording.title(of:)) ?? "",
            isPresented: Binding(get: { question != nil }, set: { if !$0 { close() } }),
            presenting: question
        ) { question in
            ScanQuestionButtons(question: question, reader: reader)
        } message: { question in
            Text(ScanReadingWording.message(of: question, bookTitle: reader?.book.title ?? ""))
        }
    }

    /// The alert has closed, by a button or by the system, which leaves the question for the next opening.
    private func close() {
        reader?.scanQuestion = nil
        closed()
    }
}
