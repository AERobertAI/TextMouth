import Combine
import Foundation
import WebKit
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// Runs the formatted Book content (FR78): it owns the locked-down web view,
/// writes and loads the chapter speech is in, and follows the reader's place
/// with two highlights, marking the paragraph the book rests in with
/// `aria-current` while it is paused (B58), by the rules of
/// `FormattedTextFollowPolicy`. Both apps use it; each platform's view only
/// hosts `webView` and tells the coordinator where keyboard focus is.
///
/// What it never does unasked: move VoiceOver. While focus is in the view it
/// neither scrolls nor loads; it gives the view focus only when a command of
/// the person's asks (`focusSpokenBlock()`, `focusLastOrSpokenBlock()`,
/// `goToSpokenPassage()`, Previous part and Next part, and a skip or a jump
/// made from inside the text, `commandMoved(to:)`), and it has no live
/// region. The one exception is the person's own choice, Move
/// VoiceOver to the spoken paragraph: with it on, VoiceOver, while it is in
/// the view, goes with the book to each new paragraph
/// (`FormattedTextFollowPolicy.movesVoiceOver`).
///
/// The view never goes anywhere either: a pressed web link is asked about
/// and opened outside TextMouth (`linkPressed(_:)`, FR78's phase 4). And it
/// shows a text that is no book's, a feed's notes, with no place to follow
/// (`showText(_:structure:name:)`).
///
/// A chapter of an EPUB, an HTML book, a web archive, or a DAISY 2.02 book
/// is shown as the book's own document, with its pictures, tables, MathML,
/// footnote links, and style (phase 5), when the document's words line up
/// with the chapter's reading text (`FormattedTextAlignment`); otherwise,
/// and for every other book, as TextMouth writes it. Either way the
/// reading text, and so what is spoken, is the same: the book's markup is
/// only shown. A link within the book moves the view and VoiceOver, never
/// speech, and Go Back returns to the link (`bookLinkPressed`,
/// `returnToLink()`).
///
/// For a book whose listener chose so, the view shows one page of the book
/// at a time in place of a chapter (FR95, `Reader.pages`), by the same rules:
/// the page turns with the speech when a chapter would.
@MainActor
final class FormattedTextCoordinator: NSObject, ObservableObject, WKNavigationDelegate {
    /// What the coordinator asks of the reader whose book it shows. A struct
    /// of closures, so a test drives the coordinator with made-up places and
    /// no reader that speaks.
    struct Reader {
        /// The book's chapter `index`, or nil when it has none there.
        var chapter: (_ index: Int) -> Chapter?
        /// Whether the book is paused or stopped: only then does activating
        /// a paragraph play from it, and is the paragraph speech is in
        /// marked as the current one, unless the book will play on by itself
        /// (`willPlayOn`).
        var isPaused: () -> Bool
        /// Whether the book, though paused, will play on by itself: Where Am
        /// I? paused it as it played, and plays it again as the announcement
        /// ends. Its paragraph is then left unmarked, as while it plays
        /// (`FormattedTextFollowPolicy.marksSpokenBlock`).
        var willPlayOn: () -> Bool = { false }
        /// Moves the book to a place, keeping the old one for Go Back, and
        /// plays from it.
        var play: (_ place: ReaderSpokenPlace) -> Void
        /// The book's language, a well-formed language tag, which its page
        /// declares (`FormattedChapterWriter.write`); nil when it names none.
        var language: String? = nil
        /// The book's pages, while the person has them shown one at a time
        /// (FR95, `FormattedTextScope`); nil shows a chapter.
        var pages: () -> BookPages? = { nil }
        /// Whether page breaks take their print name in a braille book (FR68).
        var usesPrintPageNumbers: () -> Bool = { false }
        /// How the person has the text follow the speech, from Settings.
        var following: () -> FormattedTextFollowPolicy.Following = { FormattedTextFollowPolicy.Following() }
        /// Reads the structure of the book's chapter `index`, which the
        /// reader holds as `chapter`: its lists, tables, emphasis, code,
        /// and quotations (`FormattedChapterStructure.load`, off the main
        /// actor). It answers nil for a chapter shown without one. Nil
        /// itself, as for a book with a password, shows every chapter
        /// without its structure and reads nothing.
        var structure: (@MainActor (_ index: Int, _ chapter: Chapter) async -> MarkdownStructure?)? = nil
        /// The book's own documents and files, for a book that has
        /// documents a web view can show (FR78's phase 5); nil shows every
        /// chapter as TextMouth writes it.
        var ownMarkup: OwnMarkup? = nil
        /// Told, with true, when a link of the page has moved only the
        /// view, so Go Back returns to the link, and with false when that
        /// return point is gone.
        var linkReturnChanged: (_ hasReturn: Bool) -> Void = { _ in }
    }

    /// How the coordinator reaches a book's own documents (phase 5).
    struct OwnMarkup {
        /// The book's documents and files, and which chapter each is of.
        var files: FormattedBookFiles
        /// How many chapters the reader holds the book as.
        var chapterCount: @MainActor () -> Int
        /// Whether the person has Use the book's style on.
        var usesBookStyle: @MainActor () -> Bool = { true }
    }

    /// A book's own document in the view, shown or still loading.
    struct OwnPage: Equatable, Sendable {
        /// The document's path inside the book.
        var path: String
        /// Whether other chapters were read from the document too: the
        /// page then shows only this chapter's part.
        var isShared: Bool
        /// Whether it was loaded with the book's style.
        var usesBookStyle: Bool
    }

    /// Where Go Back returns the view to after a link within the book.
    struct LinkReturn: Equatable, Sendable {
        /// The chapter the link is in.
        var chapterIndex: Int
        /// Where in the chapter the paragraph focus was on begins, or the
        /// text shown where it was on none: where focus goes without a link.
        var offset: Int
        /// The link's number in its page, when the page told it. The book's
        /// own document counts all its links, whatever part of it shows, and
        /// a page TextMouth wrote only those of the text shown.
        var link: Int?
        /// Whether that page was the book's own document.
        var isInOwnPage: Bool
        /// The text shown as the link was pressed, and whether that was one
        /// page of the book's.
        var window: Range<Int>
        var isOnePage: Bool
    }

    // MARK: State the views read

    /// What keeps the view from following speech: each is a bug, which is
    /// logged, and the platform's view says it under the web view.
    enum Problem: Equatable, Sendable {
        /// The page's text was not the reading text's length, so the
        /// highlights stopped rather than paint the wrong words
        /// (`BookContentWording.cannotFollow`).
        case cannotFollow
        /// No page could be shown: the content rules did not compile, or the
        /// load failed (`BookContentWording.cannotShow`).
        case cannotShow

        /// The line the platform's view shows, and VoiceOver reads, under
        /// the web view.
        var line: String {
            switch self {
            case .cannotFollow: return BookContentWording.cannotFollow
            case .cannotShow: return BookContentWording.cannotShow
            }
        }
    }

    /// What keeps the view from following speech in the page shown; nil
    /// while nothing does.
    @Published private(set) var problem: Problem?

    /// The web view, which each platform's view hosts.
    let webView: WKWebView

    /// The reader followed; nil shows nothing.
    var reader: Reader?

    /// Whether keyboard focus, and so VoiceOver's cursor, is in the web
    /// view. The platform's view answers; nothing has focus until it does.
    var focusIsInView: () -> Bool = { false }

    /// Gives the web view keyboard focus. The platform's view does it.
    var takeKeyboardFocus: () -> Void = {}

    /// The view that holds the keyboard, when one outside the text does; nil
    /// when none does, or the text itself. Asked when a focus is put off
    /// until its page is ready and again when it is, to tell whether the
    /// person moved elsewhere in between (B57). The Mac's view answers; the
    /// iPhone, which has no keyboard focus, tells of VoiceOver's moves
    /// instead (`voiceOverLandedOutside()`).
    var keyboardHolderElsewhere: () -> ObjectIdentifier? = { nil }

    /// Whether the view's window is the one the person works in: a focus put
    /// off until a page is ready is not given in a window they have left
    /// (B57). The Mac's view answers.
    var windowIsActive: () -> Bool = { true }

    /// Whether VoiceOver has gone elsewhere though `focusIsInView` answers
    /// yes: on the Mac to a control, by its own keys, which can leave the
    /// keyboard in the text; on the iPhone out of the app. A skip pressed
    /// there never brings it back into the text. The platform's view answers.
    var voiceOverIsElsewhere: () -> Bool = { false }

    /// On the Mac VoiceOver can read a heading without moving the
    /// keyboard into the page. That holds the page still too (FU146).
    /// On the iPhone `focusIsInView` already tells where VoiceOver is.
    var voiceOverIsInView: () -> Bool = { false }

    /// Whether the listener is in the text, or on the way into it: a skip or
    /// a jump then takes VoiceOver along (`commandMoved(to:)`).
    var holdsListener: Bool {
        windowIsActive() && !voiceOverIsElsewhere() && (focusIsInView() || owesFocus)
    }

    /// How long after the latest command VoiceOver lands, which a test sets.
    var landingDelay = FormattedTextFollowPolicy.landingDelay

    /// Whether each landing of VoiceOver's in the text is told
    /// (`voiceOverMovedInText()`), and only that it landed: the iPhone's way.
    /// The Mac's VoiceOver moves the keyboard focus, which tells the paragraph.
    var landingsAreTold = false

    /// How long VoiceOver may take from the page's focus to its landing there.
    var landingAfterFocus = FormattedTextFollowPolicy.landingAfterFocus

    /// The same on a page that has just come in (`pageIsNew`).
    var landingOnNewPage = FormattedTextFollowPolicy.landingOnNewPage

    /// Whether VoiceOver runs, where its press of a paragraph comes as a
    /// plain click (the iPhone); false where the page tells a press from a
    /// click itself (the Mac, by the click's `detail`).
    var voiceOverRuns: () -> Bool = { false }

    /// How long after a click on a paragraph a second click on it makes a
    /// double tap, where the page cannot count taps itself (the iPhone,
    /// `FormattedTextFollowPolicy.doubleTapSeconds`); nil where it can.
    var doubleTapSeconds: TimeInterval?

    /// Told at each focus the page reports (a `focusin` in it). It is how
    /// the iPhone, whose VoiceOver moves no keyboard focus, learns that
    /// VoiceOver moved inside the text, where WebKit gives the paragraph
    /// VoiceOver lands on the page's focus (`PhoneFormattedFocusWatcher`).
    var pageTookFocus: () -> Void = {}

    /// Told when a page has come in while VoiceOver is outside the text and
    /// not on its way there. The iPhone tells VoiceOver of it, which would
    /// otherwise pass over the text (`PhoneFormattedFocusWatcher`, B357).
    var pageCameIn: () -> Void = {}

    /// Told when the page says that it has the keyboard: its window got the
    /// DOM's `focus`. WebKit tells a page of the keyboard later than AppKit
    /// tells VoiceOver, and until then has no answer for VoiceOver's question
    /// where the focus is (B290, `FormattedTextWebView`).
    var pageHasKeyboard: () -> Void = {}

    /// The time, which a test sets.
    var now: () -> Date = { Date() }

    /// Writes a window of a chapter as its document, in the book's language,
    /// in the writer's place: nil, the writer writes it, unless a test hands
    /// in a document whose map does not fit.
    var write: ((_ chapter: Chapter, _ window: Range<Int>, _ language: String?) -> FormattedChapter)?

    /// What VoiceOver calls the web area; nil for the book's own text,
    /// "Book content". A text of its own (`showText`) names itself.
    private var contentName: String?

    /// The words of chapter `index`'s document that are not the book's: the
    /// app's, with the web area named as `contentName` says. One page at a
    /// time, the part buttons are Previous page and Next page, which go on
    /// into the chapters before and after.
    private func labels(forChapter index: Int) -> FormattedChapterWriter.Labels {
        var labels = FormattedChapterWriter.Labels.current
        if let contentName { labels.contentName = contentName }
        if reader?.pages() != nil {
            labels.previousPart = BookContentWording.previousPage
            labels.nextPart = BookContentWording.nextPage
            labels.goesOnBefore = neighbor(.previous, of: index) != nil
            labels.goesOnAfter = neighbor(.next, of: index) != nil
        }
        return labels
    }

