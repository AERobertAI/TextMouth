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
            // Translators: Title of the question asked as a scanned book opens whose text an older TextMouth recognized.
            InterfaceText.line("scanReading.readAgain.title", "Read This Book's Pages Again?")
        case .lessText: lessTextTitle
        }
    }

    /// The message of `question`, asked about the book titled `bookTitle`.
    static func message(of question: ScanQuestion, bookTitle: String) -> String {
        switch question {
        case .readAgain:
            // Translators: Message of the question titled "Read This Book's Pages Again?". %@ is the book's title. Its buttons are Read Again and Leave As It Is. "Play" is the reader's Play button.
            InterfaceText.line("scanReading.readAgain.message", "TextMouth will look for missed text on the scanned pages of “\(bookTitle)”. You can press Play at once. Closing the book stops the check without changing the text.")
        case .lessText(let pages): lessTextMessage(pages)
        }
    }

    static var readAgainButton: String {
        // Translators: Button of the question titled "Read This Book's Pages Again?": text recognition reads the scanned pages again.
        InterfaceText.line("scanReading.readAgain.read", "Read Again")
    }

    static var leaveButton: String {
        // Translators: Button of the question titled "Read This Book's Pages Again?": the book keeps the text it has, and the question isn't asked again.
        InterfaceText.line("scanReading.readAgain.leave", "Leave As It Is")
    }

    // MARK: Pages With Less Text

    static var lessTextTitle: String {
        // Translators: Title of a question: scanned books were read again by text recognition, and some of their pages have less text than before.
        InterfaceText.line("scanReading.lessText.title", "Some Pages Came Back With Less Text")
    }

    /// The question's message: how many pages, of which book or books, and what each button does.
    static func lessTextMessage(_ question: PoorerPagesQuestion) -> String {
        var sentences: [String]
        if question.scans.count == 1, let scan = question.scans.first {
            sentences = [
                // Translators: First sentence of the question titled "Some Pages Came Back With Less Text", about one book. %1$lld is how many pages; %2$@ is the book's title.
                InterfaceText.line("scanReading.lessText.pagesOfBook", "\(number: question.pagesWithLess) pages of “\(scan.title)” came back with less text than before."),
            ]
        } else {
            sentences = [
                // Translators: First sentence of the question titled "Some Pages Came Back With Less Text", about several books. %lld is how many pages. A sentence follows that says in which books.
                InterfaceText.line("scanReading.lessText.pages", "\(number: question.pagesWithLess) pages came back with less text than before."),
                // Translators: Second sentence of the question titled "Some Pages Came Back With Less Text". "They" are the pages. %1$lld is how many books, and %2$@ their titles in quotes, such as “A”, “B”, “C”, and 2 more.
                InterfaceText.line("scanReading.lessText.books", "They are in \(number: question.scans.count) books: \(LibraryTransitionWording.quotedTitles(question.scans.map(\.title), shorteningLongTitles: true))."),
            ]
        }
        // Translators: Last sentences of the question titled "Some Pages Came Back With Less Text". They explain its three buttons, in their order: Use Better Pages, Use All New Text, and Change Nothing. "Where there was more" are the pages that came back with less text.
        sentences.append(InterfaceText.line("scanReading.lessText.choices", "Nothing has changed yet. You can take the new text but keep the old text where there was more, take all of the new text, or change nothing."))
        return SentenceWording.joined(sentences)
    }

    /// The button for a `text` of the new reading, or for neither.
    static func lessTextButton(_ text: HeldTextReading.Text?) -> String {
        switch text {
        case .betterPages:
            // Translators: Button of the question titled "Some Pages Came Back With Less Text": the book takes the new text, but the pages that have less of it keep their old text.
            InterfaceText.line("scanReading.lessText.betterPages", "Use Better Pages")
        case .whole:
            // Translators: Button of the question titled "Some Pages Came Back With Less Text": the book takes the new text of every page, also of those that have less of it.
            InterfaceText.line("scanReading.lessText.whole", "Use All New Text")
        case nil:
            // Translators: Button of the question titled "Some Pages Came Back With Less Text": the book keeps all of its old text.
            InterfaceText.line("scanReading.lessText.nothing", "Change Nothing")
        }
    }

    /// A Mac reader has already asked, but another window is in front of it.
    static func questionOpen(in title: String) -> String {
        // Translators: VoiceOver announcement when the question about pages with less text is already open in another window. %@ is the book title.
        InterfaceText.line("scanReading.lessText.questionOpen", "A question about pages with less text is open in “\(title)”.")
    }

    /// What Redo Text Extraction adds to what it did when it can't ask at once
    /// about the `count` books that wait for an answer.
    static func asksLater(_ count: Int) -> String {
        // Translators: Said after Redo Text Extraction finished, when the listener has left Settings: some scanned books came back with less text on some pages, and keep their text until the listener chooses. %lld is how many books.
        InterfaceText.line("scanReading.lessText.asksLater", "\(number: count) books came back with less text on some pages, and keep their text until you choose. TextMouth asks when you open one.")
    }

    /// What was done, once the listener has chosen one of the new texts for `count` books.
    static func tookNewText(_ count: Int) -> String {
        // Translators: Said after the question titled "Some Pages Came Back With Less Text", once the books have the text chosen. %lld is how many books.
        InterfaceText.line("scanReading.lessText.done", "\(number: count) books now have the new text.")
    }
}
