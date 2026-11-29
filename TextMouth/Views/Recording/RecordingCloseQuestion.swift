import Foundation

// Shared by the Mac's Record window, which asks in a sheet as it closes or
// TextMouth quits (`RecordingWindowController`), and the iPhone's New
// Recording screen, which asks in an alert as it is closed (`PhoneRecordSheet`).

/// The question asked before the Record window closes, or TextMouth quits.
struct CloseQuestion: Equatable {
    /// The question.
    let title: String
    /// What each answer does.
    let explanation: String
    /// The first, default answer: save.
    let saveButton: String

    /// The question for `need`, or nil when closing needs none.
    init?(need: RecordingWindowModel.CloseNeed) {
        switch need {
        case .nothing:
            return nil
        case .stopOrDiscard:
            title = RecordingWording.closeWhileRecordingQuestion
            explanation = RecordingWording.closeWhileRecordingExplanation
            saveButton = RecordingWording.stopAndSaveButton
        case .saveOrDiscard:
            title = RecordingWording.closeWithUnsavedQuestion
            explanation = RecordingWording.closeWithUnsavedExplanation
            saveButton = RecordingWording.saveButton
        }
    }
}