    /// How a web link of the page is asked about and opened
    /// (`linkPressed(_:)`).
    struct Links {
        /// Whether Ask before opening web links is on: the app's preference,
        /// until a reader's own settings answer (`follow(_:play:)`).
        var asksFirst: @MainActor () -> Bool = {
            FormattedTextLinkPolicy.asksFirst(in: TextMouthRuntime.current.preferences)
        }
        /// Opens an address outside TextMouth: the one way out of the view.
        /// A test hands in a recorder, so no test opens a browser or a mail
        /// app (`WebLinkOpener.open` refuses in a test's process besides).
        var open: @MainActor (URL) -> Void = { WebLinkOpener.open($0) }
    }

    /// How a web link is asked about and opened.
    var links = Links()

    /// The web link the person pressed and is being asked about, which the
    /// platform's view shows as an alert (`formattedTextLinkQuestion`); nil
    /// while nothing is asked.
    @Published private(set) var linkQuestion: FormattedTextLinkPolicy.WebLink?

    /// The link of `linkQuestion`, which Cancel brings VoiceOver back to; nil
    /// once the page shows another text.
    private var askedLink: LinkReturn?

    /// The link last opened at once, with the question off, and when: the
    /// second click of a double click on it is passed over
    /// (`FormattedTextLinkPolicy.isRepeatedPress`).
    private var lastLinkPress: (url: URL, at: Date)?

    /// The compiled content rules: the app's, unless a test hands in none.
    var ruleList: @MainActor () async -> WKContentRuleList? = { await FormattedTextLockdown.ruleList.value }

    /// Called once a loaded page's map has been checked, with whether it
    /// held, or once no page could be shown, with false: how a test waits
    /// for a page.
    var onSettled: ((_ follows: Bool) -> Void)?

    // MARK: State of the page

    /// What the view shows, set as its load begins.
    private(set) var shown: FormattedTextFollowPolicy.Shown?

    /// The document shown, with its blocks.
    private(set) var chapter: FormattedChapter?

    /// Whether the page shown has loaded and its map held.
    private(set) var isReady = false

    /// The block VoiceOver, or the keyboard, is on in the page shown, as far
    /// as the page's own focus tells it; nil for none, or for one the app
    /// can't tell (`voiceOverMovedInText()`).
    private(set) var focusedBlock: Int?

    /// Waits for VoiceOver's landing on the element the page has just given
    /// focus to (`awaitVoiceOver()`); nil once it has landed or stayed.
    private var voiceOverOnItsWay: Task<Void, Never>?

    /// Whether the page has come in since VoiceOver's last landing in the
    /// text. VoiceOver can't be on a paragraph of it already, so it reads the
    /// one a command takes it to, however late it lands.
    private var pageIsNew = false

    /// What a skip has left for VoiceOver to read in the text: said after all
    /// if VoiceOver was on that paragraph already, since it then reads nothing.
    var sayIfVoiceOverStays: (() -> Void)?

    /// Says where a jump has led, as the focus comes to the paragraph there
    /// (`goToSpokenPassage(at:asASheetCloses:sayingFirst:)`); nil once said.
    private var sayAsFocusComes: (@MainActor () -> Void)?

    /// Whether the page's plain paragraphs tell of VoiceOver's swipes
    /// (`tellOfSwipes()`).
    private var tellsOfSwipes = false

    /// The writer gives each new page its braille names first.
    private var showsPrintNumbers = false

    /// Where speech reads that block in the chapter's reading text; nil for
    /// none.
    private var focusedBlockRange: Range<Int>? {
        guard let focusedBlock, let blocks = chapter?.blocks, blocks.indices.contains(focusedBlock) else { return nil }
        return blocks[focusedBlock].spokenRange
    }

    /// Whether the page's focus is on Previous part or Next part, as the
    /// page last reported: Return is then the page's, which presses the
    /// button with it, and no shortcut's (`FormattedTextView.takesReturn`).
    private(set) var partButtonHasFocus = false

    /// Whether the page's focus is on a web link, as the page last
    /// reported: Return is then the page's too, which presses the link.
    private(set) var linkHasFocus = false

    /// Whether a Return pressed with the keyboard in the view is the
    /// page's: its focus is on Previous part, Next part, or a web link,
    /// each of which WebKit presses with Return
    /// (`FormattedTextView.takesReturn`).
    var pageTakesReturn: Bool { partButtonHasFocus || linkHasFocus }

    /// The book's own document the view shows or is loading (phase 5); nil
    /// for a page TextMouth wrote.
    private(set) var ownPage: OwnPage?

    /// Whether the page in the view is a book's own document in the book's
    /// own style, set as each page comes in. Its colors are the book's, and
    /// a book that names none has dark text, in Dark Mode too (WebKit's
    /// light scheme), so it needs the page's own background behind it: the
    /// iPhone's view, which lets the box behind it show through every other
    /// page, is opaque for it (`PhoneFormattedTextView`), as the Mac's
    /// always is.
    @Published private(set) var showsBookColors = false

    /// Where the pictures and style sheets of the web archive shown were
    /// saved from, which its page's script asks the book for by number;
    /// nil for any other book.
    private var ownWebFiles: FormattedBookFiles.WebFiles?

    /// How the own document shown lined up with its chapter's reading
    /// text; nil for a page TextMouth wrote, and until the words are lined
    /// up.
    private(set) var alignment: FormattedTextAlignment.Result?

    /// The chapters whose own document was tried and could not be shown,
    /// each with the reading text it was tried for: such a chapter is
    /// shown as TextMouth writes it without another try, until its text
    /// changes. The text shares the chapter's storage.
    private var ownRefused: [Int: String] = [:]

    /// The link pressed last, by its number in the page, and when: the
    /// navigation that follows is that link's (`takePressedLink()`).
    private var pressedLink: (index: Int, at: Date)?

    /// Where Go Back returns the view to: the link within the book that
    /// was followed last; nil when the latest jump was no such link.
    private(set) var linkReturn: LinkReturn?

    /// The latest place the reader gave.
    private var place: ReaderSpokenPlace?

    /// The place the view last acted on (`follow()`): speech has moved when
    /// the latest place is another.
    private var followedPlace: ReaderSpokenPlace?

    /// The ranges last sent to the page; nil when the next must be sent
    /// whatever it is (after a load, and when focus leaves the view).
    private var painted: FormattedTextFollowPolicy.Ranges?

    /// The block speech was in when the page shown was last asked to follow
    /// it; nil when it was in none, or the page is new. VoiceOver is moved
    /// only when speech comes to another (`movesVoiceOver`).
    private var lastSpokenBlock: Int?

    /// The person's choices the page was last painted by; a change of them
    /// paints it again (`settingsChanged()`).
    private var paintedFollowing: FormattedTextFollowPolicy.Following?

    /// Whether the page was last asked to mark the paragraph speech is in
    /// as the current one (`marksSpokenBlock(of:)`); a change of it, as the
    /// book pauses or plays, paints the page again at the same place.
    private var paintedMark: Bool?

    /// A block of the page for focus to go to.
    private enum FocusTarget {
        /// The block being spoken.
        case spoken
        /// The block focus was last on in the page shown, or the spoken one
        /// when it was on none.
        case lastVisited
        /// The page's first block: where Next part puts focus.
        case first
        /// The page's last block: where Previous part puts focus, so the
        /// person reads on backward from the paragraph before the one they
        /// were on.
        case last
        /// The place a link within the book names in the page (phase 5),
        /// or the page's start when it names none.
        case anchor(String?)
        /// The link Go Back returns to, by its number in the page, or
        /// else the block at the place it was pressed at.
        case link(LinkReturn)
        /// The block at an offset of the chapter.
        case place(Int)
    }

    /// The block the view takes focus on once its page is ready
    /// (`focusSpokenBlock()` or `focusLastOrSpokenBlock()` asked before
    /// then), with the view that held the keyboard elsewhere when it was
    /// asked; nil when none is owed. The newest request replaces an older
    /// one, and it is dropped when focus moves elsewhere before the page is
    /// ready (`focusWentElsewhere()`, `settled()`). `systemLanding` is the one
    /// landing outside the text that doesn't say so.
    private var focusWhenReady: (target: FocusTarget, keyboardHolder: ObjectIdentifier?, systemLanding: SystemLanding?)?

    /// Where the iPhone may put VoiceOver outside the text by itself while a
    /// focus waits: no move of the listener's (`voiceOverLandedOutside()`).
    private enum SystemLanding {
        /// The page VoiceOver is in gives way, and its paragraph goes with it.
        case asThePageGoes
        /// A sheet has closed. Left alone, VoiceOver lands on Back about 1.5
        /// seconds later (`PhoneFocusRegistry.returnPatience`).
        case asASheetCloses
    }

    /// Whether a focus waits for the page to be ready: the person asked for
    /// focus in the text, so a command that asks where focus is counts it as
    /// in the text already (Control-Tab pressed twice while a page loads
    /// goes in and out again).
    var owesFocus: Bool { focusWhenReady != nil }

    /// A waiting focus counts as being in the text until a different
    /// view takes the keyboard. Check again when a newer skip takes over
    /// since that can be before or after the page finishes loading.
    private var pendingFocusStands: Bool {
        guard let pending = focusWhenReady else { return true }
        return FormattedTextFollowPolicy.pendingFocusStands(
            windowIsActive: windowIsActive(),
            keyboardHolderAtRequest: pending.keyboardHolder,
            keyboardHolderNow: keyboardHolderElsewhere()
        )
    }

    /// Whether the follow rules are passed over for one step, because a
    /// command of the person's own moves the view (`showSpokenPlace()`).
    private var commandMovesView = false

    /// VoiceOver's landing after a skip or a jump, while it waits for the
    /// presses to end (`commandMoved(to:)`).
    private(set) var landing: Task<Void, Never>?

    /// Whether that landing, or the last one, needn't wait for the end of the
    /// presses (`commandMoved(to:toHeading:)`).
    private var landsAtOnce = false

    /// When the listener's last command moved speech, by the system's uptime.
    private var lastMove = -TimeInterval.infinity

    /// The block last clicked once, and when: a second click on it soon
    /// after makes a double tap (`doubleTapSeconds`).
    private var lastClick: (block: Int, at: Date)?

    /// When the person last scrolled the view.
    private(set) var lastScroll: Date?

    /// Counts the loads, so an answer to an earlier page's question is
    /// dropped.
    private var generation = 0

    /// The latest load's work until its page reaches WebKit: the content
    /// rules, then the chapter's structure when it must be read. A dropped
    /// page cancels it (`dropPage()`), so that the structure read of a
    /// chapter passed over stops rather than run on behind the page that
    /// took its place.
    private var loadTask: Task<Void, Never>?

    /// The navigation of the latest load, once it has reached WebKit; nil
    /// from the moment a load begins until then.
    private(set) var navigation: WKNavigation?

    /// Whether the latest load has reached WebKit and its document has not
    /// yet come in (`webView(_:didCommit:)`): only then may the page's main
    /// frame go anywhere. A document can ask to go elsewhere with no script
    /// and no press (a book's `<meta http-equiv="refresh">`); that comes
    /// once it is in, and is refused.
    private var awaitsLoad = false

    /// Whether the page shown was loaded again after its web content process
    /// ended and has not become ready since. If its process ends again first,
    /// the page cannot be shown: one whose process ends at every load would
    /// otherwise load forever. Once ready, it has shown that it loads, and a
    /// later end (the iPhone's system ends a page's process in the
    /// background) loads it again.
    private var reloadAwaitsReady = false

    /// Whether the page shown waits to load again: its process ended while
    /// the app could not load (`mayLoad`), and it loads once the app is
    /// active (`appBecameActive()`).
    private var owesReload = false

    /// Whether a page may load now: false while the iPhone's app is in the
    /// background, where the system suspends a page's process and may end
    /// it again before it is ready. The platform's view answers.
    var mayLoad: () -> Bool = { true }

    /// Whether the content rules are in the view.
    private var hasRules = false

    /// The structure last read (`Reader.structure`), with the chapter it
    /// is of and that chapter's reading text; `structure` is nil for a
    /// chapter shown without one. Kept so that a chapter's parts, and a
    /// page loaded again, are written without reading the book again; a
    /// chapter whose text was replaced reads differently and is read anew.
    private var readStructure: (chapterIndex: Int, text: String, structure: MarkdownStructure?)?

