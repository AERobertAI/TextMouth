import TextMouthBase

/// What TextMouth asks and says about scans whose pages it read again, or
/// could, alike in both apps: whether to read one again as it opens (FU98),
/// and which text a book is to have when pages came back with less text than
/// before (B225).
enum ScanReadingWording {

    // MARK: What a Reader Asks

    /// The title of `question`.
    static func title(of question: ScanQuestion) -> String {
        switch question {
        case .readAgain:
            // Translators: Alert title on opening a scanned book recognized by an older TextMouth.
            InterfaceText.line("scanReading.readAgain.title", "Read This Book's Pages Again?")
        case .lessText: lessTextTitle
        }
    }

    /// The message of `question`, asked about the book titled `bookTitle`.
    static func message(of question: ScanQuestion, bookTitle: String) -> String {
        switch question {
        case .readAgain:
            // Translators: Message of "Read This Book's Pages Again?" alert. Match reader's Play button. %@: book title.
            InterfaceText.line("scanReading.readAgain.message", "TextMouth will look for missed text on the scanned pages of “\(bookTitle)”. You can press Play at once. Closing the book stops the check without changing the text.")
        case .lessText(let pages): lessTextMessage(pages)
        }
    }

    static var readAgainButton: String {
        // Translators: Button in "Read This Book's Pages Again?" alert: run text recognition on scanned pages again.
        InterfaceText.line("scanReading.readAgain.read", "Read Again")
    }

    static var leaveButton: String {
        // Translators: Button in "Read This Book's Pages Again?" alert: keeps current text, does not ask again.
        InterfaceText.line("scanReading.readAgain.leave", "Leave As It Is")
    }

    // MARK: Pages With Less Text

    static var lessTextTitle: String {
        // Translators: Alert title after re-running text recognition when some scanned pages have less text.
        InterfaceText.line("scanReading.lessText.title", "Some Pages Came Back With Less Text")
    }

    /// The question's message: how many pages, of which book or books, and what each button does.
    static func lessTextMessage(_ question: PoorerPagesQuestion) -> String {
        var sentences: [String]
        if question.scans.count == 1, let scan = question.scans.first {
            sentences = [
                // Translators: First sentence of "Some Pages Came Back With Less Text" for one book. %1$lld: pages. %2$@: book title.
                InterfaceText.line("scanReading.lessText.pagesOfBook", "\(number: question.pagesWithLess) pages of “\(scan.title)” came back with less text than before."),
            ]
        } else {
            sentences = [
                // Translators: First sentence of "Some Pages Came Back With Less Text" for several books; books sentence follows. %lld: pages.
                InterfaceText.line("scanReading.lessText.pages", "\(number: question.pagesWithLess) pages came back with less text than before."),
                // Translators: Second sentence of "Some Pages Came Back With Less Text". "They": pages. %1$lld: book count. %2$@: quoted titles.
                InterfaceText.line("scanReading.lessText.books", "They are in \(number: question.scans.count) books: \(LibraryTransitionWording.quotedTitles(question.scans.map(\.title), shorteningLongTitles: true))."),
            ]
        }
        // Translators: Last lines of "Some Pages Came Back With Less Text" alert, explaining its three buttons in order.
        sentences.append(InterfaceText.line("scanReading.lessText.choices", "Nothing has changed yet. You can take the new text but keep the old text where there was more, take all of the new text, or change nothing."))
        return SentenceWording.joined(sentences)
    }

    /// The button for a `text` of the new reading, or for neither.
    static func lessTextButton(_ text: HeldTextReading.Text?) -> String {
        switch text {
        case .betterPages:
            // Translators: Button in "Some Pages Came Back With Less Text" alert: keeps old text on shorter pages.
            InterfaceText.line("scanReading.lessText.betterPages", "Use Better Pages")
        case .whole:
            // Translators: Button in "Some Pages Came Back With Less Text" alert: takes all new text.
            InterfaceText.line("scanReading.lessText.whole", "Use All New Text")
        case nil:
            // Translators: Button in "Some Pages Came Back With Less Text" alert: keeps all old text.
            InterfaceText.line("scanReading.lessText.nothing", "Change Nothing")
        }
    }

    /// A Mac reader has already asked, but another window is in front of it.
    static func questionOpen(in title: String) -> String {
        // Translators: Announcement when the less-text alert is already open in another window. %@: book title.
        InterfaceText.line("scanReading.lessText.questionOpen", "A question about pages with less text is open in “\(title)”.")
    }

    /// What Redo Text Extraction adds to what it did when it can't ask at once
    /// about the `count` books that wait for an answer.
    static func asksLater(_ count: Int) -> String {
        // Translators: Announcement after Redo Text Extraction when outside Settings. %lld: affected books.
        InterfaceText.line("scanReading.lessText.asksLater", "\(number: count) books came back with less text on some pages, and keep their text until you choose. TextMouth asks when you open one.")
    }

    /// What was done, once the listener has chosen one of the new texts for `count` books.
    static func tookNewText(_ count: Int) -> String {
        // Translators: Announcement after "Some Pages Came Back With Less Text" completes. %lld: books updated.
        InterfaceText.line("scanReading.lessText.done", "\(number: count) books now have the new text.")
    }
}
