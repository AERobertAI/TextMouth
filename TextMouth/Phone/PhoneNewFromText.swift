import Combine
import Foundation

// MARK: - New from Text… on the iPhone (FR85)

/// What the iPhone's New Book from Text screen holds while it shows (FR85):
/// the Mac's three fields, in the Mac's order, and the reason its last paste
/// did nothing. The rules and the words are the Mac's (`TextImportPolicy`,
/// `TextInputWording`); the screen itself is `PhoneNewFromTextSheet`.
@MainActor
final class PhoneNewFromTextModel: ObservableObject, Identifiable {
    /// The library folder the new book goes in: the one the Library showed.
    let folderPath: String
    /// Whether the book also joins the end of the reading list: the Library
    /// showed the Reading List (FU64).
    let addsToReadingList: Bool
    /// The book's title, which starts as the Mac's does: "Paste" and the
    /// date and time the screen opened.
    @Published var title: String
    /// The book's author, which starts as the Mac's does: "Unknown".
    @Published var author = Book.unknownAuthor
    /// The book's text: typed, dictated, or pasted.
    @Published var text = ""
    /// Why the last paste did nothing, shown under the text as well as
    /// spoken, so a braille display shows it too. Cleared when the text
    /// changes and when the next paste begins.
    @Published var failureMessage: String?

    /// A screen whose book goes in the folder at `folderPath`, and on the
    /// reading list when `addsToReadingList`, titled for `date`, the moment
    /// it opens.
    init(folderPath: String, addsToReadingList: Bool = false, openedAt date: Date = Date()) {
        self.folderPath = folderPath
        self.addsToReadingList = addsToReadingList
        title = TextImportPolicy.defaultTitle(for: date)
    }

    /// Whether Add to Library can be pressed: the Mac's rule, some text
    /// that is not all blanks.
    var canAdd: Bool { TextImportPolicy.canAdd(text: text) }

    /// The hint of Add to Library: the Mac's "Enter some text first." while
    /// the button is dimmed, and none once it is not, when its label says all.
    var addHint: String { canAdd ? "" : TextInputWording.addDisabledHint }

    /// Takes `contents`, what Paste from Clipboard found on the clipboard:
    /// text replaces the text, as on the Mac, and otherwise the text stays
    /// and the reason, the Mac's sentence or the one for a refusal iOS made,
    /// is shown on the screen and said through VoiceOver, once.
    func paste(_ contents: TextImportPolicy.ClipboardContents) {
        failureMessage = nil
        guard let pasted = contents.text else {
            failureMessage = contents.noTextAnnouncement
            VoiceOverAnnouncer.announce(contents.noTextAnnouncement)
            return
        }
        text = pasted
    }
}

/// Opens the New Book from Text screen over the iPhone's one window (FR85),
/// as `PhoneAddFromURLHub` opens Add from URL: the Add to Library sheet's row
/// asks for it and closes, and the screen opens in its place once that sheet
/// has gone, since a sheet opened while another is still closing is refused.
///
/// Add to Library closes the screen first and makes the book only once it
/// has gone (`screenClosed(in:)`): a text's import takes a moment, and its
/// end, "Finished importing …", would otherwise be said while VoiceOver is still
/// leaving the screen. The book is made by the Mac's own path
/// (`LibraryViewModel.createBookFromText`).
@MainActor
final class PhoneNewFromTextHub: ObservableObject {
    /// The app's hub.
    static let shared = PhoneNewFromTextHub()

    /// The screen's fields while the screen shows; nil while it doesn't.
    @Published var model: PhoneNewFromTextModel?
    /// The library folder, and whether the reading list, that a screen asked
    /// for and not yet shown puts its book in.
    private var requestedPlace: (folderPath: String, addsToReadingList: Bool)?
    /// The fields of a screen that Add to Library closed, until its book is made.
    private var accepted: PhoneNewFromTextModel?

    /// Asks for the screen, its book going in the folder at `folderPath` and,
    /// when `addsToReadingList`, onto the reading list (FU64), for
    /// `showRequested()` to open once the Add to Library sheet has gone.
    func request(folderPath: String, addsToReadingList: Bool) {
        requestedPlace = (folderPath, addsToReadingList)
    }

    /// Opens the screen that was asked for, if one was.
    func showRequested() {
        guard let place = requestedPlace else { return }
        requestedPlace = nil
        // A turn later, so the sheet that has just closed has finished going.
        DispatchQueue.main.async { [self] in
            guard model == nil else { return }
            model = PhoneNewFromTextModel(folderPath: place.folderPath, addsToReadingList: place.addsToReadingList)
        }
    }

    /// Takes Add to Library on the screen of `shown`: the screen closes, and
    /// its book is made once it has. A screen with no text, whose button is
    /// dimmed, stays as it is.
    func add(_ shown: PhoneNewFromTextModel) {
        guard shown.canAdd else { return }
        accepted = shown
        model = nil
    }

    /// Takes Cancel: the screen closes and no book is made.
    func cancel() {
        model = nil
    }

    /// Takes the screen having gone: when Add to Library closed it, the book
    /// is made in `library` from what was typed, through the Mac's path, so
    /// its duplicate question, its failures, and the words at its end are
    /// the Mac's. A screen closed any other way makes nothing.
    /// Returns whether a book was set going, so a test can tell what the hub
    /// decided from what the library does only later.
    @discardableResult
    func screenClosed(in library: LibraryViewModel) -> Bool {
        guard let fields = accepted else { return false }
        accepted = nil
        library.createBookFromText(
            title: fields.title,
            author: fields.author,
            text: fields.text,
            toFolder: fields.folderPath,
            addingToReadingList: fields.addsToReadingList
        )
        return true
    }
}