    /// The reading text of the chapter shown, kept to tell whether a
    /// replaced book text changed it. It shares the chapter's storage, so it
    /// costs no memory, and comparing it with the same text again is instant.
    private var shownText = ""

    /// Where that text says the names of a table's columns
    /// (`Chapter.columnNames`), which the book's own document doesn't.
    private var shownNames: [Range<Int>] = []

    /// That text's pictures, which a press in a book's own document finds
    /// there (FU146).
    private var shownPictures: [PictureLine] = []

    /// The book's pages as they were when the page shown was loaded; nil for
    /// one that shows a chapter (`Reader.pages`).
    private var shownPages: BookPages?

    /// Serves the page.
    private let schemeHandler: FormattedTextSchemeHandler

    /// The view's content controller, which takes the rules once compiled.
    private let contentController: WKUserContentController

    /// What the coordinator follows of a reader (`follow(_:)`).
    var subscriptions: Set<AnyCancellable> = []

    override init() {
        let relay = FormattedTextMessageRelay()
        let schemeHandler = FormattedTextSchemeHandler()
        let configuration = FormattedTextLockdown.configuration(schemeHandler: schemeHandler, messageHandler: relay)
        self.schemeHandler = schemeHandler
        contentController = configuration.userContentController
        #if os(macOS)
        webView = FormattedTextWebView(frame: .zero, configuration: configuration)
        #else
        webView = WKWebView(frame: .zero, configuration: configuration)
        #endif
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        #if os(macOS)
        webView.allowsMagnification = false
        #endif
        relay.receive = { [weak self] type, block in self?.receive(type, block: block) }
    }

    // MARK: - What the Reader Tells It

    /// The reader's place is `place`: load its chapter, paint it, or hold
    /// still, as the follow rules say.
    func show(_ place: ReaderSpokenPlace) {
        self.place = place
        follow()
    }

    /// The reader's book content was replaced. When the chapter shown reads
    /// differently now (its edited text was shown), the page is of the old
    /// text and its map is wrong, so it loads again whatever has focus, in
    /// the chapter a listener who is in the text reads (`showAnew()`); a
    /// replacement that left the chapter's text alone changes nothing. Where
    /// the book is shown one page at a time and its pages alone are others
    /// now, or none (it was read again), the page there now is shown by the
    /// rules speech turns pages by: not while VoiceOver is in the text.
    func contentChanged() {
        guard let shown else { return }
        if reader?.chapter(shown.chapterIndex)?.text != shownText {
            showAnew()
        } else if reader?.pages() != shownPages {
            follow()
        }
    }

    /// Puts keyboard focus, which VoiceOver's cursor follows, on the block
    /// being spoken; asked while a page loads, it waits for the page. On a
    /// page that cannot follow speech, or one that does not hold the place,
    /// or when no page could be shown, the view itself takes focus, so focus
    /// is never left on the text that has gone. Only a command of the
    /// person's calls it: the switch from Plain Text made with focus on the
    /// text, and Go to Spoken Passage.
    func focusSpokenBlock() {
        focus(.spoken)
    }

    /// Puts keyboard focus on the block it was last on in the page shown,
    /// or on the block being spoken when it was on none, by the rules of
    /// `focusSpokenBlock()`. The Mac's Control-Tab calls it, coming into the
    /// text from the controls.
    func focusLastOrSpokenBlock() {
        focus(.lastVisited)
    }

    /// Go to Spoken Passage: brings the view to the place speech is at,
    /// whatever has focus and however lately the person scrolled, since the
    /// command is their own, and puts keyboard focus on the block there.
    ///
    /// `place` is where a jump has just put speech, when the reader's next
    /// refresh is still to tell it. `asASheetCloses` says that the listener
    /// comes back from a sheet, or a panel, that they left the text for.
    ///
    /// `sayingFirst` says where the jump has led. It runs right before the text
    /// takes the focus, once the page is there: VoiceOver says such words whole,
    /// and then the paragraph (24 of 24 on GitHub's Mac). While a page of
    /// another chapter loads, it goes to the window's toolbar by itself, and
    /// cut them off after 0.06 to 0.19 seconds, 12 of 12 (B343).
    func goToSpokenPassage(
        at place: ReaderSpokenPlace? = nil, asASheetCloses: Bool = false, sayingFirst: (@MainActor () -> Void)? = nil
    ) {
        if let place { self.place = place }
        showSpokenPlace()
        sayAsFocusComes = sayingFirst
        focus(.spoken, asASheetCloses: asASheetCloses)
    }

    /// Says what waits for the focus to come into the text, or will wait no
    /// longer, since the listener has gone elsewhere.
    private func sayWhatWaits() {
        let say = sayAsFocusComes
        sayAsFocusComes = nil
        say?()
    }

    /// Shows the text at the place speech is at, whatever has focus.
    private func showSpokenPlace() {
        commandMovesView = true
        follow()
        commandMovesView = false
    }

    /// The listener's own command, a skip or a jump, moved speech to `place`
    /// (FR95). If they are in the text, it shows that place and VoiceOver goes
    /// to the paragraph there, playing or paused. Both happen together once no
    /// other press has come for `landingDelay`, so that VoiceOver is never on
    /// a page that has gone meanwhile, and quick presses make one landing.
    /// Speech that moves by itself never comes here.
    ///
    /// On the Mac a jump `toHeading` lands at once, where the page shown has
    /// the heading or no other press came just before: VoiceOver reads it
    /// then, and the app needs no words of its own (`isReadAtOnce`, B367).
    func commandMoved(to place: ReaderSpokenPlace, toHeading: Bool = false) {
        // A skip by heading comes here twice, as a jump and as a skip.
        if landsAtOnce, landing != nil, self.place == place { return }
        (sayIfVoiceOverStays, landsAtOnce) = (nil, false)
        let now = ProcessInfo.processInfo.systemUptime
        let isQuick = now - lastMove < landingDelay
        lastMove = now
        guard holdsListener else { return }
        self.place = place
        landWhenQuiet(atOnce: toHeading && !landingsAreTold && (isShown(place) || !isQuick))
    }

    /// A skip key was pressed again too soon to skip
    /// (`ReaderViewModel.skipDebounceWindow`): a landing that waits, waits on.
    func skipPressedAgain() {
        if landing != nil { landWhenQuiet() }
    }

    /// Whether a landing waits that asks VoiceOver to another paragraph than
    /// the one it is known to be on, and whose words it then reads. If it was
    /// there without the app's knowing, `sayIfVoiceOverStays` says them.
    var landsOnAnotherParagraph: Bool {
        guard landing != nil, let place else { return false }
        return !isShown(place) || focusedBlock != spokenBlock
    }

    /// Whether VoiceOver goes to another paragraph at once and reads it: words
    /// of the app's said now would only be cut off by that (B367).
    var isReadAtOnce: Bool { landsAtOnce && landsOnAnotherParagraph }

    /// Whether the page shown has `place`.
    private func isShown(_ place: ReaderSpokenPlace) -> Bool {
        isReady && shown?.chapterIndex == place.chapterIndex && shown?.window.contains(place.offset) == true
    }

    /// Lands `landingDelay` from now, or `atOnce`, in the main queue's next
    /// turn, in place of any landing that waits.
    private func landWhenQuiet(atOnce: Bool = false) {
        endLanding()
        landsAtOnce = atOnce
        landing = Task { [weak self, landingDelay] in
            if !atOnce { try? await Task.sleep(for: .seconds(landingDelay)) }
            guard !Task.isCancelled else { return }
            self?.land()
        }
    }

    /// Forgets a landing that waits.
    private func endLanding() {
        landing?.cancel()
        landing = nil
    }

    /// The presses have ended. A listener who has left the text is not
    /// fetched back, and VoiceOver that is on the paragraph already stays.
    ///
    /// The iPhone doesn't tell of every swipe, so VoiceOver may have left the
    /// paragraph that it is taken to be on (B286). While the book plays it is
    /// asked there all the same: if it never left, it says nothing. Paused, it
    /// isn't, since the sentence the skip came to would wait for its answer.
    private func land() {
        landing = nil
        // A previous paragraph may still be waiting for VoiceOver. Its
        // timeout must not speak the sentence of this new request.
        endWaitForVoiceOver()
        guard holdsListener, pendingFocusStands else {
            focusWentElsewhere()
            return
        }
        // The skip has taken over from any command waiting for a page.
        focusWhenReady = nil
        showSpokenPlace()
        // VoiceOver reads the paragraph as it comes to the page that loads now.
        if !isReady { sayIfVoiceOverStays = nil }
        let asksAnyway = landingsAreTold && reader?.isPaused() == false
        if isReady, !asksAnyway, let spokenBlock, focusedBlock == spokenBlock {
            voiceOverStayed()
        } else {
            focus(.spoken, anew: asksAnyway, forSkip: true)
        }
    }

    /// Focus went somewhere else than the text, by a command of the app's
    /// (Control-Tab to the controls) or by a move of the listener's
    /// (`voiceOverLandedOutside()`): a focus still waiting for its page, or for
    /// the end of the presses, is dropped, so that nothing pulls focus back (B57).
    func focusWentElsewhere() {
        focusWhenReady = nil
        sayWhatWaits()
        sayIfVoiceOverStays = nil
        endWaitForVoiceOver()
        endLanding()
    }

    /// VoiceOver landed outside the text (the iPhone): the listener went
    /// elsewhere, unless the landing is the system's own, the first since the
    /// old page's document gave way, or since a sheet closed. That one drops
    /// nothing, or a skip into another page would leave VoiceOver there.
    func voiceOverLandedOutside() {
        let oldPageHasGone = !isReady && navigation != nil && !awaitsLoad
        switch focusWhenReady?.systemLanding {
        case .asThePageGoes? where oldPageHasGone, .asASheetCloses?:
            focusWhenReady?.systemLanding = nil
        default:
            focusWentElsewhere()
        }
    }

    /// Gives the view keyboard focus, on `target`'s block where the page
    /// shown has it; asked while a page loads, it waits for the page, in
    /// place of any focus that waited already, and of a skip's landing: the
    /// latest command decides. The block gets the focus `anew`, as it does
    /// for a listener who comes from outside the text (`focusBlock(_:anew:)`).
    private func focus(_ target: FocusTarget, asASheetCloses: Bool = false, anew: Bool = false, forSkip: Bool = false) {
        // Only the skip's own request may keep its sentence. By the time
        // another command takes over, the page may have taken focus and
        // still be waiting to hear whether VoiceOver followed it.
        if !forSkip { sayIfVoiceOverStays = nil }
        endLanding()
        guard isReady || problem != nil else {
            focusWhenReady = (
                target, keyboardHolderElsewhere(), asASheetCloses ? .asASheetCloses : focusIsInView() ? .asThePageGoes : nil
            )
            return
        }
        focusWhenReady = nil
        // Asked before the keyboard moves: with it the text holds every listener.
        let anew = anew || !holdsListener
        sayWhatWaits()
        takeKeyboardFocus()
        guard isReady, let chapter else { return }
        let block: Int?
        switch target {
        case .spoken:
            block = spokenBlock
        case .lastVisited:
            // The block focus was last on, while the page shown still holds it.
            block = focusedBlock.flatMap { chapter.blocks.indices.contains($0) ? $0 : nil } ?? spokenBlock
        case .first:
            block = chapter.blocks.indices.first
        case .last:
            block = chapter.blocks.indices.last
        case .anchor(let name):
            // The place is the page's to find. A page TextMouth wrote has
            // no such places, and takes focus at its start.
            guard ownPage == nil else {
                goToAnchor(name)
                return
            }
            block = chapter.blocks.indices.first
        case .place(let offset):
            block = chapter.blockIndex(at: offset)
        case .link(let back):
            block = chapter.blockIndex(at: back.offset)
            // The number counts here only if this page counts its links as the one that told it did.
            if let link = back.link, back.isInOwnPage == (ownPage != nil), back.isInOwnPage || back.window == shown?.window {
                let generation = generation
                call("return textmouth.focusLink(link)", ["link": link]) { [weak self] result in // l10n: no (script)
                    // A link on the paragraph's other page can't take focus.
                    guard let self, generation == self.generation, let block, (try? result.get()) as? Bool == false else { return }
                    self.focusBlock(block, anew: anew)
                }
                return
            }
        }
        guard let block else { return }
        focusBlock(block, anew: anew)
    }

