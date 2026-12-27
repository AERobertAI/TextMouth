import Foundation

// ReaderViewModel+ScanQuestion.swift: what a reader asks about the pages of
// the scan it opened, and what the answer does (B225, FU98).

extension ReaderViewModel {
    /// Looks, once, as the opened book shows, for something to ask about its
    /// pages (`LibraryViewModel.scanQuestion(about:access:)`). A book that
    /// plays by itself as it opens, or that the listener has started by then,
    /// is asked about the next time it opens: no alert comes over a book being heard.
    func lookForScanQuestion() {
        guard HeldTextReading.formats.contains(book.format), !playsOrWillPlayOn else { return }
        Task { [weak self, libraryViewModel, id = book.id] in
            let question = await libraryViewModel.scanQuestion(about: id)
            guard let self, !hasClosed, !playsOrWillPlayOn else { return }
            scanQuestion = question
        }
    }

    /// Read Again: the pages are read in the background while the book can be
    /// played, and the listener hears how it ended. Pages with less text are
    /// asked about at once in a silent book, and otherwise as it next opens.
    /// The listener hears of a question that waits, also in a window behind another.
    @discardableResult
    func readScanAgain() -> Task<Void, Never> {
        Task { [weak self, libraryViewModel, id = book.id] in
            let ending = await libraryViewModel.readScanAgain(id)
            guard let self, !hasClosed else { return }
            switch ending {
            case .ended(let message): announceToVoiceOverAfterCurrentSpeech(message)
            case .lessText(let pages):
                if playsOrWillPlayOn {
                    announceToVoiceOverAfterCurrentSpeech(ScanReadingWording.asksLater(1))
                } else {
                    scanQuestion = .lessText(pages)
                    if isBehindAnotherWindow {
                        announceToVoiceOverAfterCurrentSpeech(ScanReadingWording.questionOpen(in: book.title))
                    }
                }
            case .stopped: break
            }
        }
    }

    /// Whether the listener is in another window than the book's, or another
    /// app, where VoiceOver reads no alert of it. Never on the iPhone, whose reader has no window of its own.
    private var isBehindAnotherWindow: Bool {
        hostWindow.map { !ImportDecisionPresenter.userIsIn($0) } ?? false
    }

    /// Leave As It Is: the book isn't asked about again until scans are read better still.
    @discardableResult
    func leaveScan() -> Task<Void, Never> {
        Task { [libraryViewModel, id = book.id] in await libraryViewModel.leaveScan(id) }
    }

    /// Gives the book the `text` chosen for its poorer pages, nil for none, and says what was done.
    @discardableResult
    func settle(_ pages: PoorerPagesQuestion, with text: HeldTextReading.Text?) -> Task<Void, Never> {
        Task { [weak self, libraryViewModel] in
            let outcome = await libraryViewModel.settle(pages, with: text)
            if let message = outcome.message { self?.announceToVoiceOverAfterCurrentSpeech(message) }
        }
    }
}