    /// The block of the page shown that holds the place speech is at; nil
    /// when the page shows another chapter or has no blocks. A place the
    /// page's window does not reach counts as its nearest block, as before.
    private var spokenBlock: Int? {
        guard let place, let chapter, shown?.chapterIndex == place.chapterIndex else { return nil }
        return chapter.blockIndex(at: place.offset)
    }

    /// Gives `block` of the page the page's focus, which VoiceOver's cursor
    /// follows. A block that has it already, and that the app doesn't know
    /// VoiceOver to be on, loses it first: a focus that doesn't change would
    /// leave VoiceOver where the listener has taken it since. So does any
    /// block with `anew`, for a listener who comes from outside the text: the
    /// page kept its focus as they left, and told of none as they came back
    /// (B290).
    private func focusBlock(_ block: Int, anew: Bool = false) {
        voiceOverFocusLog("FORMATTED_FOCUS asked=\(block)")
        call("return textmouth.focusBlock(block, anew)", ["block": block, "anew": anew || focusedBlock != block]) // l10n: no (script)
    }

    /// VoiceOver landed on an element of the text, on the iPhone, which tells
    /// the app that it did and not on which.
    ///
    /// The page's own focus tells the block, and comes just before a landing
    /// the app asked for, one on a button, and one on a paragraph that tells
    /// of swipes (`tellOfSwipes()`). A landing without it is the listener's
    /// move to other words, whose block is unknown from then on: a skip then
    /// takes VoiceOver to its paragraph wherever it is, and Play from
    /// VoiceOver's place plays from where speech stopped.
    func voiceOverMovedInText() {
        guard isReady else {
            voiceOverFocusLog("FORMATTED_FOCUS early")
            return
        }
        pageIsNew = false
        let isOnThePagesFocus = voiceOverOnItsWay != nil
        endWaitForVoiceOver()
        if !isOnThePagesFocus {
            focusedBlock = nil
        } else if landing == nil {
            // While another skip waits for quiet, this landing belongs
            // to the previous paragraph. The new sentence is still owed.
            sayIfVoiceOverStays = nil
        }
        DiagnosticLog.event(.focus, "FORMATTED_FOCUS moved=\(isOnThePagesFocus ? "to the page's focus" : "by the listener")")
    }

    /// The page has given an element focus, and VoiceOver, where its landings
    /// are told, lands there within `landingAfterFocus`. When it doesn't, it
    /// was there already: it says nothing then, and tells of no landing.
    ///
    /// On a new page it wasn't, and may take `landingOnNewPage`. If no landing
    /// is told by then, VoiceOver has read the paragraph all the same, as it
    /// once did on GitHub's simulator.
    private func awaitVoiceOver() {
        endWaitForVoiceOver()
        guard landingsAreTold else { return }
        let wait = pageIsNew ? landingOnNewPage : landingAfterFocus
        voiceOverOnItsWay = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.voiceOverOnItsWay = nil
            let wasNew = self.pageIsNew
            self.pageIsNew = false
            // As for an actual landing, this deadline settles only the
            // paragraph already asked for, never one still waiting.
            guard self.landing == nil else { return }
            guard wasNew else {
                self.voiceOverStayed()
                return
            }
            self.sayIfVoiceOverStays = nil
            voiceOverFocusLog("FORMATTED_FOCUS untold=\(self.focusedBlock ?? -1)")
        }
    }

    /// Forgets the landing waited for.
    private func endWaitForVoiceOver() {
        voiceOverOnItsWay?.cancel()
        voiceOverOnItsWay = nil
    }

    /// VoiceOver was on the paragraph a command took it to already.
    private func voiceOverStayed() {
        voiceOverFocusLog("FORMATTED_FOCUS stays=\(focusedBlock ?? -1)")
        sayIfVoiceOverStays?()
        sayIfVoiceOverStays = nil
    }

    /// With Play from VoiceOver's place on, has each plain paragraph tell of
    /// VoiceOver's swipe onto it by the page's focus, where VoiceOver's
    /// landings are told without their paragraph
    /// (`FormattedTextScript`'s `tellOfSwipes`).
    private func tellOfSwipes() {
        guard isReady, landingsAreTold, let tells = reader?.following().playsFromVoiceOverPlace,
              tells != tellsOfSwipes else { return }
        tellsOfSwipes = tells
        call("return textmouth.tellOfSwipes(tells)", ["tells": tells]) // l10n: no (script)
    }

    /// Change both names in place, even when an entire chapter is shown.
    /// Loading the page again would take VoiceOver away from its paragraph.
    private func updatePageNames() {
        guard isReady, ownPage == nil, let usePrint = reader?.usesPrintPageNumbers(), usePrint != showsPrintNumbers else { return }
        showsPrintNumbers = usePrint
        call("return textmouth.namePages(usePrint)", ["usePrint": usePrint]) // l10n: no (script)
    }

    /// VoiceOver left the text, on the iPhone: the view catches up with
    /// speech, as when the Mac's page loses focus.
    func voiceOverLeftText() {
        focusLeft()
    }

    // MARK: - A Text of Its Own

    /// Shows `text`, a text that is no book's (a feed's description, an
    /// episode's show notes), with its `structure` when it has one, in a web
    /// area VoiceOver calls `name` (FR78's phase 4).
    ///
    /// There is no reader, and so no place: nothing is highlighted, no
    /// block is the current one, and pressing a paragraph plays nothing.
    /// What is left is the page with its structure and its web links, the
    /// part buttons of a text too long to show at once, and the lockdown,
    /// under which nothing of the feed's own HTML reaches the view: the
    /// page is written from the reading text and its structure alone.
    func showText(_ text: Chapter, structure: MarkdownStructure?, name: String) {
        subscriptions = []
        place = nil
        followedPlace = nil
        contentName = name
        var reader = Reader(chapter: { $0 == 0 ? text : nil }, isPaused: { false }, play: { _ in })
        // The structure is at hand: `load` writes the page at once.
        reader.structure = { _, _ in structure }
        self.reader = reader
        readStructure = (0, text.text, structure)
        load(text, index: 0, window: FormattedTextFollowPolicy.window(in: text.text, around: 0))
    }

    /// Puts keyboard focus, which VoiceOver's cursor follows, on the first
    /// block of the page, by the rules of `focusSpokenBlock()`: asked while
    /// the page loads, it waits for the page, and is dropped when the
    /// person moved elsewhere meanwhile. A sheet whose text takes focus as
    /// it appears calls it.
    func focusFirstBlock() {
        focus(.first)
    }

    // MARK: - Following

    /// Acts on the latest place by the follow rules.
    private func follow() {
        guard let place, let reader, let chapter = reader.chapter(place.chapterIndex) else { return }
        let following = reader.following()
        let marks = marksSpokenBlock(of: reader)
        let focusIsInView = focusIsInView()
        // Either cursor holds the page still, including during its first
        // paint. Even with following on, never bring VoiceOver back from
        // another control or window where the listener has taken it.
        let holdsPage = focusIsInView || voiceOverIsInView()
        let followsInView = following.movesVoiceOver && focusIsInView && windowIsActive() && !voiceOverIsElsewhere()
        // The view goes with VoiceOver only as speech itself moves: a
        // refresh that brings the same place again (a paused book's) leaves
        // a person who reads elsewhere, in another part, where they are.
        // Wait for the end of the presses even while an old page gives
        // up focus and the new one has yet to take it.
        let speechMoved = place != followedPlace
        followedPlace = place
        // The iPhone's VoiceOver is outside the text while a question about
        // one of its links is up, and Cancel takes it back to that link.
        let canFollow = landing == nil && linkQuestion == nil && FormattedTextFollowPolicy.mayMove(
            focusIsInView: holdsPage,
            movesVoiceOver: followsInView,
            secondsSinceScroll: lastScroll.map { now().timeIntervalSince($0) }
        )
        let mayMove = commandMovesView || (canFollow && (!holdsPage || speechMoved))
        // Giving a block focus scrolls it into view too. Respect the same
        // pause after the listener scrolls or opens a link's question.
        let mayMoveFocus = canFollow && focusIsInView
        switch FormattedTextFollowPolicy.step(
            for: place, in: chapter.text, shown: shown, mayMove: mayMove, pages: reader.pages()
        ) {
        case .load(let window):
            load(chapter, index: place.chapterIndex, window: window)
        case .paint(let scrolls):
            // The block of the page shown that holds the place bounds its
            // sentence.
            let spokenBlock = self.spokenBlock
            let block = spokenBlock.flatMap { self.chapter?.blocks[$0] }
            paint(
                FormattedTextFollowPolicy.ranges(in: chapter.text, at: place.offset, cached: painted, block: block),
                following: following,
                marks: marks,
                scrolls: scrolls
            )
            moveVoiceOver(to: spokenBlock, following: following, focusIsInView: mayMoveFocus)
        case .clear:
            paint(.none, following: following, marks: marks, scrolls: false)
            moveVoiceOver(to: nil, following: following, focusIsInView: mayMoveFocus)
        }
    }

    /// Sends `ranges` to the page, whose word is not painted when the person
    /// has only the sentence highlighted, but still says where a sentence
    /// longer than the view has got to. The sentence's paragraph is marked
    /// as the current one when `marks` is true. Nothing is sent when the
    /// page has all of it already. A page with a problem is never ready.
    /// `painted` keeps the ranges, since the sentence's cache reads them.
    private func paint(
        _ ranges: FormattedTextFollowPolicy.Ranges,
        following: FormattedTextFollowPolicy.Following,
        marks: Bool,
        scrolls: Bool
    ) {
        guard isReady, ranges != painted || following != paintedFollowing || marks != paintedMark else { return }
        painted = ranges
        paintedFollowing = following
        paintedMark = marks
        call("return textmouth.show(s0, s1, w0, w1, scroll, mark, paintsWord)", [ // l10n: no (script)
            "s0": ranges.sentence.lowerBound, "s1": ranges.sentence.upperBound,
            "w0": ranges.word.lowerBound, "w1": ranges.word.upperBound,
            "scroll": scrolls, "mark": marks, "paintsWord": following.highlightsEachWord,
        ])
    }

    /// Whether the page marks the paragraph speech is in as the current
    /// one, by the rule both apps share: only while the book rests
    /// (`FormattedTextFollowPolicy.marksSpokenBlock`, B58).
    private func marksSpokenBlock(of reader: Reader) -> Bool {
        FormattedTextFollowPolicy.marksSpokenBlock(isPaused: reader.isPaused(), willPlayOn: reader.willPlayOn())
    }

    /// Where Am I? began or ended, which may change whether the book rests
    /// with no refresh of the reader's place, since a paused book's reader
    /// sends none: Play / Pause, pressed during the announcement, leaves the
    /// book it paused paused for good. The page is painted again when that
    /// changes whether the paragraph speech is in is marked.
    func restingChanged() {
        guard let reader, marksSpokenBlock(of: reader) != paintedMark else { return }
        follow()
    }

    /// Move VoiceOver to the spoken paragraph: moves VoiceOver, which is in
    /// the view, to `spokenBlock` when speech has just come to it
    /// (`FormattedTextFollowPolicy.movesVoiceOver`), by the page's own
    /// focus. The view is never given the keyboard here: VoiceOver that is
    /// outside the view is never brought in. A page that is not ready
    /// remembers nothing, so its first step once it is ready counts as
    /// speech coming to the block; nor does one while a landing waits.
    private func moveVoiceOver(
        to spokenBlock: Int?,
        following: FormattedTextFollowPolicy.Following,
        focusIsInView: Bool
    ) {
        guard isReady, landing == nil else { return }
        let moves = FormattedTextFollowPolicy.movesVoiceOver(
            to: spokenBlock, from: lastSpokenBlock, settingIsOn: following.movesVoiceOver, focusIsInView: focusIsInView
        )
        lastSpokenBlock = spokenBlock
        // A command gives focus itself, either after this paint or when
        // this page settles. Asking twice would blur the first landing
        // and read the paragraph again. Remember it for the next tick.
        if moves, !commandMovesView, !owesFocus, let spokenBlock { focusBlock(spokenBlock) }
    }

    /// The person changed a setting: the page is painted again when a
    /// choice it is painted by changed (Highlight each word), at once and
    /// without waiting for the reader's next refresh, which a paused book
    /// may not send.
    ///
    /// A book's own document is loaded again when Use the book's style
    /// changed, whatever has focus: the change is the person's own.
    func settingsChanged() {
        guard let reader else { return }
        if let ownPage, let shown, let chapter = reader.chapter(shown.chapterIndex),
           let usesBookStyle = reader.ownMarkup?.usesBookStyle(), usesBookStyle != ownPage.usesBookStyle {
            load(chapter, index: shown.chapterIndex, window: shown.window)
            return
        }
        tellOfSwipes()
        updatePageNames()
        guard reader.following() != paintedFollowing else { return }
        follow()
    }

    /// The person chose how much of the text shows at once (FR95): the view
    /// shows that much, whatever has focus, since the choice is their own.
    func scopeChanged() {
        showAnew()
    }

    /// Shows the text that is there now, or as much of it as is chosen now,
    /// whatever has focus: around the paragraph the listener is on, held as
    /// after their own scroll, or, when they are not in the text, around the
    /// place speech is at. Nothing moves VoiceOver.
    private func showAnew() {
        guard focusIsInView(), let shown, let chapter = reader?.chapter(shown.chapterIndex) else {
            shown = nil
            follow()
            return
        }
        let spoken = place.flatMap {
            $0.chapterIndex == shown.chapterIndex && shown.window.contains($0.offset) ? $0.offset : nil
        }
        let offset = focusedBlockRange?.lowerBound ?? spoken ?? shown.window.lowerBound
        lastScroll = now()
        load(chapter, index: shown.chapterIndex, window: window(of: chapter, index: shown.chapterIndex, around: offset))
    }

    // MARK: - Play from VoiceOver's Place

    /// Plays from the paragraph VoiceOver is on, when Play was asked for by
    /// a key or by VoiceOver's own gesture, the book is paused, and the
    /// person has Play from VoiceOver's place on
    /// (`FormattedTextFollowPolicy.playStart`). The book moves there as
    /// activating the paragraph moves it, keeping the old place for Go Back.
    ///
    /// - Returns: Whether it played. False leaves Play to do what it always
    ///   does: the setting is off, VoiceOver is not in the text, or it is on
    ///   the paragraph speech stopped in, where the book resumes.
    func playFromVoiceOverPlace() -> Bool {
        guard isReady, let reader, reader.isPaused(), let shown else { return false }
        guard let offset = FormattedTextFollowPolicy.playStart(
            settingIsOn: reader.following().playsFromVoiceOverPlace,
            focusIsInView: focusIsInView(),
            focusedBlock: focusedBlockRange,
            shownChapter: shown.chapterIndex,
            spoken: place
        ) else { return false }
        reader.play(ReaderSpokenPlace(chapterIndex: shown.chapterIndex, offset: offset))
        return true
    }

    // MARK: - Previous Part and Next Part

    /// Previous part or Next part was pressed, in a chapter longer than the
    /// view shows at once: shows the part before or after the one shown,
    /// whatever has focus, since the command is the person's own, and puts
    /// focus on the paragraph next to the one they came from: the part's
    /// first after Next part, its last after Previous part.
    ///
    /// Previous page and Next page, one page at a time (FR95), do the same
    /// with the book's pages, and go on into the chapter before or after.
    /// Both put focus on the page's first paragraph, as the user chose.
    ///
    /// The view then holds the part as it holds the person's own scroll:
    /// while focus stays in it, and for a few seconds without
    /// (`SpokenSentencePolicy.touchQuietInterval`), after which it goes back
    /// to the speech.
    private func showPart(_ direction: FormattedTextFollowPolicy.PartDirection) {
        guard let shown, let chapter = reader?.chapter(shown.chapterIndex), chapter.text == shownText else { return }
        let pages = reader?.pages()
        if let window = FormattedTextFollowPolicy.part(
            direction, of: chapter.text, from: shown.window, chapterIndex: shown.chapterIndex, pages: pages
        ) {
            lastScroll = now()
            load(chapter, index: shown.chapterIndex, window: window)
        } else if pages != nil, let (index, chapter) = neighbor(direction, of: shown.chapterIndex) {
            lastScroll = now()
            let offset = direction == .next ? 0 : chapter.text.utf16Length
            load(chapter, index: index, window: window(of: chapter, index: index, around: offset))
        } else {
            return
        }
        focus(direction == .next || pages != nil ? .first : .last)
    }

    /// The nearest chapter before or after chapter `index` that shows
    /// anything; nil when there is none.
    private func neighbor(
        _ direction: FormattedTextFollowPolicy.PartDirection, of index: Int
    ) -> (index: Int, chapter: Chapter)? {
        let step = direction == .next ? 1 : -1
        var index = index + step
        while let chapter = reader?.chapter(index) {
            if chapter.text.utf16.contains(where: { !FormattedChapterWriter.isBlank($0) }) { return (index, chapter) }
            index += step
        }
        return nil
    }

    /// The part of `chapter`, the book's chapter `index`, to show around
    /// `offset`: the chapter, or the page there where pages are shown one at
    /// a time (`FormattedTextFollowPolicy.window`).
    private func window(of chapter: Chapter, index: Int, around offset: Int) -> Range<Int> {
        FormattedTextFollowPolicy.window(in: chapter.text, around: offset, chapterIndex: index, pages: reader?.pages())
    }

    /// Writes `window` of `chapter` and loads it, once the content rules are
    /// compiled.
    ///
    /// The page is written at once when the chapter's structure is at hand
    /// or the reader gives none. Otherwise the structure is read first, off
    /// the main actor, and the page is written when it is back: until then
    /// the view holds no document (`chapter` is nil) and is not ready, as
    /// while any page loads, so the chapter is never shown plain and then
    /// again with its structure, which would move the text under VoiceOver.
    ///
    /// A chapter that has a document of the book's own (`ownMarkup(for:)`)
    /// loads that document instead (phase 5): it has no page of TextMouth's
    /// until its words are lined up (`prepareOwnPage()`), and if they do
    /// not line up, or the document cannot be had, the chapter loads again
    /// as TextMouth writes it (`refuseOwnPage(why:)`), as it does at once
    /// with `asWritten` true.
    private func load(_ chapter: Chapter, index: Int, window: Range<Int>, asWritten: Bool = false) {
        let whole = 0..<chapter.text.utf16Length
        let own = asWritten ? nil : ownMarkup(for: chapter, index: index, length: whole.count)
        let known: MarkdownStructure?? = own == nil ? knownStructure(of: chapter, index: index) : nil
        let formatted = known.map { document(of: chapter, index: index, window: window, structure: $0) }
        self.chapter = formatted
        ownPage = nil
        alignment = nil
        pressedLink = nil
        askedLink = nil
        shownText = chapter.text
        shownNames = chapter.columnNames
        shownPictures = chapter.pictures
        shownPages = reader?.pages()
        shown = FormattedTextFollowPolicy.Shown(
            // A document's range is its window clamped to the chapter.
            chapterIndex: index,
            window: formatted?.range ?? window.clamped(to: whole),
            textLength: whole.count
        )
        problem = nil
        painted = nil
        lastSpokenBlock = nil
        focusedBlock = nil
        endWaitForVoiceOver()
        tellsOfSwipes = false
        showsPrintNumbers = false
        partButtonHasFocus = false
        linkHasFocus = false
        lastClick = nil
        reloadAwaitsReady = false
        owesReload = false
        // The page this load replaces may still be loading, and WebKit's word
        // that it finished or failed may come before this load reaches
        // WebKit: that word is the old page's, not this one's, and the map
        // set up against it would be this page's.
        dropPage()
        // Only a book's own document may ask for the book's files.
        schemeHandler.files = own?.files
        schemeHandler.documentPath = nil
        if let formatted { schemeHandler.document = Data(formatted.html.utf8) }
        let generation = generation
        let ruleList = ruleList
        let chapterCount = own?.chapterCount() ?? 0
        loadTask = Task { [weak self] in
            let rules = await ruleList()
            guard let self, generation == self.generation else { return }
            // The rules are fixed text, so a list that did not compile is a
            // bug, logged where it is compiled: no page loads without them.
            guard let rules, var url = FormattedTextLockdown.pageURL else {
                self.cannotShow()
                return
            }
            if let own {
                // The chapter's own document, by the book's map, which is
                // read off the main actor.
                let document = await own.files.document(forChapter: index, of: chapterCount)
                guard generation == self.generation else { return }
                guard let document, let address = FormattedBookSource.url(forPath: document.path) else {
                    self.refuseOwnPage(why: "document") // l10n: no (a log line's word)
                    return
                }
                let webFiles = await own.files.webArchiveFiles()
                guard generation == self.generation else { return }
                self.ownWebFiles = webFiles
                let usesBookStyle = own.usesBookStyle()
                self.ownPage = OwnPage(path: document.path, isShared: document.isShared, usesBookStyle: usesBookStyle)
                self.schemeHandler.documentPath = document.path
                self.schemeHandler.usesBookStyle = usesBookStyle
                url = address
            } else if self.chapter == nil {
                // The structure was not at hand: read it, then write the
                // page, unless a newer load has taken its place meanwhile.
                let structure = await self.reader?.structure?(index, chapter)
                guard generation == self.generation else { return }
                self.readStructure = (index, chapter.text, structure)
                let formatted = self.document(of: chapter, index: index, window: window, structure: structure)
                self.chapter = formatted
                self.schemeHandler.document = Data(formatted.html.utf8)
            }
            if !self.hasRules {
                self.contentController.add(rules)
                self.hasRules = true
            }
            self.awaitsLoad = true
            self.navigation = self.webView.load(URLRequest(url: url))
        }
    }

    // MARK: - The Book's Own Document (phase 5)

    /// How to reach the own document of `chapter`, the book's chapter
    /// `index`, whose reading text is `length` units long; nil when the
    /// chapter is shown as TextMouth writes it: the book has no documents
    /// to show, the chapter is empty or longer than a page of TextMouth's
    /// shows at once (`FormattedTextFollowPolicy.maximumWindowLength`, so
    /// a long chapter keeps its parts), its own document was already tried
    /// for this text and refused, or a test writes the page itself.
    private func ownMarkup(for chapter: Chapter, index: Int, length: Int) -> OwnMarkup? {
        guard write == nil, let own = reader?.ownMarkup, length > 0,
              length <= FormattedTextFollowPolicy.maximumWindowLength else { return nil }
        if let refused = ownRefused[index], refused.utf8.elementsEqual(chapter.text.utf8) { return nil }
        return own
    }

    /// The loaded own document is readied and its words are lined up with
    /// the chapter's reading text, off the main actor; the page stays out
    /// of sight until then (`FormattedTextScript.waitSource`).
    private func prepareOwnPage() {
        guard let ownPage, let shown else { return }
        let generation = generation
        let (readings, names, index) = readings(of: ownPage, shown: shown)
        let labels = labels(forChapter: shown.chapterIndex)
        let options: [String: Any] = [
            // A web archive's own pictures and style sheets, by number.
            "base": ownWebFiles?.base ?? "", // l10n: no (script)
            "resources": ownWebFiles?.addresses ?? [], // l10n: no (script)
            "style": ownPage.usesBookStyle, // l10n: no (script)
            "css": FormattedTextScript.ownStyleSheet(usesBookStyle: ownPage.usesBookStyle), // l10n: no (script)
            "name": labels.contentName, // l10n: no (script)
            "language": reader?.language ?? "", "ourLanguage": labels.language, // l10n: no (script)
            "picture": BookContentWording.pictureName, // l10n: no (script)
            // The script puts the link's own text where the mark stands.
            "footnote": BookContentWording.footnoteLink("%@"), // l10n: no (script)
        ]
        call("return textmouth.prepare(options)", ["options": options]) { [weak self] result in // l10n: no (script)
            guard let self, generation == self.generation else { return }
            guard let answer = (try? result.get()) as? [String: Any],
                  let texts = answer["texts"] as? [String], // l10n: no (the script's answer)
                  let blocks = answer["blocks"] as? [Int] else { // l10n: no (the script's answer)
                self.refuseOwnPage(why: "script") // l10n: no (a log line's word)
                return
            }
            let pictures = zip(
                answer["pictures"] as? [Int] ?? [], answer["pictureWords"] as? [String] ?? [] // l10n: no (the script's answer)
            ).map(FormattedTextAlignment.Picture.init)
            let page = FormattedTextAlignment.Page(texts: texts, blocks: blocks, pictures: pictures)
            let lines = self.shownPictures
            let began = Date()
            self.loadTask = Task { [weak self] in
                let aligned = await Task.detached(priority: .userInitiated) {
                    FormattedTextAlignment.align(chapter: index, of: readings, names: names, pictures: lines, page: page)
                }.value
                guard let self, generation == self.generation else { return }
                let milliseconds = Int((Date().timeIntervalSince(began) * 1000).rounded())
                self.finishOwnPage(aligned, ownPage: ownPage, shown: shown, milliseconds: milliseconds)
            }
        }
    }

    /// The reading texts `ownPage` is lined up with, the columns' names in
    /// each, and which of them is the chapter `shown`: the chapter's own text
    /// alone, or, for a document every chapter of the book was read from
    /// (`FormattedBookFiles.Document.isShared`), every chapter's text in
    /// order, the shown one as it is shown
    /// (`FormattedTextAlignment.align(chapter:of:names:page:)`).
    private func readings(
        of ownPage: OwnPage,
        shown: FormattedTextFollowPolicy.Shown
    ) -> (readings: [String], names: [[Range<Int>]], index: Int) {
        let count = reader?.ownMarkup?.chapterCount() ?? 0
        guard ownPage.isShared, (0..<count).contains(shown.chapterIndex) else { return ([shownText], [shownNames], 0) }
        let chapters = (0..<count).map { index in
            index == shown.chapterIndex
                ? (text: shownText, names: shownNames)
                : reader?.chapter(index).map { (text: $0.text, names: $0.columnNames) } ?? (text: "", names: [])
        }
        return (chapters.map(\.text), chapters.map(\.names), shown.chapterIndex)
    }

    /// The own document's words are lined up: a chapter that lined up well
    /// gets its map and is followed; one that lined up poorly is shown as
    /// TextMouth writes it. Either way the score goes to the log.
    private func finishOwnPage(
        _ aligned: FormattedTextAlignment.Result,
        ownPage: OwnPage,
        shown: FormattedTextFollowPolicy.Shown,
        milliseconds: Int
    ) {
        alignment = aligned
        DiagnosticLog.event(
            .playback,
            "FORMATTED_ALIGNMENT: chapter=\(shown.chapterIndex) aligned=\(aligned.alignedWordCount) "
                + "words=\(aligned.chapterWordCount) span=\(aligned.spanWordCount) pageWords=\(aligned.pageWordCount) "
                + "blocks=\(aligned.blocks.count) ms=\(milliseconds) good=\(aligned.isGood)"
        )
        guard aligned.isGood else {
            refuseOwnPage(why: "score") // l10n: no (a log line's word)
            return
        }
        // The chapter's words, or those of the page of it shown. A page none
        // of whose words are in the document, as one that is a picture with
        // its description, is shown as TextMouth writes it, and only that page.
        let part = aligned.part(in: shown.window)
        guard !part.blocks.isEmpty else {
            refuseOwnPage(why: "page", keepsTrying: true) // l10n: no (a log line's word)
            return
        }
        // The page is the book's, so there is no document of TextMouth's:
        // only the blocks, each with its stretch of the reading text.
        let pictures = stride(from: 0, to: aligned.pictures.count, by: 2)
        chapter = FormattedChapter(
            html: "", blocks: part.blocks, range: shown.window, pictureStarts: pictures.map { aligned.pictures[$0 + 1] }
        )
        let whole = 0..<shown.textLength
        let labels = labels(forChapter: shown.chapterIndex)
        let titles = labels.partTitles(around: shown.window, of: whole)
        let generation = generation
        call("return textmouth.setupAligned(words, map, length, trims, edges, parts, pictures)", [ // l10n: no (script)
            "words": part.words, "map": part.blockMap, // l10n: no (script)
            "length": part.pageLength, "trims": ownPage.isShared, // l10n: no (script)
            "edges": aligned.edges(of: shown.window), // l10n: no (script)
            "pictures": pictures.map { aligned.pictures[$0] }, // l10n: no (script)
            "parts": [ // l10n: no (script)
                "previous": titles.previous ?? "", "next": titles.next ?? "", "language": labels.language, // l10n: no (script)
            ],
        ]) { [weak self] result in
            guard let self, generation == self.generation else { return }
            guard ((try? result.get()) as? [String: Any])?["ok"] as? Bool == true else { // l10n: no (the script's answer)
                self.refuseOwnPage(why: "setup") // l10n: no (a log line's word)
                return
            }
            self.becomeReady()
            self.settled()
        }
    }

    /// The chapter shown cannot be shown as the book's own document, for
    /// the reason `why` names in the log: it is remembered, so it is not
    /// tried again for the same text, unless `keepsTrying` says that only the
    /// page shown can't be, and loaded as TextMouth writes it.
    private func refuseOwnPage(why: String, keepsTrying: Bool = false) {
        guard let shown, let chapter = reader?.chapter(shown.chapterIndex) else {
            cannotShow()
            return
        }
        // Numbers and one fixed word, never the book's words.
        DiagnosticLog.event(.playback, "FORMATTED_ALIGNMENT: chapter=\(shown.chapterIndex) generated=\(why)")
        if !keepsTrying { ownRefused[shown.chapterIndex] = chapter.text }
        // A page loaded again after its process ended keeps that mark.
        let awaitsReady = reloadAwaitsReady
        load(chapter, index: shown.chapterIndex, window: shown.window, asWritten: true)
        reloadAwaitsReady = awaitsReady
    }

    /// The page shown is ready: its map held, so it is followed from now.
    private func becomeReady() {
        isReady = true
        pageIsNew = true
        reloadAwaitsReady = false
        // Before VoiceOver comes to a paragraph, which this makes another element.
        tellOfSwipes()
        updatePageNames()
        follow()
    }

    // MARK: - Links within the Book (phase 5)

    /// The person pressed a link of the book's own document that goes to
    /// the file at `path` of the book, at the place `anchor` names there
    /// (nil for the file's start): a contents page's entry, a footnote's
    /// number, a cross-reference.
    ///
    /// The view and VoiceOver move there; speech does not. (With Play
    /// from VoiceOver's place on, Play then starts at the paragraph
    /// VoiceOver landed on, as it does anywhere in formatted text.) The
    /// link is kept as the place Go Back returns to. The view then holds
    /// the new place as it holds the person's own scroll.
    ///
    /// A place in the document shown is found by the page, or on another
    /// page of the chapter, or in another chapter read from the document
    /// (`goToAnchor(_:from:)`). Another document is shown as the chapter
    /// that was read from it; a file that is no chapter's (a picture, a
    /// document left out of the reading order) goes nowhere, and VoiceOver
    /// says so, since nothing else tells that the press was heard (B351).
    func bookLinkPressed(path: String, anchor: String?) {
        guard isReady, let ownPage, let files = reader?.ownMarkup?.files, let origin = takePressedLink() else { return }
        guard path != ownPage.path else {
            goToAnchor(anchor, from: origin)
            return
        }
        let generation = generation
        let chapterCount = reader?.ownMarkup?.chapterCount() ?? 0
        Task { [weak self] in
            let target = await files.chapterIndex(forDocument: path, of: chapterCount)
            guard let self, generation == self.generation else { return }
            guard let target, self.showChapter(target, at: anchor, from: origin) else {
                self.sayLinkLeadsNowhere()
                return
            }
        }
    }

    /// Shows the book's chapter `index` for a link pressed at `origin`,
    /// which Go Back then returns to, and has its page go to the place
    /// `anchor` names (nil for its start). Returns false, with nothing
    /// changed, when the book has no such chapter.
    private func showChapter(_ index: Int, at anchor: String?, from origin: LinkReturn) -> Bool {
        guard let chapter = reader?.chapter(index) else { return false }
        // A press can arrive while the book's chapter map is being read.
        // Take its number before loading a new page clears the old one's messages.
        let origin = numbered(origin)
        lastScroll = now()
        load(chapter, index: index, window: window(of: chapter, index: index, around: 0))
        setLinkReturn(origin)
        focus(.anchor(anchor))
        return true
    }

    /// Has the book's own document shown go to the place `name` names in it
    /// (nil for its start), and focus the paragraph there. The link pressed,
    /// `origin`, is then where Go Back returns to.
    ///
    /// The page answers where a place it doesn't show stands. One page at a
    /// time (FR95), one on another page of the chapter shows that page first;
    /// in a document several chapters were read from, one in another
    /// chapter's part shows that chapter, whose page is then asked again,
    /// with no `origin`. A name the document lacks leaves the page as it is
    /// for a link pressed on it, and VoiceOver says so; a page loaded for a
    /// link takes focus at its start instead, as a browser shows its top.
    private func goToAnchor(_ name: String?, from origin: LinkReturn? = nil) {
        let generation = generation
        call("return textmouth.goToAnchor(name)", ["name": name ?? ""]) { [weak self] result in // l10n: no (script)
            guard let self, generation == self.generation, let shown = self.shown,
                  let answer = (try? result.get()) as? [String: Any] else { return }
            let origin = origin.map(self.numbered)
            // A page always has a start, which may not be the document's.
            let isFound = answer["found"] as? Bool == true // l10n: no (the script's answer)
            let at = name == nil ? 0 : answer["at"] as? Int // l10n: no (the script's answer)
            if !isFound || (name == nil && !self.isAtDocumentStart(shown)) {
                guard let place = at.flatMap(self.readingPlace(ofPage:)) else {
                    if origin == nil { self.focus(.first) } else { self.sayLinkLeadsNowhere() }
                    return
                }
                guard place.chapterIndex == shown.chapterIndex else {
                    // A page loaded for this very place is asked only once.
                    guard let origin else { return self.focus(.first) }
                    if !self.showChapter(place.chapterIndex, at: name, from: origin) { self.sayLinkLeadsNowhere() }
                    return
                }
                // The document's start is on the chapter's first page, even
                // where that page has no word that lined up.
                self.turnPage(to: name == nil ? 0 : place.offset, focusing: .anchor(name))
            }
            guard let origin else { return }
            self.lastScroll = self.now()
            self.setLinkReturn(origin)
        }
    }

    /// Whether the page `shown` begins where its document does: with the
    /// chapter's first page, and in a document several chapters were read
    /// from with the first chapter.
    private func isAtDocumentStart(_ shown: FormattedTextFollowPolicy.Shown) -> Bool {
        shown.window.lowerBound == 0 && (shown.chapterIndex == 0 || ownPage?.isShared != true)
    }

    /// The place in the book of the own document's text at `offset`, as its
    /// page counts it: in the chapter shown, the word there or the next one
    /// after it, and its end after them all. A place among the words of
    /// another chapter read from the document is given as that chapter's
    /// start, since only the words of the chapter shown are kept.
    private func readingPlace(ofPage offset: Int) -> ReaderSpokenPlace? {
        guard let alignment, let ownPage, let shown else { return nil }
        if ownPage.isShared, let chapter = alignment.chapter(ofPage: offset), chapter != shown.chapterIndex {
            return ReaderSpokenPlace(chapterIndex: chapter, offset: 0)
        }
        return ReaderSpokenPlace(
            chapterIndex: shown.chapterIndex, offset: alignment.readingOffset(ofPage: offset) ?? shown.textLength
        )
    }

    /// Tells a listener that the link pressed leads to no place in the
    /// book's text, as nothing on the page changes.
    private func sayLinkLeadsNowhere() {
        VoiceOverAnnouncer.announce(BookContentWording.linkLeadsNowhere, from: webView.window)
    }

    /// Shows the page of the chosen chapter that holds `offset`, where a link
    /// within the book goes, and puts focus on `target` there. When the page
    /// shown is that one already, focus goes to the block at `offset`.
    @discardableResult
    private func turnPage(to offset: Int, in chapterIndex: Int? = nil, focusing target: FocusTarget) -> Bool {
        guard let shown else { return false }
        let index = chapterIndex ?? shown.chapterIndex
        guard let chapter = reader?.chapter(index) else { return false }
        let window = window(of: chapter, index: index, around: offset)
        // A part of a long chapter that has the place stays, though one cut
        // around the place would begin elsewhere.
        guard index != shown.chapterIndex || (window != shown.window && !shown.window.contains(offset)) else {
            guard let block = self.chapter?.blockIndex(at: offset) else { return false }
            focusBlock(block)
            return true
        }
        lastScroll = now()
        load(chapter, index: index, window: window)
        focus(target)
        return true
    }

    /// Go Back after a link within the book: brings the view back to the
    /// link's chapter and puts focus, and so VoiceOver, on the link, or on
    /// the paragraph focus was on when it was pressed. Speech does not
    /// move.
    ///
    /// - Returns: Whether there was a link to return to.
    func returnToLink() -> Bool {
        guard let back = linkReturn else { return false }
        setLinkReturn(nil)
        guard let chapter = reader?.chapter(back.chapterIndex) else { return true }
        lastScroll = now()
        // The very text the link was pressed in, unless another amount was chosen since.
        let isAsPressed = back.isOnePage == (reader?.pages() != nil) && back.window.upperBound <= chapter.text.utf16Length
        let window = isAsPressed ? back.window : window(of: chapter, index: back.chapterIndex, around: back.offset)
        if shown?.chapterIndex != back.chapterIndex || shown?.window != window {
            load(chapter, index: back.chapterIndex, window: window)
        }
        focus(.link(back))
        return true
    }

    /// Forgets the link Go Back would return to: another jump is now the
    /// latest.
    func forgetLinkReturn() {
        setLinkReturn(nil)
    }

    /// Keeps `link` as the place Go Back returns to, or forgets it with
    /// nil, and tells the reader.
    private func setLinkReturn(_ link: LinkReturn?) {
        guard link != linkReturn else { return }
        linkReturn = link
        reader?.linkReturnChanged(link != nil)
    }

    // MARK: - The Structure and the Document

    /// The structure of `chapter`, the book's chapter `index`, when it need
    /// not be read: the one read last, for the same chapter and text
    /// (possibly none: the chapter is shown without one), or none at all
    /// when the reader gives no structures. Nil when it must be read first.
    private func knownStructure(of chapter: Chapter, index: Int) -> MarkdownStructure?? {
        guard reader?.structure != nil else { return .some(nil) }
        // Unit for unit, as the structure's offsets count; the same text
        // again shares its storage with the one kept.
        guard let read = readStructure, read.chapterIndex == index,
              read.text.utf8.elementsEqual(chapter.text.utf8) else { return nil }
        return .some(read.structure)
    }

    /// `window` of `chapter`, the book's chapter `index`, as its document:
    /// with `structure` when there is one and it fits the chapter
    /// (`FormattedMarkdownWriter`), and otherwise from the reading text
    /// alone (`write`). A structure that does not fit is a bug of the
    /// walk's observer: it is logged once and forgotten, so the chapter's
    /// other parts take the plain route without another line.
    private func document(
        of chapter: Chapter,
        index: Int,
        window: Range<Int>,
        structure: MarkdownStructure?
    ) -> FormattedChapter {
        let labels = labels(forChapter: index)
        var chapter = chapter
        // One page at a time, a page's number stands only where the page begins.
        if let pages = reader?.pages() {
            chapter.pages = FormattedTextFollowPolicy.breaks(
                of: pages, inChapter: index, writtenIn: window, ofLength: chapter.text.utf16Length
            )
        }
        if let structure {
            if let formatted = FormattedMarkdownWriter.write(
                chapter, structure: structure, range: window, language: reader?.language, labels: labels
            ) {
                return formatted
            }
            FormattedChapterStructure.logMismatch(
                chapterIndex: index, walked: -1, expected: chapter.text.utf16Length
            )
            if readStructure?.chapterIndex == index { readStructure?.structure = nil }
        }
        return write?(chapter, window, reader?.language)
            ?? FormattedChapterWriter.write(chapter, range: window, language: reader?.language, labels: labels)
    }

    /// Gives the loaded page its map, and starts following once the page
    /// says every block's length is the map's.
    private func setUp() {
        // A book's own document is readied and lined up first.
        guard ownPage == nil else {
            prepareOwnPage()
            return
        }
        guard let chapter else { return }
        let generation = generation
        call("return textmouth.setup(map)", ["map": chapter.scriptMap]) { [weak self] result in // l10n: no (script)
            guard let self, generation == self.generation else { return }
            let answer = (try? result.get()) as? [String: Any]
            if answer?["ok"] as? Bool == true { // l10n: no (the script's answer)
                self.becomeReady()
            } else {
                // A bug of the writer's or the script's: say so, and paint
                // nothing rather than paint the wrong words.
                self.problem = .cannotFollow
                let block = answer?["block"] as? Int ?? -1 // l10n: no (the script's answer)
                let expected = answer?["expected"] as? Int ?? -1 // l10n: no (the script's answer)
                let found = answer?["found"] as? Int ?? -1 // l10n: no (the script's answer)
                DiagnosticLog.event(
                    .playback,
                    "FORMATTED_MAP_MISMATCH: block=\(block) expected=\(expected) found=\(found) blocks=\(chapter.blocks.count) answered=\(answer != nil)"
                )
            }
            self.settled()
        }
    }

    /// Ends a load, ready or with a problem: gives the view the focus a
    /// command asked for while the page loaded, unless the person has moved
    /// elsewhere since (`FormattedTextFollowPolicy.pendingFocusStands`), tells
    /// of the page (`pageCameIn`), and tells a waiting test.
    private func settled() {
        // Whether a focus takes VoiceOver into the page, now or at the end of the presses.
        let goesIn = focusWhenReady != nil && pendingFocusStands
        if let pending = focusWhenReady {
            // A newer skip still waiting for quiet decides where to go.
            // Keep the original keyboard holder until that decision.
            if !goesIn {
                focusWentElsewhere()
            } else if landing == nil {
                focusWhenReady = nil
                focus(pending.target)
            }
        }
        if !goesIn, !focusIsInView(), problem != .cannotShow { pageCameIn() }
        onSettled?(isReady)
    }

    /// Gives up on the page, and the view says the text cannot be shown.
    private func cannotShow() {
        dropPage()
        problem = .cannotShow
        settled()
    }

    /// Forgets the page shown: nothing is sent to it, and no load or answer
    /// still on its way is taken for it. A load still on its way to WebKit
    /// is cancelled, and its structure read with it.
    private func dropPage() {
        isReady = false
        navigation = nil
        awaitsLoad = false
        generation += 1
        loadTask?.cancel()
        loadTask = nil
    }

    // MARK: - The Script

    /// Read the visible selection once, before Export moves to its sheet.
    /// A navigation while WebKit answers makes the old page's reply stale.
    /// Nothing is copied to the clipboard or sent from the page as it changes.
    func selectedTextForExport(_ receive: @escaping @MainActor (String?) -> Void) {
        guard isReady else { receive(nil); return }
        let page = generation
        // Check again after any time spent reading a publisher's MathML.
        let deliver: @MainActor (String?) -> Void = { [weak self] text in
            guard let self, isReady, generation == page, let text, !text.isEmpty else { receive(nil); return }
            receive(text)
        }
        call("return textmouth.selectedWords()", [:]) { answer in // l10n: no (script)
            let selected = try? answer.get()
            guard let pieces = selected as? [String] else { deliver(selected as? String); return }
            // Keep XML parsing off the main actor, as for page alignment.
            Task {
                let text = await Task.detached(priority: .userInitiated) {
                    Equation.readingOfSelection(pieces)
                }.value
                deliver(text)
            }
        }
    }

    /// Calls `body`, a function body, in the script's world, with
    /// `arguments` as its variables. A call that fails is logged, since
    /// nothing else would show it.
    private func call(
        _ body: String,
        _ arguments: [String: Any],
        then completion: ((Result<Any, Error>) -> Void)? = nil
    ) {
        webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: FormattedTextLockdown.world) { result in
            if case .failure(let error) = result {
                DiagnosticLog.event(.playback, "FORMATTED_SCRIPT_FAILED: \(ErrorLogDescription.logDescription(of: error))")
            }
            completion?(result)
        }
    }

    /// What the page holds (`state(full)` of the script), for tests and
    /// diagnosis.
    func scriptState(full: Bool = false) async -> [String: Any] {
        let answer = try? await webView.callAsyncJavaScript(
            "return textmouth.state(full)", // l10n: no (script)
            arguments: ["full": full], // l10n: no (script)
            in: nil,
            contentWorld: FormattedTextLockdown.world
        )
        return (answer as? [String: Any]) ?? [:]
    }

    /// Takes a message of the script's.
    private func receive(_ type: String, block: Int) {
        switch type {
        case "activate": // l10n: no (a message's type)
            // Pressed through accessibility, or double-clicked.
            activate(block)
        case "click": // l10n: no (a message's type)
            // Clicked once: a press of VoiceOver's where its press is a
            // plain click, or one tap of two.
            let sinceClick = lastClick.flatMap { $0.block == block ? now().timeIntervalSince($0.at) : nil }
            if FormattedTextFollowPolicy.clickActivates(
                voiceOverRuns: voiceOverRuns(), secondsSinceClickOnBlock: sinceClick, doubleTapSeconds: doubleTapSeconds
            ) {
                activate(block)
            } else {
                lastClick = (block, now())
            }
        case "focus": // l10n: no (a message's type)
            // Focus on no block, once the page has its blocks, is focus on
            // Previous part or Next part, the only other elements of the
            // page that take it (`FormattedChapterWriter`).
            partButtonHasFocus = isReady && block < 0
            linkHasFocus = false
            noteFocus(onBlock: block)
            pageTookFocus()
        case "linkfocus": // l10n: no (a message's type)
            // The focus just reported is on a web link of a ready page.
            linkHasFocus = isReady
        case "blur": // l10n: no (a message's type)
            partButtonHasFocus = false
            linkHasFocus = false
            focusLeft()
        case "live": // l10n: no (a message's type)
            pageHasKeyboard()
        case "scroll": // l10n: no (a message's type)
            lastScroll = now()
        case "part": // l10n: no (a message's type)
            // Previous part (-1) or Next part (1).
            showPart(block < 0 ? .previous : .next)
        case "link": // l10n: no (a message's type)
            notePressedLink(block)
        case "note": // l10n: no (a message's type)
            // Only the generated page has destinations for its marks.
            // Use the same page turn and link return as the book's own
            // document, leaving the spoken place alone.
            guard isReady, ownPage == nil, let note = chapter?.notes[block],
                  let origin = takePressedLink(), origin.link != nil else { return }
            lastScroll = now()
            if turnPage(to: note.offset, in: note.chapter, focusing: .place(note.offset)) {
                setLinkReturn(origin)
            }
        default:
            break
        }
    }

    /// A block was activated: while the book is paused, play from its
    /// start. The numbers after the last block are the pictures'
    /// (`FormattedChapter.pictureStarts`). A block the page shown does not
    /// hold is passed over.
    private func activate(_ block: Int) {
        lastClick = nil
        guard let reader, reader.isPaused(), let shown, let chapter else { return }
        let starts = chapter.blocks.map(\.spokenStart) + chapter.pictureStarts
        guard starts.indices.contains(block) else { return }
        reader.play(ReaderSpokenPlace(chapterIndex: shown.chapterIndex, offset: starts[block]))
    }

    /// The page's focus, and VoiceOver's cursor with it, came to `block` of
    /// the page (-1 for anything else in it).
    private func noteFocus(onBlock block: Int) {
        // A block is taken only from a page that is ready: until then the
        // page in the view may still be the one a load replaces (for seconds,
        // while a long chapter's structure is read), whose blocks number
        // another text, and Play from VoiceOver's place would play a
        // paragraph the person never visited.
        focusedBlock = isReady && block >= 0 ? block : nil
        awaitVoiceOver()
        // The block's number alone, never its text: the interface tests read
        // these lines to see where VoiceOver was taken.
        DiagnosticLog.event(.focus, "FORMATTED_FOCUS block=\(block)")
    }

    /// Focus left the view: catch up with speech.
    private func focusLeft() {
        painted = nil
        follow()
    }

    // MARK: - WKNavigationDelegate

    /// Allows the view's own load of its own page and cancels every other
    /// navigation, so the view never goes anywhere. A link the person
    /// pressed is cancelled like the rest, and its address handed to
    /// `linkPressed(_:)`, which asks about a web link and opens it outside
    /// TextMouth; anything else the page asks for is cancelled and
    /// forgotten. Its scripts never run, but a book's own document can ask
    /// with none (a `meta` refresh): that comes once the document is in,
    /// when no load of the coordinator's is awaited (`awaitsLoad`).
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let isOwnLoad = awaitsLoad && navigationAction.navigationType == .other
            && navigationAction.targetFrame?.isMainFrame == true
        if FormattedTextLockdown.allowsNavigation(
            to: navigationAction.request.url, isOwnLoad: isOwnLoad, ownDocument: ownPage?.path
        ) { return .allow }
        if navigationAction.navigationType == .linkActivated { linkPressed(navigationAction.request.url) }
        return .cancel
    }

    // MARK: - Web Links

    /// The person pressed a link of the page that goes to `url`. A web link
    /// (`FormattedTextLinkPolicy.webLink`) is asked about, or, with Ask
    /// before opening web links off, opened at once; anything else is
    /// passed over, whatever the page says it is. A press while a question
    /// is being asked is passed over, which takes the second click of a
    /// double click; with the question off, so is the second click of a
    /// double click on the link just opened. A press after Cancel asks
    /// again, however soon.
    ///
    /// A link to a file of the book itself, in a book's own document,
    /// moves the view within the book (`bookLinkPressed`, phase 5).
    func linkPressed(_ url: URL?) {
        if let path = FormattedBookSource.bookPath(of: url) {
            bookLinkPressed(path: path, anchor: FormattedBookSource.fragment(of: url))
            return
        }
        guard let link = FormattedTextLinkPolicy.webLink(to: url?.absoluteString), linkQuestion == nil else { return }
        guard !links.asksFirst() else {
            askedLink = takePressedLink()
            linkQuestion = link
            return
        }
        let pressed = now()
        guard !FormattedTextLinkPolicy.isRepeatedPress(of: link.url, after: lastLinkPress, now: pressed) else { return }
        lastLinkPress = (link.url, pressed)
        links.open(link.url)
    }

    /// The place of the link that was pressed just now, by its number where
    /// the page told it; nil while no text is shown.
    private func takePressedLink() -> LinkReturn? {
        let pressed = pressedLink.flatMap { now().timeIntervalSince($0.at) < 2 ? $0.index : nil }
        pressedLink = nil
        return shown.map {
            LinkReturn(
                chapterIndex: $0.chapterIndex, offset: focusedBlockRange?.lowerBound ?? $0.window.lowerBound, link: pressed,
                isInOwnPage: ownPage != nil, window: $0.window, isOnePage: shownPages != nil
            )
        }
    }

    /// Keep the number the page sent for a link, including a Markdown note.
    func notePressedLink(_ number: Int) {
        pressedLink = (number, now())
    }

    /// `origin` with its link's number, where that has come only since.
    /// WebKit waits for the app's answer about a link to a place in the
    /// same document, and such a question may overtake the page's messages,
    /// the press among them. By the page's own next answer it has come.
    private func numbered(_ origin: LinkReturn) -> LinkReturn {
        guard origin.link == nil, let link = takePressedLink()?.link else { return origin }
        var origin = origin
        origin.link = link
        return origin
    }

    /// The person answered Cancel to the question about a web link, on the
    /// iPhone. VoiceOver goes back to the link, where by itself it lands on
    /// the word before it (FU46).
    func cancelLinkQuestion() {
        let asked = askedLink
        endLinkQuestion()
        guard voiceOverRuns(), let asked, asked.link != nil else { return }
        focus(.link(asked))
    }

    /// The person answered Open to the question about `link`, which opens
    /// outside TextMouth. The alert hands in the link it was shown for,
    /// since it may have ended the question already (`endLinkQuestion()`).
    func openAskedLink(_ link: FormattedTextLinkPolicy.WebLink) {
        linkQuestion = nil
        links.open(link.url)
    }

    /// The question about a web link ended: Cancel, Escape, or the alert
    /// going away by itself, before or after Open's own answer. Nothing
    /// opens. The text is held as after the person's own scroll, since
    /// VoiceOver comes back to it only once the alert has gone.
    func endLinkQuestion() {
        linkQuestion = nil
        lastScroll = now()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard isLatest(navigation) else { return }
        // The latest load's document is in: the page stays on it, and the
        // view shows its colors from now (`showsBookColors`).
        awaitsLoad = false
        let showsBookColors = ownPage?.usesBookStyle == true
        if showsBookColors != self.showsBookColors { self.showsBookColors = showsBookColors }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Only the latest load's page is set up: an earlier one's map is gone.
        guard isLatest(navigation) else { return }
        setUp()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        noteFailedLoad(navigation, error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        noteFailedLoad(navigation, error)
    }

    /// Logs the failure of the latest load, a bug since the page is served
    /// from memory, and says the text cannot be shown; a load a later load
    /// replaced was cancelled by it and is nothing to report.
    ///
    /// A book's own document that fails to load (it is missing, only in
    /// the cloud, or too large) is no bug: its chapter is shown as
    /// TextMouth writes it.
    private func noteFailedLoad(_ navigation: WKNavigation?, _ error: Error) {
        guard isLatest(navigation) else { return }
        guard ownPage == nil else {
            refuseOwnPage(why: "load") // l10n: no (a log line's word)
            return
        }
        DiagnosticLog.event(.playback, "FORMATTED_LOAD_FAILED: \(ErrorLogDescription.logDescription(of: error))")
        cannotShow()
    }

    /// The page's web content process ended: WebKit ends one that takes too
    /// much memory, and the system may end one under pressure, as the
    /// iPhone's does in the background. The view is left blank, and each
    /// paint's call would fail and be logged, so the page is loaded again:
    /// now, or, while the app may not load, once it is active. A page whose
    /// process ends again before its reload is ready cannot be shown, but a
    /// book's own document gives way to TextMouth's lighter page of the
    /// chapter first (`refuseOwnPage(why:)`, which keeps the reload's mark);
    /// an end in the background is the system's doing, never the page's,
    /// so it only puts the reload off.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard shown != nil else { return }
        DiagnosticLog.event(.playback, "FORMATTED_LOAD_FAILED: the page's web content process ended")
        guard mayLoad() else {
            dropPage()
            owesReload = true
            return
        }
        guard !reloadAwaitsReady else {
            if ownPage != nil {
                refuseOwnPage(why: "process") // l10n: no (a log line's word)
            } else {
                cannotShow()
            }
            return
        }
        reloadShownPage()
    }

    /// The app is active again, as the platform's view tells: a page whose
    /// process ended while it was in the background loads again now.
    func appBecameActive() {
        guard owesReload else { return }
        owesReload = false
        reloadShownPage()
    }

    /// Loads the page shown again, at its window; a reader that no longer
    /// has its chapter cannot show it.
    private func reloadShownPage() {
        guard let shown, let chapter = reader?.chapter(shown.chapterIndex) else {
            cannotShow()
            return
        }
        load(chapter, index: shown.chapterIndex, window: shown.window)
        // Set after load(), which clears it for each new page.
        reloadAwaitsReady = true
    }

    /// Whether `navigation` is the latest load's: not one a later load
    /// replaced, and not a nil one WebKit sends while no load has reached it
    /// (`===` holds for two nils).
    private func isLatest(_ navigation: WKNavigation?) -> Bool {
        navigation != nil && navigation === self.navigation
    }
}

// MARK: - Following a Reader

extension FormattedTextCoordinator {
    /// Follows `viewModel`: shows its place now and at each refresh of it,
    /// which a pause and a play send too, marking its paragraph while the
    /// book rests; loads again when its text is replaced; and plays from an
    /// activated paragraph through it, or through `play` when one is given
    /// (the iPhone's Listen from Here, which counts the book as engaged).
    func follow(_ viewModel: ReaderViewModel, play: ((ReaderSpokenPlace) -> Void)? = nil) {
        reader = Reader(
            chapter: { [weak viewModel] index in
                guard let chapters = viewModel?.content?.chapters, chapters.indices.contains(index) else { return nil }
                return chapters[index]
            },
            isPaused: { [weak viewModel] in viewModel.map { !$0.isPlaybackUnderWay } ?? false },
            // A book Where Am I? paused as it played counts as playing, as
            // the system's media commands count it: the announcement's end
            // plays it on.
            willPlayOn: { [weak viewModel] in viewModel?.whereAmIWillPlayBook ?? false },
            play: play ?? { [weak viewModel] place in
                guard let viewModel, viewModel.navigatePreservingReturnPosition(
                    chapterIndex: place.chapterIndex, characterOffset: place.offset
                ) else { return }
                viewModel.playUnlessUnderWay()
            },
            // Checked as an exported book's is, since it comes from the file.
            language: ExportBookDetails(viewModel.book).language,
            // Keep the original label alongside its alternate in either scope.
            pages: { [weak viewModel] in viewModel?.formattedTextScope == .page ? viewModel?.content?.pages : nil },
            usesPrintPageNumbers: { [weak viewModel] in viewModel?.usesPrintPageNumbers ?? false },
            following: { [weak viewModel] in
                viewModel?.settingsViewModel.formattedTextFollowing ?? FormattedTextFollowPolicy.Following()
            }
        )
        // The book's structure, from its content.md; a book that has none
        // by rule (one with a password) gives no reader of it. Each read
        // finds the file where it is then: a move in the library, and Save to
        // Library (FR131), give the open book's files another place.
        if FormattedChapterStructure.Source(viewModel.book) != nil {
            reader?.structure = { [weak viewModel] index, chapter in
                guard let source = viewModel.flatMap({ FormattedChapterStructure.Source($0.book) }) else { return nil }
                return await FormattedChapterStructure.load(from: source, chapterIndex: index, readingText: chapter.text)
            }
        }
        // Go Back returns to a link that moved only the view.
        reader?.linkReturnChanged = { [weak viewModel] hasReturn in viewModel?.hasFormattedLinkReturn = hasReturn }
        linkReturn = nil
        viewModel.hasFormattedLinkReturn = false
        // Ask before opening web links, as this reader's settings have it.
        links.asksFirst = { [weak viewModel] in viewModel?.settingsViewModel.asksBeforeOpeningWebLinks ?? true }
        subscriptions = [
            // The book's own documents (phase 5), for a book that has some,
            // while its file is here. A file that arrives while the book is
            // read from its saved text (FR115), or that is somewhere else
            // now, gives them from the next chapter loaded: the page shown
            // stays, with VoiceOver's place.
            Publishers.CombineLatest(
                viewModel.$missingFiles.removeDuplicates(), viewModel.$book.removeDuplicates { $0.filePath == $1.filePath }
            ).sink { [weak self, weak viewModel] missing, book in
                guard let self, let viewModel else { return }
                self.reader?.ownMarkup = missing?.ownFileIsHere != false ? OwnMarkup(of: book, in: viewModel) : nil
            },
            viewModel.spokenPlace.sink { [weak self] place in self?.show(place) },
            // Published before the change, as the content is below.
            viewModel.settingsViewModel.objectWillChange.sink { [weak self] _ in
                DispatchQueue.main.async { self?.settingsChanged() }
            },
            // Published before the change: act on the main queue's next
            // turn, when the reader holds the new text.
            viewModel.$content.dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async { self?.contentChanged() }
            },
            // Where Am I? began or ended, which may change whether the book
            // rests with no refresh of its place. Each end writes the flag,
            // even an end already written: Play / Pause in the end sound's
            // moment takes the resume it owes and writes it again. Published
            // before the change, and the end settles the book's pause just
            // after: act on the main queue's next turn.
            viewModel.$isWhereAmISpeaking.dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async { self?.restingChanged() }
            },
        ]
        viewModel.formattedText = self
        show(ReaderSpokenPlace(chapterIndex: viewModel.displayChapterIndex, offset: viewModel.displayCharacterOffset))
    }
}

extension FormattedTextCoordinator.OwnMarkup {
    /// How to reach the own documents of `book`, which `viewModel` reads, in
    /// the style its settings choose; nil for a book that has none to show.
    @MainActor
    init?(of book: Book, in viewModel: ReaderViewModel) {
        guard let source = FormattedBookSource(book) else { return nil }
        self.init(
            files: FormattedBookFiles(source: source),
            chapterCount: { [weak viewModel] in viewModel?.content?.chapters.count ?? 0 },
            usesBookStyle: { [weak viewModel] in viewModel?.settingsViewModel.usesBookStyle ?? true }
        )
    }
}
